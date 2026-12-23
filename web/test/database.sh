#!/bin/sh
# Runs the SQL in a throwaway Postgres (15 or newer), with stand-ins for what Supabase provides.
set -eu
cd "$(dirname "$0")"
PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
dir=$(mktemp -d)
port=${PG_PORT:-54329}
export PGOPTIONS="-c client_min_messages=warning"
stop() { pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"; }
trap stop EXIT INT TERM
initdb -D "$dir/data" -U postgres -A trust >/dev/null
pg_ctl -D "$dir/data" -o "-c listen_addresses='' -c unix_socket_directories='$dir' -p $port" -l "$dir/log" -w start >/dev/null
run() { psql -h "$dir" -p "$port" -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }
run -f database-supabase.sql
# Twice, because a site owner runs these again to update.
for pass in 1 2; do
  echo "Applying schema (pass $pass)"
  run -1 -f ../supabase/schema.sql -f ../supabase/abuse.sql
  if [ "$pass" = 1 ]; then
    run -c "update abuse.limits set burst = 30 where kind = 'address'"
  fi
done
test "$(run -At -c "select burst from abuse.limits where kind = 'address'")" = 30
run -c "update abuse.limits set burst = 10 where kind = 'address'"
run -o /dev/null -f database.sql
# Parallel inserts must not slip past the limit of three books together.
# The pause comes after the check, so that without its lock they would.
run -c "create function test.pause() returns trigger language plpgsql as 'begin perform pg_sleep(0.1); return new; end'" \
  -c "create trigger slow before insert on public.library_books for each row execute function test.pause()"
run -c "update public.library_limits set max_books = 3" -c "truncate public.library_books"
wait_all() {
  failed=0
  for pid in $workers; do wait "$pid" || failed=1; done
  test "$failed" = 0
}
workers=''
for n in 1 2 3 4 5 6 7 8 9 10; do
  run -c "set role authenticated" -c "set request.jwt.claim.sub = '11111111-1111-4111-8111-111111111111'" \
    -c "do \$\$ begin
      insert into public.library_books (id, user_id, name, format, size)
        values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'a', 'epub', 1);
    exception when raise_exception then if sqlerrm <> 'library_full' then raise; end if; end \$\$" &
  workers="$workers $!"
done
wait_all
test "$(run -At -c 'select count(*) from public.library_books')" = 3 || { echo "parallel library quota failed"; exit 1; }
run -c "create trigger slow before insert on abuse.attempts for each row execute function test.pause()"
# Run independent sessions. Count both outcomes so a failed worker cannot mimic a refusal.
for scenario in daily mailbox; do
  run -o /dev/null -c "select test.reset()" -c "update abuse.settings set daily_emails = 3, known_emails = 0"
  # Commit challenge creation before racing gate_start. Otherwise the shared
  # challenge bucket lock serializes the workers before they reach the quota.
  run -c "create temporary table batch as
    select n, public.gate_challenge(('198.18.' || n || '.1')::inet, test.dev(n), test.tr(n))->>'challenge' as challenge
    from generate_series(1,8) n" \
    -c "update abuse.challenges set bits = 1" \
    -c "select test.ok(count(challenge) = 8, 'eight challenges issued') from batch"
  workers=''
  expected=3
  for n in 1 2 3 4 5 6 7 8; do
    email="p$n@site.org"
    if [ "$scenario" = mailbox ]; then email="same+$n@site.org"; expected=1; fi
    run -At -c "select coalesce(public.gate_start('198.18.$n.1', test.dev($n), test.tr($n), '$email',
      id, test.solve(id, 1))->>'error', 'accepted') from abuse.challenges
      where device = abuse.key('device', test.dev($n))" >"$dir/result-$n" &
    workers="$workers $!"
  done
  wait_all
  cat "$dir"/result-* >"$dir/results"
  test "$(grep -cx accepted "$dir/results")" -eq "$expected"
  test "$(grep -cx slow_down "$dir/results")" -eq "$((8 - expected))"
  test "$(run -At -c 'select count(*) from abuse.attempts')" = "$expected"
  test "$(run -At -c 'select count(*) from abuse.permits')" = "$expected"
  echo "$scenario: $expected accepted, $((8 - expected)) throttled"
done
echo "database tests passed"

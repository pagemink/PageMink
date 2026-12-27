\set ON_ERROR_STOP 1
create schema test; grant usage on schema test to public;
create function test.ok(good boolean, what text) returns void language plpgsql as $$ begin if good is not true then raise exception 'FAILED: %', what; end if; end $$;
create function test.fails(query text, wanted text) returns void language plpgsql as $$
declare message text; begin
  begin execute query; exception when others then message := sqlerrm; end;
  if message is null or message not like '%' || wanted || '%' then raise exception 'FAILED: "%" gave %', query, coalesce(message, 'no error'); end if;
end $$;
create function test.solve(challenge text, bits int) returns text language plpgsql as $$
declare n bigint := 0; begin loop
  if abuse.zero_bits(sha256(convert_to(challenge || ':' || n, 'UTF8'))) >= bits then return n::text; end if; n := n + 1; end loop; end $$;
-- A whole sign-in request. Returns the gate's answer with the price that was paid.
create function test.start(ip inet, device text, traits text, email text) returns jsonb language plpgsql as $$
declare c jsonb; begin
  c := public.gate_challenge(ip, device, traits);
  if c ? 'error' then return c; end if;
  update abuse.challenges set bits = 1 where id = c ->> 'challenge';
  return public.gate_start(ip, device, traits, email, c ->> 'challenge', test.solve(c ->> 'challenge', 1)) || jsonb_build_object('bits', c -> 'bits');
end $$;
create function test.reset() returns void language sql as $$ truncate abuse.attempts, abuse.buckets, abuse.challenges, abuse.permits $$;
-- Auth sends one code a minute to a person, so let a minute pass.
create function test.minute() returns void language sql as $$ update abuse.attempts set at = at - interval '61 seconds' $$;
create function test.dev(n int) returns text language sql as $$ select md5('d' || n) $$;
create function test.tr(n int) returns text language sql as $$ select encode(sha256(convert_to('t' || n, 'UTF8')), 'hex') $$;

-- Helpers
select test.ok(abuse.zero_bits('\x00'::bytea) = 8 and abuse.zero_bits('\x01ff'::bytea) = 7 and abuse.zero_bits('\x80'::bytea) = 0 and abuse.zero_bits('\x001f'::bytea) = 11, 'leading zero bits');
select test.ok(abuse.mailbox('A.b+x@GMail.com') = 'ab@gmail.com' and abuse.mailbox('a.b+x@site.org') = 'a.b@site.org', 'one mailbox for its aliases');
select test.ok(abuse.address('2001:db8:1:2:3::9', false) = '2001:db8:1:2::/64' and abuse.address('203.0.113.9', true) = '203.0.113.0/24', 'address groups');

-- An ordinary person pays the lowest price, and only a solved, unused, own challenge counts.
do $$ declare c jsonb; r jsonb; n text; begin
  c := public.gate_challenge('203.0.113.1', test.dev(1), test.tr(1));
  perform test.ok((c ->> 'bits')::int = 16, 'lowest price');
  update abuse.challenges set bits = 10;
  n := test.solve(c ->> 'challenge', 10);
  perform test.ok(public.gate_start('203.0.113.1', test.dev(2), test.tr(1), 'a@site.org', c ->> 'challenge', n) ->> 'error' = 'challenge', 'challenge belongs to a device');
  perform test.ok(public.gate_start('203.0.113.1', test.dev(1), test.tr(1), 'a@site.org', c ->> 'challenge', n) = '{}', 'solved challenge works');
  perform test.ok(public.gate_start('203.0.113.1', test.dev(1), test.tr(1), 'a@site.org', c ->> 'challenge', n) ->> 'error' = 'challenge', 'challenge works once');
  perform test.ok((test.start('203.0.113.1', test.dev(1), test.tr(1), 'a+again@site.org') ->> 'retry')::int between 50 and 60, 'one code a minute');
  c := public.gate_challenge('203.0.113.1', test.dev(1), test.tr(1));
  perform test.ok(public.gate_start('203.0.113.1', test.dev(1), test.tr(1), 'a@site.org', c ->> 'challenge', (select min(g)::text from generate_series(0, 99) g where abuse.zero_bits(sha256(convert_to((c ->> 'challenge') || ':' || g, 'UTF8'))) < 5)) ->> 'error' = 'challenge', 'unsolved challenge fails');
  perform test.ok(public.gate_start('203.0.113.1', test.dev(1), test.tr(1), 'not an email', 'x', '1') ->> 'error' = 'invalid', 'bad email');
  perform test.ok(public.gate_challenge('203.0.113.1', null, null) ->> 'error' = 'invalid', 'missing device');
end $$;

-- Hooks: no account and no email without a permit, and a permit sends one email.
select test.ok(public.gate_before_user_created('{"user": {"email": "stranger@site.org"}}') #>> '{error,http_code}' = '403', 'direct sign-up is refused');
select test.ok(public.gate_before_user_created('{"user": {"email": "A@site.org"}}') = '{}', 'permitted sign-up passes');
select test.ok(not public.gate_permit('stranger@site.org'), 'direct email is refused');
select test.ok(public.gate_permit('a@site.org') and not public.gate_permit('a@site.org'), 'one email for each permit');
select test.ok(not exists (select from abuse.attempts where encode(email, 'escape') like '%site%'), 'emails are stored hashed');

-- Filling one mailbox, with aliases, from many devices and networks.
select test.reset();
do $$ declare sent int := 0; begin
  for i in 1 .. 60 loop perform test.minute(); if test.start(('198.18.' || i || '.1')::inet, test.dev(i), test.tr(i), 'vic.tim+' || i || '@gmail.com') ? 'error' then null; else sent := sent + 1; end if; end loop;
  perform test.ok(sent = 3, 'mailbox flood stops at 3, not ' || sent);
end $$;

-- One device, many addresses: the price climbs, then it stops.
select test.reset();
do $$ declare r jsonb; sent int := 0; top int := 0; begin
  for i in 1 .. 40 loop r := test.start(('198.18.' || i || '.1')::inet, test.dev(1), test.tr(1), 'u' || i || '@d' || i || '.org');
    if r ? 'error' then null; else sent := sent + 1; end if; top := greatest(top, coalesce((r ->> 'bits')::int, 0)); end loop;
  perform test.ok(sent <= 6 and top >= 22, format('one device: %s sent, top price %s', sent, top));
end $$;

-- A script that invents a new device each time from one address.
select test.reset();
do $$ declare r jsonb; sent int := 0; top int := 0; begin
  for i in 1 .. 200 loop r := test.start('198.18.0.1', test.dev(i), test.tr(i), 'u' || i || '@gmail.com');
    if r ? 'error' then null; else sent := sent + 1; end if; top := greatest(top, coalesce((r ->> 'bits')::int, 0)); end loop;
  perform test.ok(sent = 10 and top >= 18, format('one address: %s sent, top price %s', sent, top));
end $$;

-- A botnet with new everything cannot spend more than the day's emails,
-- and a device that signed in before still gets through.
select test.reset();
insert into auth.users (id, email) values ('11111111-1111-4111-8111-111111111111', 'regular@site.org'), ('22222222-2222-4222-8222-222222222222', 'other@site.org');
do $$ declare r jsonb; sent int := 0; begin
  perform test.ok(not test.start('203.0.113.7', test.dev(9999), test.tr(9999), 'regular@site.org') ? 'error', 'regular signs in');
  update auth.users set last_sign_in_at = now() where email = 'regular@site.org';
  perform test.ok((select confirmed from abuse.attempts), 'finished sign-in is recorded');
  for i in 1 .. 600 loop r := test.start(('198.' || 18 + i / 250 || '.' || i % 250 || '.' || 1 + i % 7)::inet, test.dev(i), test.tr(i), 'u' || i || '@gmail.com');
    if not r ? 'error' then sent := sent + 1; end if; end loop;
  perform test.ok(sent = 64, 'strangers leave 30 of 95 emails, sent ' || sent);
  perform test.ok((public.gate_challenge('198.51.100.1', test.dev(7777), test.tr(7777)) ->> 'bits')::int >= 23, 'price rises near the cap');
  perform test.minute();
  perform test.ok(not test.start('203.0.113.7', test.dev(9999), test.tr(9999), 'regular@site.org') ? 'error', 'known device is not locked out');
  perform test.ok(test.start('203.0.113.7', test.dev(9999), test.tr(9999), 'u9999@gmail.com') ->> 'error' = 'slow_down', 'a known device is a stranger to other mailboxes');
end $$;

-- Someone else asking for a person's codes neither locks them out nor gains their trust.
select test.reset();
do $$ declare sent int := 0; begin
  perform test.start('203.0.113.7', test.dev(1), test.tr(1), 'regular@site.org');
  update auth.users set last_sign_in_at = clock_timestamp() where email = 'regular@site.org';
  for i in 2 .. 30 loop perform test.minute();
    if not test.start(('198.18.' || i || '.1')::inet, test.dev(i), test.tr(i), 'regular@site.org') ? 'error' then sent := sent + 1; end if; end loop;
  perform test.ok(sent = 2, 'stranger emails to one person: ' || sent);
  perform test.minute();
  perform test.ok(not test.start('203.0.113.7', test.dev(1), test.tr(1), 'regular@site.org') ? 'error', 'the person still gets a code');
  update auth.users set last_sign_in_at = clock_timestamp() where email = 'regular@site.org';
  perform test.ok(not exists (select from abuse.attempts where confirmed and device <> abuse.key('device', test.dev(1))), 'other devices earn no trust');
end $$;

-- One IPv6 customer with 65,536 addresses cannot use up everyone's challenges,
-- and even an empty shared bucket leaves room for people who signed in before.
do $$ declare given int := 0; begin
  for i in 1 .. 400 loop
    if public.gate_challenge(('2001:db8:1:' || to_hex(i) || '::1')::inet, test.dev(i + 100), test.tr(i)) ? 'challenge' then given := given + 1; end if; end loop;
  perform test.ok(given between 200 and 202, 'challenges for one network: ' || given);
  perform test.ok(public.gate_challenge('192.0.2.1', test.dev(9000), test.tr(1)) ? 'challenge', 'other networks are not affected');
  update abuse.buckets set level = 3000, updated = clock_timestamp() where key = abuse.key('challenge-all', '');
  perform test.ok(public.gate_challenge('192.0.2.1', test.dev(9000), test.tr(1)) ->> 'error' = 'slow_down', 'shared challenges are used up');
  perform test.ok(public.gate_challenge('192.0.2.1', test.dev(1), test.tr(1)) ? 'challenge', 'a device that signed in still gets one');
end $$;

-- A school: 10 pupils, one address, the same laptops, all finishing sign-in.
select test.reset();
do $$ declare r jsonb; begin
  for i in 1 .. 10 loop
    insert into auth.users (email) values ('pupil' || i || '@school.org');
    r := test.start('203.0.113.50', test.dev(i), test.tr(1), 'pupil' || i || '@school.org');
    perform test.ok(not r ? 'error' and (r ->> 'bits')::int <= 17, format('pupil %s: %s', i, r));
    update auth.users set last_sign_in_at = now() where email = 'pupil' || i || '@school.org';
  end loop;
end $$;

-- Launch day with a larger mail plan: 200 identical phones behind different addresses, while a third never finish.
select test.reset();
update abuse.settings set daily_emails = 5000;
do $$ declare r jsonb; begin
  for i in 1 .. 200 loop
    r := test.start(('100.' || 64 + i % 60 || '.' || i || '.9')::inet, test.dev(i), test.tr(1), 'reader' || i || '@gmail.com');
    perform test.ok(not r ? 'error', format('phone %s: %s', i, r));
    if i % 3 > 0 then update abuse.attempts set confirmed = true where email = abuse.key('email', 'reader' || i || '@gmail.com'); end if;
  end loop;
end $$;
-- Even with every shared signal at its worst, only the device can lead to a refusal.
select test.reset();
insert into abuse.attempts (address, network, device, traits, email, domain)
  select abuse.key('address', '203.0.113.5/32'), abuse.key('network', '203.0.113.0/24'), abuse.key('device', i::text), abuse.key('traits', test.tr(1)), abuse.key('email', i::text), abuse.key('domain', 'gmail.com')
  from generate_series(1, 1000) i;
select test.ok(not test.start('203.0.113.5', test.dev(5000), test.tr(1), 'bystander@gmail.com') ? 'error', 'a bystander is only slowed down');
update abuse.settings set daily_emails = 95;

-- Waiting refills a bucket. Old rows go away.
select test.reset();
do $$ begin
  for i in 1 .. 5 loop perform test.start('203.0.113.1', test.dev(i), test.tr(i), 'b@site.org'); perform test.minute(); end loop;
  perform test.ok((test.start('203.0.113.1', test.dev(6), test.tr(6), 'b@site.org') ->> 'retry')::int between 1100 and 1200, 'says how long to wait');
  update abuse.buckets set updated = updated - interval '21 minutes';
  perform test.ok(not test.start('203.0.113.1', test.dev(6), test.tr(6), 'b@site.org') ? 'error', 'one more after a third of an hour');
  update abuse.attempts set at = now() - interval '31 days'; perform abuse.forget_old();
  perform test.ok(not exists (select from abuse.attempts), 'forgotten after 30 days');
end $$;

-- The public key reaches none of it.
set role anon;
select test.fails($q$select public.gate_challenge('1.1.1.1', 'a', 'b')$q$, 'permission denied');
select test.fails($q$select public.gate_start('1.1.1.1', 'a', 'b', 'c', 'd', 'e')$q$, 'permission denied');
select test.fails($q$select public.gate_permit('a')$q$, 'permission denied');
select test.fails($q$select * from abuse.attempts$q$, 'permission denied');
select test.fails($q$select * from public.library_books$q$, 'permission denied');
select test.fails($q$select public.library_usage()$q$, 'permission denied');
reset role;
set role service_role;
select test.ok(public.gate_challenge('203.0.113.1', test.dev(1), test.tr(1)) ? 'challenge', 'the server can ask');
reset role;
set role supabase_auth_admin;
select test.ok(public.gate_before_user_created('{"user": {"email": "x@y.org"}}') ? 'error', 'the hook can run');
reset role;

-- Library: people see and change only their own rows.
update public.library_limits set max_books = 2, max_bytes = 1000;
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-4111-8111-111111111111';
insert into public.library_books (id, user_id, name, format, size) values ('aaaaaaaa-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'a', 'epub', 400);
select test.fails($q$insert into public.library_books (id, user_id, name, format, size) values (gen_random_uuid(), '22222222-2222-4222-8222-222222222222', 'a', 'epub', 1)$q$, 'row-level security');
select test.fails($q$insert into public.library_books (id, user_id, name, format, size) values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'a', 'epub', 700)$q$, 'library_full');
select test.fails($q$update public.library_books set uploaded_at = now()$q$, 'permission denied');
select test.fails($q$select public.library_stored(null)$q$, 'permission denied');
-- Files need a row first, and the right place.
set storage.operation = 'storage.object.upload';
select test.fails($q$insert into storage.objects (bucket_id, name, metadata) values ('library', '11111111-1111-4111-8111-111111111111/nothing', '{"size": 1}')$q$, 'library_file_refused');
select test.fails($q$insert into storage.objects (bucket_id, name, metadata) values ('library', '22222222-2222-4222-8222-222222222222/aaaaaaaa-0000-4000-8000-000000000001', '{"size": 1}')$q$, 'library_file_refused');
select test.fails($q$select public.library_uploaded('aaaaaaaa-0000-4000-8000-000000000001')$q$, 'incomplete_upload');
-- Claiming 400 bytes and storing 5000 is refused, before and after the bytes arrive.
select test.fails($q$insert into storage.objects (bucket_id, name, metadata) values ('library', '11111111-1111-4111-8111-111111111111/aaaaaaaa-0000-4000-8000-000000000001', '{"size": 5000}')$q$, 'library_file_refused');
select test.fails($q$insert into storage.objects (bucket_id, name, metadata) values ('library', '11111111-1111-4111-8111-111111111111/aaaaaaaa-0000-4000-8000-000000000001', '{"contentLength": 5000}')$q$, 'library_file_refused');
insert into storage.objects (bucket_id, name, metadata) values ('library', '11111111-1111-4111-8111-111111111111/aaaaaaaa-0000-4000-8000-000000000001', '{"size": 400}');
select public.library_uploaded('aaaaaaaa-0000-4000-8000-000000000001');
select test.ok((select uploaded_at is not null from public.library_books), 'finished upload');
select test.fails($q$update storage.objects set metadata = '{"size": 50000}'$q$, 'library_file_refused');
select test.fails($q$update storage.objects set bucket_id = 'elsewhere'$q$, 'library_file_refused');
-- Downloads: signed in, one file at a time, up to the day's limit. No links to share, and no listing.
create temp view mine as select count(*) as n from storage.objects;
set storage.operation = 'storage.object.sign'; select test.ok((select n from mine) = 0, 'no signed link');
set storage.operation = 'storage.object.sign_many'; select test.ok((select n from mine) = 0, 'no signed links');
set storage.operation = 'storage.object.list'; select test.ok((select n from mine) = 0, 'no listing');
set storage.operation = 'storage.s3.object.get'; select test.ok((select n from mine) = 0, 'no other way to read');
set storage.operation = ''; select test.ok((select n from mine) = 0, 'an unknown request reads nothing');
reset role; update public.library_limits set max_read_per_day = 1000; set role authenticated;
set storage.operation = 'storage.object.get_authenticated';
select test.ok((select n from mine) = 1, 'first download'); select test.ok((select n from mine) = 1, 'second download');
select test.ok((select n from mine) = 0, 'a third 400 bytes would pass 1000');
reset role; select test.ok((select bytes = 800 from public.library_reads), 'counted'); update public.library_limits set max_read_per_day = 100000, total_read_per_day = 1000; set role authenticated;
select test.ok((select n from mine) = 0, 'the whole site has a limit too');
select test.fails($q$select * from public.library_reads$q$, 'permission denied');
reset role; update public.library_limits set total_read_per_day = 100000; set role authenticated;
set storage.operation = 'storage.object.delete_many';
-- A shrunken size is ignored, and a deleted book stays deleted even when the library is full.
update public.library_books set size = 1;
select test.ok((select size = 400 from public.library_books), 'size cannot be rewritten');
insert into public.library_books (id, user_id, name, format, size) values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', 'b', 'epub', 500);
insert into public.library_books (id, user_id, name, format, size, deleted_at) values ('aaaaaaaa-0000-4000-8000-000000000001', '11111111-1111-4111-8111-111111111111', 'a', 'epub', 400, now())
  on conflict (id) do update set deleted_at = excluded.deleted_at, size = excluded.size;
update public.library_books set deleted_at = null where id = 'aaaaaaaa-0000-4000-8000-000000000001';
select test.ok((select deleted_at is not null and uploaded_at is not null from public.library_books where id = 'aaaaaaaa-0000-4000-8000-000000000001'), 'deleted for good');
select test.ok((select name = 'deleted' and title = '' and author = '' from public.library_books where id = 'aaaaaaaa-0000-4000-8000-000000000001'), 'and its name is gone');
set request.jwt.claim.sub = '22222222-2222-4222-8222-222222222222';
select test.ok(not exists (select from public.library_books) and not exists (select from storage.objects), 'nothing of other people is visible');
select test.ok((public.library_usage() ->> 'books')::int = 0, 'own usage only');
update public.library_books set deleted_at = now(); delete from storage.objects;
reset role;
select test.ok((select count(*) = 1 from public.library_books where deleted_at is null) and (select count(*) = 1 from storage.objects), 'nothing of other people can be changed');
update public.library_limits set total_bytes = 450, max_bytes = 10000, max_books = 50;
set role authenticated;
select test.fails($q$insert into public.library_books (id, user_id, name, format, size) values (gen_random_uuid(), '22222222-2222-4222-8222-222222222222', 'a', 'epub', 100)$q$, 'site_full');
reset role;
update public.library_limits set total_bytes = 1000000, max_added_per_day = 3;
set role authenticated;
insert into public.library_books (id, user_id, name, format, size, deleted_at) select gen_random_uuid(), '22222222-2222-4222-8222-222222222222', 'a', 'epub', 1, now() from generate_series(1, 3);
select test.fails($q$insert into public.library_books (id, user_id, name, format, size, deleted_at) values (gen_random_uuid(), '22222222-2222-4222-8222-222222222222', 'a', 'epub', 1, now())$q$, 'too_many_uploads');
reset role;
update public.library_limits set max_added_per_day = 300, total_bytes = 90000000000;

-- Known devices share their network's own daily limit, so a few prepared accounts cannot use up the day.
select test.reset();
do $$ declare sent int := 0; begin
  for i in 1 .. 12 loop insert into abuse.attempts (address, network, device, traits, email, domain, confirmed, recipient, at)
    select abuse.key('address', 'x' || i), abuse.key('network', 'x' || i), abuse.key('device', test.dev(i)), abuse.key('traits', test.tr(i)), abuse.key('email', 'k' || i || '@site.org'), abuse.key('domain', 'site.org'), true, abuse.key('recipient', 'k' || i || '@site.org'), now() - interval '2 days'; end loop;
  for turn in 1 .. 4 loop for i in 1 .. 12 loop perform test.minute();
    if not test.start('203.0.113.1', test.dev(i), test.tr(i), 'k' || i || '@site.org') ? 'error' then sent := sent + 1; end if; end loop; end loop;
  perform test.ok(sent = 10, 'known devices behind one address: ' || sent);
end $$;
-- Two devices ask for one mailbox at once: neither is trusted for it.
select test.reset(); delete from auth.users where email = 'both@site.org';
insert into auth.users (email, encrypted_password) values ('both@site.org', 'chosen by a stranger');
select test.ok((select encrypted_password is null from auth.users where email = 'both@site.org'), 'no passwords');
select test.start('203.0.113.1', test.dev(1), test.tr(1), 'both@site.org'); select test.minute(); select test.start('198.18.0.9', test.dev(2), test.tr(2), 'both@site.org');
update auth.users set last_sign_in_at = clock_timestamp() where email = 'both@site.org';
select test.ok(not exists (select from abuse.attempts where confirmed), 'nobody borrows trust');
select test.ok(abuse.mailbox('A.b-c+x@pm.me') = abuse.mailbox('abc@protonmail.com') and abuse.mailbox('a@me.com') = abuse.mailbox('a@icloud.com'), 'aliases are one mailbox');
-- Accounts nobody finished are removed after a week.
insert into auth.users (email, created_at) values ('old@site.org', now() - interval '8 days'), ('new@site.org', now() - interval '1 day');
select abuse.forget_unfinished();
select test.ok(not exists (select from auth.users where email = 'old@site.org') and exists (select from auth.users where email in ('new@site.org', 'both@site.org')), 'unfinished accounts');

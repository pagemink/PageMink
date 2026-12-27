-- Abuse protection for sign-in. Run after schema.sql, as the project owner.
--
-- Nothing here can be reached with the public key. The `gate` function calls
-- gate_challenge and gate_start with the secret key. The two Auth hooks refuse
-- sign-ups and emails that did not come through the gate.
--
-- Addresses, devices, and emails are stored only as keyed hashes, for 30 days.

create schema if not exists abuse;
revoke all on schema abuse from public, anon, authenticated;

create table if not exists abuse.settings (
  only_row boolean primary key default true check (only_row),
  secret bytea not null default decode(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 'hex'),
  min_bits int not null default 16 check (min_bits between 14 and 24),
  max_bits int not null default 24 check (max_bits between 14 and 24),
  block_score float8 not null default 0.95
);
-- Keep daily_emails below the mail plan's daily limit (Resend's free plan: 100).
-- Strangers cannot use the last known_emails of them.
alter table abuse.settings add column if not exists daily_emails int not null default 95 check (daily_emails > 0);
alter table abuse.settings add column if not exists known_emails int not null default 30 check (known_emails >= 0);
do $$ begin
  if not exists (select from pg_constraint where conrelid = 'abuse.settings'::regclass and conname = 'valid_email_reserve') then
    alter table abuse.settings add constraint valid_email_reserve check (known_emails < daily_emails);
  end if;
end $$;
insert into abuse.settings default values on conflict do nothing;

-- `burst` requests at once, refilled evenly over `period`.
create table if not exists abuse.limits (
  kind text primary key,
  burst float8 not null check (burst >= 1),
  period interval not null check (period > interval '0')
);
insert into abuse.limits values
  ('challenge-address', 40, '10 minutes'),
  ('challenge-network', 200, '10 minutes'),
  ('challenge-all', 3000, '10 minutes'),
  ('challenge-known', 1000, '10 minutes'),
  ('email', 3, '1 hour'),
  ('email-day', 6, '1 day'),
  ('email-known', 4, '1 hour'),
  ('device', 6, '1 hour'),
  ('device-day', 12, '1 day'),
  ('address', 10, '1 hour'),
  ('address-day', 20, '1 day'),
  ('network', 30, '1 hour'),
  ('network-day', 30, '1 day'),
  ('address-known', 10, '1 day'),
  ('network-known', 20, '1 day')
on conflict do nothing;
-- Move earlier defaults to the current ones, but keep limits the owner chose.
update abuse.limits set burst = new.burst from (values ('email', 4, 3), ('address', 30, 10), ('network', 150, 30))
  as new (kind, old, burst) where limits.kind = new.kind and limits.burst = new.old
  and limits.period = interval '1 hour' and exists (select from abuse.limits where kind = 'all');
delete from abuse.limits where kind in ('all', 'all-known-devices');

create table if not exists abuse.buckets (
  key bytea primary key,
  level float8 not null default 0,
  updated timestamptz not null default now()
);
create index if not exists buckets_updated on abuse.buckets (updated);

create table if not exists abuse.challenges (
  id text primary key,
  device bytea not null,
  bits int not null,
  expires timestamptz not null
);
create index if not exists challenges_expires on abuse.challenges (expires);

create table if not exists abuse.attempts (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  address bytea not null,
  network bytea not null,
  device bytea not null,
  traits bytea not null,
  email bytea not null,
  domain bytea not null,
  confirmed boolean not null default false
);
alter table abuse.attempts add column if not exists known boolean not null default false;
-- Group aliases for quotas only. Attribute successful sign-ins to the exact Auth address.
-- Existing rows without an exact address must sign in again to earn the reserve.
alter table abuse.attempts add column if not exists recipient bytea;
create index if not exists attempts_at on abuse.attempts (at);
create index if not exists attempts_address on abuse.attempts (address, at);
create index if not exists attempts_network on abuse.attempts (network, at);
create index if not exists attempts_device on abuse.attempts (device, at);
create index if not exists attempts_traits on abuse.attempts (traits, at);
create index if not exists attempts_email on abuse.attempts (email, at);
create index if not exists attempts_domain on abuse.attempts (domain, at);

-- One email may be sent to this address. Lives for two minutes.
create table if not exists abuse.permits (
  email text primary key,
  expires timestamptz not null
);

alter table abuse.settings enable row level security;
alter table abuse.limits enable row level security;
alter table abuse.buckets enable row level security;
alter table abuse.challenges enable row level security;
alter table abuse.attempts enable row level security;
alter table abuse.permits enable row level security;

create or replace function abuse.key(kind text, value text) returns bytea
language sql stable set search_path = '' as $$
  select sha256(secret || convert_to(kind || ':' || value, 'UTF8')) from abuse.settings
$$;

-- The mailbox behind an address, so that a+1@ and a+2@ count as one.
create or replace function abuse.mailbox(email text) returns text
language sql immutable set search_path = '' as $$
  select case when host in ('gmail.com', 'googlemail.com') then replace(name, '.', '') || '@gmail.com'
    when host in ('proton.me', 'protonmail.com', 'pm.me') then translate(name, '.-_', '') || '@proton.me'
    when host in ('icloud.com', 'me.com', 'mac.com') then name || '@icloud.com'
    else name || '@' || host end
  from (select split_part(split_part(lower(email), '@', 1), '+', 1) as name, split_part(lower(email), '@', 2) as host) parts
$$;

-- An IPv6 customer usually holds a whole /64, so count that as one address.
create or replace function abuse.address(ip inet, wide boolean) returns text
language sql immutable set search_path = '' as $$
  select network(set_masklen(ip, case
    when family(ip) = 4 then case when wide then 24 else 32 end
    else case when wide then 48 else 64 end end))::text
$$;

-- Take one from every bucket, or from none. Returns the seconds to wait, or 0.
-- Callers list kinds in the same order, so two calls cannot deadlock.
create or replace function abuse.take(kinds text[], keys bytea[]) returns int
language plpgsql set search_path = '' as $$
declare
  wait float8 := 0;
  rate float8;
  allowed abuse.limits;
  held float8;
begin
  for i in 1 .. array_length(kinds, 1) loop
    select * into strict allowed from abuse.limits where kind = kinds[i];
    rate := allowed.burst / extract(epoch from allowed.period);
    insert into abuse.buckets (key) values (keys[i]) on conflict do nothing;
    update abuse.buckets
      set level = greatest(0, level - rate * extract(epoch from clock_timestamp() - updated)), updated = clock_timestamp()
      where key = keys[i] returning level into held;
    wait := greatest(wait, (held + 1 - allowed.burst) / rate);
  end loop;
  if wait > 0 then return ceil(wait); end if;
  update abuse.buckets set level = level + 1 where key = any (keys);
  return 0;
end $$;

-- How suspicious a sign-in looks, from 0 to 1.
--
-- Each signal counts the different mailboxes that asked for a code and never
-- used it. Old ones fade with a six-hour half-life. Mailboxes that did finish
-- signing in count in favour, so a school or an office that shares one address
-- stays cheap. Signals are combined as independent chances of abuse.
--
-- Strangers can share every signal except the device, so the other weights
-- together stay below settings.block_score: they raise the price, no more.
create or replace function abuse.score(address bytea, network bytea, device bytea, traits bytea, domain bytea default null)
returns float8 language plpgsql stable set search_path = '' as $$
#variable_conflict use_column
declare
  clean float8 := 1;
  signal record;
  strength float8;
begin
  for signal in select * from (values
    ('device', $3, 0.95, 1.5), ('address', $1, 0.6, 8.0), ('traits', $4, 0.4, 10.0),
    ('network', $2, 0.5, 40.0), ('domain', $5, 0.5, 12.0)
  ) as signals (field, value, weight, scale) where value is not null loop
    execute format($q$
      select greatest(0, coalesce(sum(power(0.5, extract(epoch from now() - last) / 21600) * case when done then -2 else 1 end), 0))
      from (select max(at) as last, bool_or(confirmed) as done from abuse.attempts
        where %I = $1 and at > now() - interval '2 days' group by email) mailboxes
    $q$, signal.field) into strength using signal.value;
    clean := clean * (1 - signal.weight * (1 - exp(-strength / signal.scale)));
  end loop;
  return 1 - clean;
end $$;

-- Emails since midnight UTC, when the mail plan's day starts.
create or replace function abuse.sent_today(out strangers int, out everyone int)
language sql volatile set search_path = '' as $$
  select (count(*) filter (where not known))::int, count(*)::int from abuse.attempts
    where at >= date_trunc('day', statement_timestamp(), 'UTC')
$$;

create or replace function abuse.zero_bits(hash bytea) returns int
language sql immutable set search_path = '' as $$
  select coalesce(min(i), length(hash) * 8)::int from generate_series(0, length(hash) * 8 - 1) as i
  where get_bit(hash, (i / 8) * 8 + 7 - i % 8) = 1
$$;

create or replace function abuse.forget_old() returns void
language sql set search_path = '' as $$
  delete from abuse.attempts where at < now() - interval '30 days';
  delete from abuse.challenges where expires < now();
  delete from abuse.permits where expires < now();
  delete from abuse.buckets where updated < now() - interval '2 days';
$$;

-- Someone typed an address and never signed in. It may not even be theirs, so it does not stay.
create or replace function abuse.forget_unfinished() returns void
language sql security definer set search_path = '' as $$
  delete from auth.users u where u.last_sign_in_at is null and u.created_at < now() - interval '7 days'
$$;

create or replace function public.gate_challenge(ip inet, device text, traits text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  settings abuse.settings;
  address bytea := abuse.key('address', abuse.address(ip, false));
  network bytea := abuse.key('network', abuse.address(ip, true));
  device_key bytea := abuse.key('device', device);
  everyone text;
  wait int;
  bits int;
  pressure float8;
  id text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  if ip is null or device !~ '^[0-9a-f]{32}$' or traits !~ '^[0-9a-f]{64}$' or device is null or traits is null then
    return jsonb_build_object('error', 'invalid');
  end if;
  perform abuse.forget_old();
  -- People who signed in here before have their own share, so a flood cannot lock them out.
  everyone := case when exists (select from abuse.attempts a where a.device = device_key and a.confirmed)
    then 'challenge-known' else 'challenge-all' end;
  wait := abuse.take(array['challenge-address', 'challenge-network', everyone],
    array[abuse.key('challenge-address', abuse.address(ip, false)),
      abuse.key('challenge-network', abuse.address(ip, true)), abuse.key(everyone, '')]);
  if wait > 0 then return jsonb_build_object('error', 'slow_down', 'retry', wait); end if;

  select * into settings from abuse.settings;
  -- Everyone pays a little more when the day's emails are running out.
  select strangers::float8 / greatest(1, settings.daily_emails - settings.known_emails) into pressure from abuse.sent_today();
  bits := settings.min_bits + round((settings.max_bits - settings.min_bits)
    * greatest(abuse.score(address, network, device_key, abuse.key('traits', traits)), least(1, pressure) ^ 3));
  insert into abuse.challenges values (id, device_key, bits, now() + interval '5 minutes');
  return jsonb_build_object('challenge', id, 'bits', bits,
    'expires', floor(extract(epoch from now() + interval '5 minutes') * 1000)::bigint);
end $$;

create or replace function public.gate_start(ip inet, device text, traits text, email text, challenge text, nonce text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  settings abuse.settings;
  address bytea := abuse.key('address', abuse.address(ip, false));
  network bytea := abuse.key('network', abuse.address(ip, true));
  device_key bytea := abuse.key('device', device);
  traits_key bytea := abuse.key('traits', traits);
  mailbox bytea;
  recipient_key bytea;
  domain bytea;
  needed int;
  wait int;
  known boolean;
  today record;
  wanted text := lower(btrim(email));
begin
  if ip is null or device is null or traits is null or email is null or challenge is null or nonce is null
    or device !~ '^[0-9a-f]{32}$' or traits !~ '^[0-9a-f]{64}$' or nonce !~ '^[0-9]{1,20}$'
    or length(wanted) > 254 or wanted !~ '^[^@\s<>",;:\\()]{1,64}@([a-z0-9-]{1,63}\.)+[a-z0-9-]{2,63}$' then
    return jsonb_build_object('error', 'invalid');
  end if;

  -- Deleting the challenge is what makes it work only once.
  delete from abuse.challenges c
    where c.id = gate_start.challenge and c.device = device_key and c.expires > now()
    returning c.bits into needed;
  if needed is null or abuse.zero_bits(sha256(convert_to(challenge || ':' || nonce, 'UTF8'))) < needed then
    return jsonb_build_object('error', 'challenge');
  end if;

  select * into settings from abuse.settings;
  recipient_key := abuse.key('recipient', wanted);
  mailbox := abuse.key('email', abuse.mailbox(wanted));
  domain := abuse.key('domain', split_part(wanted, '@', 2));
  if abuse.score(address, network, device_key, traits_key, domain) >= settings.block_score then
    return jsonb_build_object('error', 'slow_down', 'retry', 3600);
  end if;

  -- Known: this device signed in to this mailbox before. Strangers cannot use up
  -- what is kept for it, neither the mailbox's own limits nor the last emails of the day.
  known := exists (select from abuse.attempts a where a.device = device_key and a.email = mailbox and a.recipient = recipient_key and a.confirmed);

  -- One at a time, so that parallel requests cannot pass the day's limit together.
  perform pg_advisory_xact_lock(hashtextextended('abuse:start', 0));
  -- Auth sends one code a minute to a person. Refusing here keeps the newest
  -- attempt the one whose code was really sent, which abuse.signed_in relies on.
  select ceil(60 - extract(epoch from clock_timestamp() - max(a.at))) into wait from abuse.attempts a where a.email = mailbox;
  if wait > 0 then return jsonb_build_object('error', 'slow_down', 'retry', wait); end if;

  select * into today from abuse.sent_today();
  if today.everyone >= settings.daily_emails
    or (not known and today.strangers >= settings.daily_emails - settings.known_emails) then
    return jsonb_build_object('error', 'slow_down', 'retry',
      ceil(extract(epoch from date_trunc('day', statement_timestamp(), 'UTC') + interval '1 day' - statement_timestamp()))::int);
  end if;

  if known then
    wait := abuse.take(array['email-known', 'device', 'device-day', 'address-known', 'network-known'],
      array[abuse.key('email-known', encode(device_key || mailbox, 'hex')), device_key, abuse.key('device-day', device),
        abuse.key('address-known', abuse.address(ip, false)), abuse.key('network-known', abuse.address(ip, true))]);
  else
    wait := abuse.take(array['email', 'email-day', 'device', 'device-day', 'address', 'address-day', 'network', 'network-day'],
      array[mailbox, abuse.key('email-day', abuse.mailbox(wanted)), device_key, abuse.key('device-day', device),
        address, abuse.key('address-day', abuse.address(ip, false)), network, abuse.key('network-day', abuse.address(ip, true))]);
  end if;
  if wait > 0 then return jsonb_build_object('error', 'slow_down', 'retry', wait); end if;

  insert into abuse.attempts (at, address, network, device, traits, email, domain, known, recipient)
    values (clock_timestamp(), address, network, device_key, traits_key, mailbox, domain, known, recipient_key);
  insert into abuse.permits values (wanted, now() + interval '2 minutes')
    on conflict on constraint permits_pkey do update set expires = excluded.expires;
  return '{}'::jsonb;
end $$;

-- Called by the send-email hook. True once for each permitted email.
create or replace function public.gate_permit(email text) returns boolean
language sql security definer set search_path = '' as $$
  with used as (delete from abuse.permits p where p.email = lower(btrim(gate_permit.email)) and p.expires > now() returning 1)
  select exists (select from used)
$$;

-- Auth hook "Before User Created": no account without a permit.
create or replace function public.gate_before_user_created(event jsonb) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when exists (select from abuse.permits p where p.email = lower(event #>> '{user,email}') and p.expires > now())
    then '{}'::jsonb
    else '{"error": {"http_code": 403, "message": "Sign up on the website."}}'::jsonb end
$$;

-- A finished sign-in speaks for the device and address that asked for the code.
-- When two devices asked for the same mailbox at once, nobody can tell whose code was used, so neither earns trust.
create or replace function abuse.signed_in() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.email is not null and new.last_sign_in_at is not null and new.last_sign_in_at is distinct from old.last_sign_in_at then
    update abuse.attempts set confirmed = true where id = (select a.id from abuse.attempts a
      where a.email = abuse.key('email', abuse.mailbox(new.email)) and a.recipient = abuse.key('recipient', lower(btrim(new.email)))
        and a.at > now() - interval '10 minutes'
        and not exists (select from abuse.attempts b where b.recipient = a.recipient and b.device <> a.device and b.at > now() - interval '10 minutes')
      order by a.at desc, a.id desc limit 1);
  end if;
  return new;
end $$;
drop trigger if exists abuse_signed_in on auth.users;
create trigger abuse_signed_in after update of last_sign_in_at on auth.users
  for each row execute function abuse.signed_in();

-- People sign in with emailed codes only. Without this, someone could make an account for a
-- stranger's address with a password they know, and use it once the stranger confirms.
create or replace function abuse.no_password() returns trigger
language plpgsql security definer set search_path = '' as $$ begin new.encrypted_password := null; return new; end $$;
drop trigger if exists abuse_no_password on auth.users;
create trigger abuse_no_password before insert or update of encrypted_password on auth.users
  for each row execute function abuse.no_password();

revoke all on all functions in schema abuse from public, anon, authenticated;
revoke all on function public.gate_challenge(inet, text, text) from public, anon, authenticated;
revoke all on function public.gate_start(inet, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.gate_permit(text) from public, anon, authenticated;
revoke all on function public.gate_before_user_created(jsonb) from public, anon, authenticated;
grant execute on function public.gate_challenge(inet, text, text) to service_role;
grant execute on function public.gate_start(inet, text, text, text, text, text) to service_role;
grant execute on function public.gate_permit(text) to service_role;
grant usage on schema public to supabase_auth_admin;
grant execute on function public.gate_before_user_created(jsonb) to supabase_auth_admin;

-- Old rows are also removed by each request. The schedule covers quiet days.
do $$ begin
  create extension if not exists pg_cron;
  perform cron.schedule('pagemink-forget-old', '17 3 * * *', 'select abuse.forget_old(), abuse.forget_unfinished()');
exception when others then
  raise notice 'pg_cron is not available: run "select abuse.forget_old(), abuse.forget_unfinished()" every day yourself';
end $$;

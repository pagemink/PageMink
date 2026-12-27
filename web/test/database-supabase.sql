-- Just enough of Supabase's roles and tables to run our SQL.
create role anon; create role authenticated; create role service_role bypassrls; create role supabase_auth_admin;
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
create schema auth; create schema storage;
grant usage on schema auth, storage to anon, authenticated, service_role, supabase_auth_admin;
create table auth.users (id uuid primary key default gen_random_uuid(), email text, encrypted_password text, created_at timestamptz default now(), last_sign_in_at timestamptz);
grant all on auth.users to supabase_auth_admin;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text, name text, owner uuid, metadata jsonb, unique (bucket_id, name));
alter table storage.objects enable row level security;
grant all on storage.objects to authenticated, anon, service_role;
create function storage.foldername(name text) returns text[] language sql immutable as $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
create function storage.filename(name text) returns text language sql immutable as $$ select (string_to_array(name, '/'))[array_length(string_to_array(name, '/'), 1)] $$;
-- Storage says which request is running. These two match its own.
create function storage.allow_only_operation(expected text) returns boolean language sql stable as $$ select coalesce(regexp_replace(current_setting('storage.operation', true), '^storage\.', '') = regexp_replace(expected, '^storage\.', ''), false) $$;
create function storage.allow_any_operation(expected text[]) returns boolean language sql stable as $$ select exists (select from unnest(expected) e where storage.allow_only_operation(e)) $$;

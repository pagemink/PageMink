-- Synced library. Run as the project owner, then run abuse.sql.
create table if not exists public.library_books (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null check (length(name) between 1 and 1024),
  title text not null default '' check (length(title) <= 1024),
  author text not null default '' check (length(author) <= 1024),
  format text not null check (format in ('epub','md','docx','azw3','mobi','kepub.epub','htmlz','txt')),
  size bigint not null check (size between 1 and 52428800),
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  added_at timestamptz not null default now(),
  uploaded_at timestamptz
);
create index if not exists library_books_user on public.library_books (user_id, id);

-- The limits for each person, and for the whole site. The Pro plan includes
-- 100 GB of files, so total_bytes stays below that and nothing bills extra.
create table if not exists public.library_limits (
  only_row boolean primary key default true check (only_row),
  max_books int not null default 200,
  max_bytes bigint not null default 20000000,
  max_added_per_day int not null default 300,
  total_bytes bigint not null default 90000000000
);
-- Bytes downloaded in a day (UTC), for each person and for the whole site.
alter table public.library_limits add column if not exists max_read_per_day bigint not null default 100000000;
alter table public.library_limits add column if not exists total_read_per_day bigint not null default 5000000000;
insert into public.library_limits default values on conflict do nothing;
alter table public.library_limits enable row level security;
revoke all on public.library_limits from public, anon, authenticated;

-- What the stored files really take up, whatever size the browser claimed.
create or replace function public.library_stored(person uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum((metadata ->> 'size')::bigint), 0)::bigint from storage.objects
  where bucket_id = 'library' and (person is null or name like person::text || '/%')
$$;

create or replace function public.library_usage() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'books', (select count(*) from public.library_books where user_id = auth.uid() and deleted_at is null),
    'bytes', greatest(public.library_stored(auth.uid()),
      (select coalesce(sum(size), 0) from public.library_books where user_id = auth.uid() and deleted_at is null)),
    'max_books', max_books, 'max_bytes', max_bytes)
  from public.library_limits where auth.uid() is not null
$$;

create or replace function public.library_check() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  limits public.library_limits;
  books int;
  bytes bigint;
  today int;
begin
  if tg_op = 'UPDATE' then
    -- Once added, a book can only be deleted, and it stays deleted.
    if new.deleted_at is not null and old.deleted_at is null then
      old.deleted_at := now();
      -- Only the id stays, so that other devices learn that it is gone.
      old.name := 'deleted'; old.title := ''; old.author := '';
    end if;
    -- Browsers have no right to set this column; library_uploaded does.
    old.uploaded_at := new.uploaded_at;
    return old;
  end if;

  new.added_at := now();
  new.uploaded_at := null;
  if new.deleted_at is not null then new.name := 'deleted'; new.title := ''; new.author := ''; end if;
  -- This trigger also runs when an insert turns out to be an update.
  if exists (select from public.library_books where id = new.id) then return new; end if;
  -- One at a time for each person, so that parallel requests cannot pass together.
  perform pg_advisory_xact_lock(hashtextextended('library:' || new.user_id, 0));
  select * into limits from public.library_limits;
  select count(*) filter (where deleted_at is null), coalesce(sum(size) filter (where deleted_at is null), 0),
      count(*) filter (where added_at > now() - interval '1 day')
    into books, bytes, today from public.library_books where user_id = new.user_id;
  if today >= limits.max_added_per_day then raise exception 'too_many_uploads'; end if;
  if new.deleted_at is null and (books >= limits.max_books
      or greatest(bytes, public.library_stored(new.user_id)) + new.size > limits.max_bytes) then
    raise exception 'library_full';
  end if;
  if new.deleted_at is null and public.library_stored(null) + new.size > limits.total_bytes then
    raise exception 'site_full';
  end if;
  return new;
end $$;
drop trigger if exists library_check on public.library_books;
create trigger library_check before insert or update on public.library_books
  for each row execute function public.library_check();

-- Marks a book as complete once its whole file is stored.
create or replace function public.library_uploaded(book uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select from public.library_books b join storage.objects o
      on o.bucket_id = 'library' and o.name = b.user_id || '/' || b.id and (o.metadata ->> 'size')::bigint = b.size
      where b.id = book and b.user_id = auth.uid() and b.deleted_at is null) then
    raise exception 'incomplete_upload';
  end if;
  update public.library_books set uploaded_at = coalesce(uploaded_at, now()) where id = book and user_id = auth.uid();
end $$;

alter table public.library_books enable row level security;
revoke all on public.library_books from public, anon, authenticated;
grant select on public.library_books to authenticated;
grant insert (id, user_id, name, title, author, format, size, created_at, deleted_at),
  update (id, user_id, name, title, author, format, size, created_at, deleted_at) on public.library_books to authenticated;
drop policy if exists library_read on public.library_books;
create policy library_read on public.library_books for select to authenticated
  using (user_id = (select auth.uid()));
drop policy if exists library_insert on public.library_books;
create policy library_insert on public.library_books for insert to authenticated
  with check (user_id = (select auth.uid()));
drop policy if exists library_update on public.library_books;
create policy library_update on public.library_books for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

insert into storage.buckets (id, name, public, file_size_limit)
values ('library', 'library', false, 20000000)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;
-- The app sends every book as plain bytes. Nothing here is ever shown as a page, picture or video.
update storage.buckets set allowed_mime_types = '{application/octet-stream}' where id = 'library';

-- The last word on every stored file, however it was sent: it must belong to a book that was
-- added first and is not finished, be exactly as big as that book said, and fit both limits.
create or replace function public.library_file_check() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  bytes bigint := coalesce(new.metadata ->> 'size', new.metadata ->> 'contentLength')::bigint;
  limits public.library_limits;
  person uuid;
begin
  if tg_op = 'UPDATE' and old.bucket_id = 'library' and (new.bucket_id, new.name) is distinct from (old.bucket_id, old.name) then
    raise exception 'library_file_refused'; -- Moved out or renamed.
  end if;
  if new.bucket_id <> 'library' then return new; end if;
  -- One at a time, so that parallel uploads cannot pass a limit together.
  perform pg_advisory_xact_lock(hashtextextended('library-files', 0));
  select b.user_id into person from public.library_books b
    where new.name = b.user_id || '/' || b.id and b.deleted_at is null and b.uploaded_at is null
      and (bytes is null or bytes = b.size) for share;
  if person is null then raise exception 'library_file_refused'; end if;
  select * into limits from public.library_limits;
  if (select coalesce(sum((o.metadata ->> 'size')::bigint), 0) + coalesce(bytes, 0) > limits.total_bytes
      or coalesce(sum((o.metadata ->> 'size')::bigint) filter (where o.name like person || '/%'), 0) + coalesce(bytes, 0) > limits.max_bytes
      from storage.objects o where o.bucket_id = 'library' and o.name <> new.name) then
    raise exception 'library_full';
  end if;
  return new;
end $$;
create or replace trigger library_file_check before insert or update of bucket_id, name, metadata on storage.objects
  for each row execute function public.library_file_check();

create table if not exists public.library_reads (
  user_id uuid references auth.users(id) on delete cascade,
  day date,
  bytes bigint not null,
  primary key (user_id, day)
);
create index if not exists library_reads_day on public.library_reads (day);
alter table public.library_reads enable row level security;
revoke all on public.library_reads from public, anon, authenticated;

-- What a signed-in person may do with their own stored files: upload, delete, and download within
-- the day's limits. Not listed, so refused: links that work without signing in, which would
-- turn a private library into a place to share files. Every download is counted here.
create or replace function public.library_may(path text, bytes bigint) returns boolean
language plpgsql volatile cost 10000 security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'UTC')::date;
  limits public.library_limits;
begin
  if auth.uid() is null or path not like auth.uid() || '/%' then return false; end if;
  if storage.allow_any_operation(array['object.upload', 'object.delete_many']) then return true; end if;
  if not storage.allow_only_operation('object.get_authenticated') or bytes is null then return false; end if;
  perform pg_advisory_xact_lock(hashtextextended('library-reads', 0));
  select * into limits from public.library_limits;
  if (select coalesce(sum(r.bytes), 0) + library_may.bytes > limits.total_read_per_day
      or coalesce(sum(r.bytes) filter (where r.user_id = auth.uid()), 0) + library_may.bytes > limits.max_read_per_day
      from public.library_reads r where r.day = today) then
    return false;
  end if;
  delete from public.library_reads r where r.day < today - 1;
  insert into public.library_reads as r values (auth.uid(), today, library_may.bytes)
    on conflict (user_id, day) do update set bytes = r.bytes + excluded.bytes;
  return true;
end $$;

-- A file can be stored only for a book that was added first and is not finished.
create or replace function public.library_awaits(path text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select from public.library_books b, public.library_limits l
    where b.user_id = auth.uid() and path = b.user_id || '/' || b.id
      and b.deleted_at is null and b.uploaded_at is null
      and public.library_stored(b.user_id) < l.max_bytes and public.library_stored(null) < l.total_bytes)
$$;

drop policy if exists library_files on storage.objects;
drop policy if exists library_files_read on storage.objects;
create policy library_files_read on storage.objects for select to authenticated
  using (case when bucket_id = 'library' then public.library_may(name, (metadata ->> 'size')::bigint) else false end);
drop policy if exists library_files_delete on storage.objects;
create policy library_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'library' and (storage.foldername(name)) = array[(select auth.uid())::text]);
drop policy if exists library_files_add on storage.objects;
create policy library_files_add on storage.objects for insert to authenticated
  with check (bucket_id = 'library' and public.library_awaits(name));
drop policy if exists library_files_retry on storage.objects;
create policy library_files_retry on storage.objects for update to authenticated
  using (bucket_id = 'library' and (storage.foldername(name)) = array[(select auth.uid())::text])
  with check (bucket_id = 'library' and public.library_awaits(name));

revoke all on function public.library_stored(uuid), public.library_usage(), public.library_check(),
  public.library_uploaded(uuid), public.library_awaits(text), public.library_file_check(), public.library_may(text, bigint) from public, anon, authenticated;
grant execute on function public.library_usage(), public.library_uploaded(uuid), public.library_awaits(text), public.library_may(text, bigint) to authenticated;

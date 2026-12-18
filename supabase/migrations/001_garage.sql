-- Garage manuals: database, access rules and private storage.
-- Paste this whole file into Supabase > SQL Editor and press Run.
--
-- >>> BEFORE RUNNING: replace the email on the next line with the email you will sign up with.
-- That account becomes the admin automatically when it signs up.
do $$ begin perform set_config('garage.admin_email', 'you@example.com', false); end $$;

-- ---------------------------------------------------------------------------
-- Settings
create table if not exists public.app_settings (
  key text primary key,
  value text not null
);
alter table public.app_settings enable row level security;   -- no policies: hidden from the app
insert into public.app_settings (key, value)
values ('admin_email', lower(current_setting('garage.admin_email')))
on conflict (key) do update set value = excluded.value;

-- ---------------------------------------------------------------------------
-- Profiles: one per account. New accounts wait for approval.
create table if not exists public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  email       text not null default '',
  approved    boolean not null default false,
  is_admin    boolean not null default false,
  created_at  timestamptz not null default now(),
  approved_at timestamptz
);
alter table public.profiles enable row level security;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
declare boss text;
begin
  select value into boss from public.app_settings where key = 'admin_email';
  insert into public.profiles (id, email, approved, is_admin, approved_at)
  values (
    new.id,
    coalesce(new.email, ''),
    lower(coalesce(new.email, '')) = boss,
    lower(coalesce(new.email, '')) = boss,
    case when lower(coalesce(new.email, '')) = boss then now() end
  );
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.is_approved()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select approved from public.profiles where id = auth.uid()), false)
$$;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select approved and is_admin from public.profiles where id = auth.uid()), false)
$$;

drop policy if exists "read own profile, admins read all" on public.profiles;
create policy "read own profile, admins read all" on public.profiles
  for select to authenticated
  using (id = auth.uid() or public.is_admin());

drop policy if exists "admins change approvals" on public.profiles;
create policy "admins change approvals" on public.profiles
  for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- An admin can't remove their own admin rights or approval by accident.
create or replace function public.protect_self()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.id = auth.uid() and (new.approved is distinct from old.approved or new.is_admin is distinct from old.is_admin) then
    raise exception 'You can''t change your own approval or admin rights';
  end if;
  if new.approved and not old.approved then new.approved_at := now(); end if;
  new.email := old.email;
  return new;
end $$;
drop trigger if exists profiles_protect_self on public.profiles;
create trigger profiles_protect_self before update on public.profiles
  for each row execute function public.protect_self();

revoke insert, delete on public.profiles from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Bikes. shared = visible to every approved user (only admins create these);
-- otherwise it's in the owner's own garage.
create table if not exists public.bikes (
  id         uuid primary key default gen_random_uuid(),
  owner      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  shared     boolean not null default false,
  name       text not null check (char_length(name) between 1 and 60),
  note       text not null default '' check (char_length(note) <= 200),
  doc        text not null default 'owner''s manual' check (doc in ('owner''s manual', 'service manual')),
  color      text not null default '#888888' check (color ~ '^#[0-9a-fA-F]{6}$'),
  specs      int[] not null default '{}',
  quick      text[] not null default '{}',
  pages      int not null default 0,
  torques    int not null default 0,
  has_pdf    boolean not null default false,
  folder     text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint folder_matches check (
    folder = case when shared then 'shared/' || id::text else owner::text || '/' || id::text end
  )
);
alter table public.bikes enable row level security;

drop policy if exists "approved users read shared and own bikes" on public.bikes;
create policy "approved users read shared and own bikes" on public.bikes
  for select to authenticated
  using (public.is_approved() and (shared or owner = auth.uid()));

drop policy if exists "approved users add bikes" on public.bikes;
create policy "approved users add bikes" on public.bikes
  for insert to authenticated
  with check (public.is_approved() and owner = auth.uid() and (not shared or public.is_admin()));

drop policy if exists "owners and admins edit bikes" on public.bikes;
create policy "owners and admins edit bikes" on public.bikes
  for update to authenticated
  using (public.is_approved() and ((not shared and owner = auth.uid()) or (shared and public.is_admin())))
  with check (public.is_approved() and ((not shared and owner = auth.uid()) or (shared and public.is_admin())));

drop policy if exists "owners and admins remove bikes" on public.bikes;
create policy "owners and admins remove bikes" on public.bikes
  for delete to authenticated
  using (public.is_approved() and ((not shared and owner = auth.uid()) or (shared and public.is_admin())));

create or replace function public.bikes_touch()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.shared is distinct from old.shared or new.folder is distinct from old.folder or new.owner is distinct from old.owner then
    raise exception 'A bike can''t be moved between garages; add it again instead';
  end if;
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists bikes_touch on public.bikes;
create trigger bikes_touch before update on public.bikes
  for each row execute function public.bikes_touch();

-- ---------------------------------------------------------------------------
-- Private storage for manual text, torque tables and PDFs.
-- Paths: shared/<bike id>/...  or  <user id>/<bike id>/...
insert into storage.buckets (id, name, public, file_size_limit)
values ('manuals', 'manuals', false, 52428800)
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit;

drop policy if exists "garage read" on storage.objects;
create policy "garage read" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'manuals' and public.is_approved()
    and ((storage.foldername(name))[1] = 'shared' or (storage.foldername(name))[1] = auth.uid()::text)
  );

drop policy if exists "garage write" on storage.objects;
create policy "garage write" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'manuals' and public.is_approved()
    and (((storage.foldername(name))[1] = 'shared' and public.is_admin()) or (storage.foldername(name))[1] = auth.uid()::text)
  );

drop policy if exists "garage overwrite" on storage.objects;
create policy "garage overwrite" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'manuals' and public.is_approved()
    and (((storage.foldername(name))[1] = 'shared' and public.is_admin()) or (storage.foldername(name))[1] = auth.uid()::text)
  );

drop policy if exists "garage delete" on storage.objects;
create policy "garage delete" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'manuals' and public.is_approved()
    and (((storage.foldername(name))[1] = 'shared' and public.is_admin()) or (storage.foldername(name))[1] = auth.uid()::text)
  );

-- ---------------------------------------------------------------------------
-- Daily cap on Ask, so a lost phone or a bad actor can't run up your Anthropic bill.
create table if not exists public.ask_usage (
  user_id uuid not null references auth.users(id) on delete cascade,
  day     date not null default current_date,
  count   int  not null default 0,
  primary key (user_id, day)
);
alter table public.ask_usage enable row level security;   -- no policies: only the server function touches it

create or replace function public.bump_usage(p_user uuid, p_limit int)
returns boolean language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  insert into public.ask_usage (user_id, day, count) values (p_user, current_date, 1)
  on conflict (user_id, day) do update set count = public.ask_usage.count + 1
  returning count into n;
  return n <= p_limit;
end $$;
revoke all on function public.bump_usage(uuid, int) from public, anon, authenticated;
grant execute on function public.bump_usage(uuid, int) to service_role;

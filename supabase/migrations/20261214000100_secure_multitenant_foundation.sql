-- All-in-One-app: secure multi-tenant foundation
-- Additive only: does not alter or delete the existing shop_state table.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

do $$ begin create type public.business_status as enum ('pending','active','suspended');
exception when duplicate_object then null; end $$;
do $$ begin create type public.business_member_role as enum ('owner','admin','manager','staff');
exception when duplicate_object then null; end $$;
do $$ begin create type public.membership_status as enum ('invited','active','suspended');
exception when duplicate_object then null; end $$;
do $$ begin create type public.platform_admin_role as enum ('super_admin','support_admin','billing_admin');
exception when duplicate_object then null; end $$;

create table if not exists public.platform_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique,
  auth_email text not null unique,
  full_name text not null default '',
  phone text,
  contact_email text,
  preferred_language text not null default 'en' check (preferred_language in ('en','hi','ne')),
  avatar_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_profiles_username_format check (username = lower(username) and username ~ '^[a-z0-9][a-z0-9._-]{2,29}$')
);

create table if not exists public.businesses (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  business_type text not null,
  status public.business_status not null default 'pending',
  country_code char(2),
  currency_code char(3) not null default 'INR',
  timezone text not null default 'Asia/Kathmandu',
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint businesses_slug_format check (slug = lower(slug) and slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$')
);

create table if not exists public.branches (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  name text not null,
  code text,
  address text,
  phone text,
  is_main boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, code)
);

create table if not exists public.business_memberships (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  branch_id uuid references public.branches(id) on delete set null,
  role public.business_member_role not null default 'staff',
  status public.membership_status not null default 'active',
  invited_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, user_id)
);

create table if not exists public.platform_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role public.platform_admin_role not null,
  status public.membership_status not null default 'active',
  granted_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);

create index if not exists businesses_created_by_idx on public.businesses(created_by);
create index if not exists memberships_user_id_idx on public.business_memberships(user_id);
create index if not exists memberships_business_id_idx on public.business_memberships(business_id);
create index if not exists branches_business_id_idx on public.branches(business_id);

create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.platform_admins pa
    where pa.user_id = (select auth.uid()) and pa.status = 'active' and pa.role = 'super_admin'
  );
$$;

create or replace function private.is_business_member(target_business_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.business_memberships bm
    where bm.business_id = target_business_id and bm.user_id = (select auth.uid()) and bm.status = 'active'
  );
$$;

create or replace function private.has_business_role(target_business_id uuid, allowed_roles public.business_member_role[])
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.business_memberships bm
    where bm.business_id = target_business_id and bm.user_id = (select auth.uid())
      and bm.status = 'active' and bm.role = any(allowed_roles)
  );
$$;

create or replace function private.handle_new_auth_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare requested_username text;
begin
  requested_username := lower(trim(coalesce(new.raw_user_meta_data ->> 'username', '')));
  if requested_username = '' then
    requested_username := 'user_' || replace(left(new.id::text, 8), '-', '');
  end if;
  insert into public.platform_profiles (id, username, auth_email, full_name)
  values (new.id, requested_username, new.email, coalesce(new.raw_user_meta_data ->> 'full_name', ''));
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_platform_profile on auth.users;
create trigger on_auth_user_created_platform_profile
after insert on auth.users for each row execute function private.handle_new_auth_user();

alter table public.platform_profiles enable row level security;
alter table public.businesses enable row level security;
alter table public.branches enable row level security;
alter table public.business_memberships enable row level security;
alter table public.platform_admins enable row level security;

drop policy if exists profile_select_self on public.platform_profiles;
create policy profile_select_self on public.platform_profiles for select to authenticated
using (id = (select auth.uid()));
drop policy if exists profile_update_self on public.platform_profiles;
create policy profile_update_self on public.platform_profiles for update to authenticated
using (id = (select auth.uid())) with check (id = (select auth.uid()));

drop policy if exists business_select_members on public.businesses;
create policy business_select_members on public.businesses for select to authenticated
using (private.is_business_member(id) or private.is_platform_admin());
drop policy if exists business_update_managers on public.businesses;
create policy business_update_managers on public.businesses for update to authenticated
using (private.has_business_role(id, array['owner','admin']::public.business_member_role[]) or private.is_platform_admin())
with check (private.has_business_role(id, array['owner','admin']::public.business_member_role[]) or private.is_platform_admin());

drop policy if exists branch_select_members on public.branches;
create policy branch_select_members on public.branches for select to authenticated
using (private.is_business_member(business_id) or private.is_platform_admin());
drop policy if exists branch_insert_managers on public.branches;
create policy branch_insert_managers on public.branches for insert to authenticated
with check (private.has_business_role(business_id, array['owner','admin','manager']::public.business_member_role[]) or private.is_platform_admin());
drop policy if exists branch_update_managers on public.branches;
create policy branch_update_managers on public.branches for update to authenticated
using (private.has_business_role(business_id, array['owner','admin','manager']::public.business_member_role[]) or private.is_platform_admin())
with check (private.has_business_role(business_id, array['owner','admin','manager']::public.business_member_role[]) or private.is_platform_admin());

drop policy if exists membership_select_self_or_business on public.business_memberships;
create policy membership_select_self_or_business on public.business_memberships for select to authenticated
using (user_id = (select auth.uid()) or private.is_business_member(business_id) or private.is_platform_admin());

drop policy if exists platform_admin_select_self_or_superadmin on public.platform_admins;
create policy platform_admin_select_self_or_superadmin on public.platform_admins for select to authenticated
using (user_id = (select auth.uid()) or private.is_platform_admin());

grant usage on schema public to authenticated;
grant select, update on public.platform_profiles to authenticated;
grant select, update on public.businesses to authenticated;
grant select, insert, update on public.branches to authenticated;
grant select on public.business_memberships to authenticated;
grant select on public.platform_admins to authenticated;

grant usage on schema private to authenticated;
revoke all on function private.is_platform_admin() from public, anon;
revoke all on function private.is_business_member(uuid) from public, anon;
revoke all on function private.has_business_role(uuid, public.business_member_role[]) from public, anon;
revoke all on function private.handle_new_auth_user() from public, anon, authenticated;
grant execute on function private.is_platform_admin() to authenticated;
grant execute on function private.is_business_member(uuid) to authenticated;
grant execute on function private.has_business_role(uuid, public.business_member_role[]) to authenticated;

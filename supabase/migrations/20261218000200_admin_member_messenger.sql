-- Admin-centred private messaging for active business staff and members.
create table if not exists public.admin_member_conversations (
 id uuid primary key default gen_random_uuid(),
 business_id uuid not null references public.businesses(id) on delete cascade,
 target_user_id uuid not null references auth.users(id) on delete cascade,
 target_name text not null,
 target_role text not null default 'staff',
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 last_message_at timestamptz not null default now(),
 unique (business_id,target_user_id)
);
create table if not exists public.admin_member_messages (
 id uuid primary key default gen_random_uuid(),
 conversation_id uuid not null references public.admin_member_conversations(id) on delete cascade,
 sender_id uuid not null references auth.users(id) on delete cascade,
 body text not null check (length(trim(body)) between 1 and 4000),
 created_at timestamptz not null default now(),
 read_at timestamptz
);
alter table public.admin_member_conversations enable row level security;
alter table public.admin_member_messages enable row level security;
grant select,insert,update,delete on public.admin_member_conversations to authenticated;
grant select,insert,update,delete on public.admin_member_messages to authenticated;

create policy admin_member_conversations_select on public.admin_member_conversations for select to authenticated
using (target_user_id=(select auth.uid())
 or exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=admin_member_conversations.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')));

create policy admin_member_conversations_insert on public.admin_member_conversations for insert to authenticated
with check (created_by=(select auth.uid()) and
 (exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=admin_member_conversations.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin'))));

create policy admin_member_conversations_update on public.admin_member_conversations for update to authenticated
using (exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=admin_member_conversations.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')))
with check (exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=admin_member_conversations.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')));

create policy admin_member_messages_select on public.admin_member_messages for select to authenticated
using (exists(select 1 from public.admin_member_conversations c where c.id=conversation_id and
 (c.target_user_id=(select auth.uid())
 or exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=c.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')))));

create policy admin_member_messages_insert on public.admin_member_messages for insert to authenticated
with check (sender_id=(select auth.uid()) and exists(select 1 from public.admin_member_conversations c where c.id=conversation_id and
 (c.target_user_id=(select auth.uid())
 or exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=c.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')))));

create policy admin_member_messages_update on public.admin_member_messages for update to authenticated
using (exists(select 1 from public.admin_member_conversations c where c.id=conversation_id and
 (c.target_user_id=(select auth.uid())
 or exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=c.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')))))
with check (exists(select 1 from public.admin_member_conversations c where c.id=conversation_id and
 (c.target_user_id=(select auth.uid())
 or exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=c.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')))));

create policy admin_member_messages_delete on public.admin_member_messages for delete to authenticated
using (exists(select 1 from public.admin_member_conversations c where c.id=conversation_id and
 (exists(select 1 from public.platform_admins pa where pa.user_id=(select auth.uid()) and pa.status='active')
 or exists(select 1 from public.business_memberships bm where bm.business_id=c.business_id and bm.user_id=(select auth.uid()) and bm.status='active' and bm.role in ('owner','admin')))));

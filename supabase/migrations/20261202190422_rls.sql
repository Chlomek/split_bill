-- Shared groups: access rules.
--
-- The app never touches these tables directly: every read and write goes
-- through the functions in the next migration, which check membership.
-- So the Data API roles get no table privileges at all, and RLS is on with
-- member-only read policies as a second line of defence.

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

-- True when the calling user is a member of the group.
create or replace function private.is_member(p_group_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.group_members m
    where m.group_id = p_group_id
      and m.user_id = (select auth.uid())
  );
$$;
revoke execute on function private.is_member(uuid) from public, anon;
grant execute on function private.is_member(uuid) to authenticated;

-- No direct table access for the API roles.
revoke all on
  public.profiles, public.groups, public.group_members, public.expenses,
  public.expense_items, public.expense_splits, public.expense_revisions,
  public.settlements
from anon, authenticated;

alter table public.profiles enable row level security;
alter table public.groups enable row level security;
alter table public.group_members enable row level security;
alter table public.expenses enable row level security;
alter table public.expense_items enable row level security;
alter table public.expense_splits enable row level security;
alter table public.expense_revisions enable row level security;
alter table public.settlements enable row level security;

create policy "own or shared-group profile" on public.profiles
  for select to authenticated
  using (
    id = (select auth.uid())
    or exists (
      select 1
      from public.group_members theirs
      where theirs.user_id = profiles.id
        and (select private.is_member(theirs.group_id))
    )
  );

create policy "members read groups" on public.groups
  for select to authenticated
  using ((select private.is_member(id)));

create policy "members read members" on public.group_members
  for select to authenticated
  using ((select private.is_member(group_id)));

create policy "members read expenses" on public.expenses
  for select to authenticated
  using ((select private.is_member(group_id)));

create policy "members read settlements" on public.settlements
  for select to authenticated
  using ((select private.is_member(group_id)));

create policy "members read expense items" on public.expense_items
  for select to authenticated
  using (exists (
    select 1 from public.expenses e
    where e.id = expense_items.expense_id
      and (select private.is_member(e.group_id))
  ));

create policy "members read expense splits" on public.expense_splits
  for select to authenticated
  using (exists (
    select 1 from public.expenses e
    where e.id = expense_splits.expense_id
      and (select private.is_member(e.group_id))
  ));

create policy "members read expense revisions" on public.expense_revisions
  for select to authenticated
  using (exists (
    select 1 from public.expenses e
    where e.id = expense_revisions.expense_id
      and (select private.is_member(e.group_id))
  ));

-- "Odpojit od telefonu" is for the group's creator only, never unlinks the
-- creator, and leaves a note in the group's history that every member sees.
--
-- Before, any member could unlink anyone but themselves. Anyone holding the
-- invite code could then take over that person's place, and unlinking the
-- creator handed the right to delete the whole group to whoever claimed it.

create table public.group_events (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.groups (id) on delete cascade,
  kind text not null check (kind in ('unlink')),
  actor_member_id uuid not null references public.group_members (id) on delete cascade,
  target_member_id uuid not null references public.group_members (id) on delete cascade,
  created_at timestamptz not null default now()
);

create index group_events_group_id_idx on public.group_events (group_id);
create index group_events_actor_member_id_idx on public.group_events (actor_member_id);
create index group_events_target_member_id_idx on public.group_events (target_member_id);

-- Same model as the other tables: no direct access, reads through
-- get_my_data; RLS as defence in depth.
revoke all on table public.group_events from anon, authenticated;
alter table public.group_events enable row level security;
create policy "members read group events" on public.group_events
  for select to authenticated
  using ((select private.is_member(group_id)));

create or replace function public.unlink_member(p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_member public.group_members;
  v_creator uuid;
  v_me uuid;
begin
  select * into v_member from public.group_members where id = p_member_id;
  if not found then
    raise exception using errcode = 'SB404', message = 'member not found';
  end if;
  perform private.require_member(v_member.group_id);

  select g.created_by_member_id into v_creator
  from public.groups g where g.id = v_member.group_id;
  v_me := private.my_member_id(v_member.group_id);

  if v_me is distinct from v_creator then
    raise exception using errcode = 'SB403', message = 'only the creator can unlink members';
  end if;
  if p_member_id = v_creator then
    raise exception using errcode = 'SB403', message = 'the creator cannot be unlinked';
  end if;
  if v_member.user_id is null then
    return; -- already without a phone
  end if;

  update public.group_members
  set user_id = null, is_virtual = true
  where id = p_member_id;

  insert into public.group_events (group_id, kind, actor_member_id, target_member_id)
  values (v_member.group_id, 'unlink', v_me, p_member_id);
end;
$$;

create or replace function public.get_my_data()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
begin
  return (
    with my_groups as (
      select m.group_id from public.group_members m where m.user_id = v_uid
    ),
    live_expenses as (
      select e.* from public.expenses e
      where e.group_id in (select group_id from my_groups) and e.deleted_at is null
    )
    select jsonb_build_object(
      'groups', coalesce((select jsonb_agg(to_jsonb(g)) from public.groups g
                          where g.id in (select group_id from my_groups)), '[]'),
      'members', coalesce((select jsonb_agg(to_jsonb(m)) from public.group_members m
                           where m.group_id in (select group_id from my_groups)), '[]'),
      'expenses', coalesce((select jsonb_agg(to_jsonb(e)) from live_expenses e), '[]'),
      'expense_items', coalesce((select jsonb_agg(to_jsonb(i)) from public.expense_items i
                                 where i.expense_id in (select id from live_expenses)), '[]'),
      'expense_splits', coalesce((select jsonb_agg(to_jsonb(s)) from public.expense_splits s
                                  where s.expense_id in (select id from live_expenses)), '[]'),
      'settlements', coalesce((select jsonb_agg(to_jsonb(s)) from public.settlements s
                               where s.group_id in (select group_id from my_groups)
                                 and s.deleted_at is null), '[]'),
      'events', coalesce((select jsonb_agg(to_jsonb(ev)) from public.group_events ev
                          where ev.group_id in (select group_id from my_groups)), '[]')
    )
  );
end;
$$;

-- create or replace keeps grants; restated so this file stands alone.
revoke execute on function public.unlink_member(uuid), public.get_my_data() from public, anon;
grant execute on function public.unlink_member(uuid), public.get_my_data() to authenticated;

-- Shared groups: the only way the app reads and writes data.
--
-- Every function runs as its owner (security definer) because the API roles
-- have no table privileges. Each one therefore checks the caller itself:
-- signed in (auth.uid()), and a member of the group it touches. Error codes:
--   SB403  not signed in, not a member, or not allowed
--   SB404  invite code or row not found
--   SB409  conflict: the server has a newer version (or the row is gone)

-- Helpers (private schema: not reachable through the API) ------------------

create or replace function private.require_user()
returns uuid
language plpgsql
stable
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'SB403', message = 'not signed in';
  end if;
  return v_uid;
end;
$$;

create or replace function private.require_member(p_group_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_group_id is null or not exists (
    select 1 from public.group_members m
    where m.group_id = p_group_id and m.user_id = auth.uid()
  ) then
    raise exception using errcode = 'SB403', message = 'not a member of this group';
  end if;
end;
$$;

-- The caller's member row in a group (null if not a member).
create or replace function private.my_member_id(p_group_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select m.id from public.group_members m
  where m.group_id = p_group_id and m.user_id = auth.uid();
$$;

-- Fails unless every given member id belongs to the group, so an expense or
-- settlement can never point at someone from another group.
create or replace function private.require_members_of(p_group_id uuid, p_member_ids uuid[])
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if exists (
    select 1 from unnest(p_member_ids) as ids(member_id)
    where not exists (
      select 1 from public.group_members m
      where m.id = ids.member_id and m.group_id = p_group_id
    )
  ) then
    raise exception using errcode = 'SB403', message = 'member is not in this group';
  end if;
end;
$$;

create or replace function private.normalize_invite_code(p_code text)
returns text
language sql
immutable
set search_path = ''
as $$
  select upper(regexp_replace(coalesce(p_code, ''), '[\s-]', '', 'g'));
$$;

revoke all on all functions in schema private from public, anon;
grant execute on all functions in schema private to authenticated;

-- Profile ----------------------------------------------------------------

create or replace function public.rename_me(p_display_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
begin
  insert into public.profiles (id, display_name)
  values (v_uid, p_display_name)
  on conflict (id) do update set display_name = excluded.display_name;

  update public.group_members
  set display_name = p_display_name
  where user_id = v_uid;
end;
$$;

-- Groups and members -------------------------------------------------------

create or replace function public.create_group(p_group jsonb, p_member jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_group_id uuid := (p_group ->> 'id')::uuid;
  v_member_id uuid := (p_member ->> 'id')::uuid;
begin
  -- Retried call: already created.
  if exists (select 1 from public.groups where id = v_group_id) then
    return;
  end if;

  insert into public.groups
    (id, name, type, invite_code, created_by, created_by_member_id, created_at)
  values (
    v_group_id,
    p_group ->> 'name',
    coalesce(p_group ->> 'type', 'other'),
    private.normalize_invite_code(p_group ->> 'invite_code'),
    v_uid,
    v_member_id,
    coalesce((p_group ->> 'created_at')::timestamptz, now())
  );

  insert into public.group_members (id, group_id, user_id, display_name, is_virtual)
  values (v_member_id, v_group_id, v_uid, p_member ->> 'display_name', false);
end;
$$;

create or replace function public.rename_group(p_group_id uuid, p_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_user();
  perform private.require_member(p_group_id);
  update public.groups set name = p_name where id = p_group_id;
end;
$$;

create or replace function public.delete_group(p_group_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_user();
  perform private.require_member(p_group_id);
  if (select created_by_member_id from public.groups where id = p_group_id)
     is distinct from private.my_member_id(p_group_id) then
    raise exception using errcode = 'SB403', message = 'only the creator can delete the group';
  end if;
  delete from public.groups where id = p_group_id;
end;
$$;

create or replace function public.add_virtual_member(p_member jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_group_id uuid := (p_member ->> 'group_id')::uuid;
begin
  perform private.require_user();
  perform private.require_member(v_group_id);
  insert into public.group_members (id, group_id, user_id, display_name, is_virtual)
  values ((p_member ->> 'id')::uuid, v_group_id, null, p_member ->> 'display_name', true)
  on conflict (id) do nothing;
end;
$$;

-- Expenses -----------------------------------------------------------------

-- Creates an expense (p_expected_updated_at null) or edits one (the
-- updated_at the phone last saw). Returns the stored updated_at.
create or replace function public.save_expense(
  p_expense jsonb,
  p_items jsonb,
  p_splits jsonb,
  p_expected_updated_at timestamptz
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_id uuid := (p_expense ->> 'id')::uuid;
  v_group_id uuid := (p_expense ->> 'group_id')::uuid;
  v_payer uuid := (p_expense ->> 'paid_by_member_id')::uuid;
  v_existing public.expenses;
  v_updated_at timestamptz;
begin
  perform private.require_member(v_group_id);
  perform private.require_members_of(
    v_group_id,
    array[v_payer] || array(
      select (s ->> 'member_id')::uuid from jsonb_array_elements(coalesce(p_splits, '[]')) s
    )
  );

  select * into v_existing from public.expenses where id = v_id for update;

  if p_expected_updated_at is null then
    -- Creating. A retry of a create that already reached the server (or of an
    -- expense deleted since) changes nothing, so nothing is duplicated or
    -- brought back.
    if found then
      return v_existing.updated_at;
    end if;

    insert into public.expenses
      (id, group_id, paid_by_member_id, total_amount, title, source,
       created_at, created_by, updated_at)
    values (
      v_id, v_group_id, v_payer,
      (p_expense ->> 'total_amount')::numeric,
      p_expense ->> 'title',
      p_expense ->> 'source',
      coalesce((p_expense ->> 'created_at')::timestamptz, now()),
      v_uid,
      now()
    )
    returning updated_at into v_updated_at;
  else
    if not found then
      raise exception using errcode = 'SB404', message = 'expense not found';
    end if;
    if v_existing.group_id <> v_group_id then
      raise exception using errcode = 'SB403', message = 'expense belongs to another group';
    end if;
    if v_existing.deleted_at is not null
       or date_trunc('milliseconds', v_existing.updated_at)
          <> date_trunc('milliseconds', p_expected_updated_at) then
      raise exception using errcode = 'SB409', message = 'expense was changed meanwhile';
    end if;

    insert into public.expense_revisions (expense_id, snapshot, changed_by)
    values (
      v_id,
      jsonb_build_object(
        'expense', to_jsonb(v_existing),
        'items', coalesce((select jsonb_agg(to_jsonb(i)) from public.expense_items i where i.expense_id = v_id), '[]'),
        'splits', coalesce((select jsonb_agg(to_jsonb(s)) from public.expense_splits s where s.expense_id = v_id), '[]')
      ),
      v_uid
    );

    update public.expenses set
      paid_by_member_id = v_payer,
      total_amount = (p_expense ->> 'total_amount')::numeric,
      title = p_expense ->> 'title',
      source = p_expense ->> 'source',
      -- clock_timestamp: two edits in one transaction still differ.
      updated_at = clock_timestamp(),
      updated_by = v_uid
    where id = v_id
    returning updated_at into v_updated_at;

    delete from public.expense_items where expense_id = v_id;
    delete from public.expense_splits where expense_id = v_id;
  end if;

  insert into public.expense_items
    (id, expense_id, name, quantity, line_total, discount, everyone, rest_to_everyone, pieces)
  select r.id, v_id, r.name, coalesce(r.quantity, 1), r.line_total,
         coalesce(r.discount, 0), coalesce(r.everyone, false),
         coalesce(r.rest_to_everyone, false), coalesce(r.pieces, '{}')
  from jsonb_populate_recordset(null::public.expense_items, coalesce(p_items, '[]')) r;

  insert into public.expense_splits (id, expense_id, member_id, amount_owed)
  select r.id, v_id, r.member_id, r.amount_owed
  from jsonb_populate_recordset(null::public.expense_splits, coalesce(p_splits, '[]')) r;

  return v_updated_at;
end;
$$;

create or replace function public.delete_expense(p_expense_id uuid, p_expected_updated_at timestamptz)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_existing public.expenses;
begin
  select * into v_existing from public.expenses where id = p_expense_id for update;
  if not found then
    raise exception using errcode = 'SB404', message = 'expense not found';
  end if;
  perform private.require_member(v_existing.group_id);
  if v_existing.deleted_at is not null then
    return; -- already deleted
  end if;
  if p_expected_updated_at is not null
     and date_trunc('milliseconds', v_existing.updated_at)
         <> date_trunc('milliseconds', p_expected_updated_at) then
    raise exception using errcode = 'SB409', message = 'expense was changed meanwhile';
  end if;
  update public.expenses
  set deleted_at = now(), deleted_by = v_uid
  where id = p_expense_id;
end;
$$;

create or replace function public.expense_revision_count(p_expense_id uuid)
returns integer
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform private.require_user();
  perform private.require_member((select group_id from public.expenses where id = p_expense_id));
  return (select count(*)::integer from public.expense_revisions where expense_id = p_expense_id);
end;
$$;

-- Settlements --------------------------------------------------------------

create or replace function public.add_settlement(p_settlement jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_group_id uuid := (p_settlement ->> 'group_id')::uuid;
  v_from uuid := (p_settlement ->> 'from_member_id')::uuid;
  v_to uuid := (p_settlement ->> 'to_member_id')::uuid;
begin
  perform private.require_member(v_group_id);
  perform private.require_members_of(v_group_id, array[v_from, v_to]);
  insert into public.settlements
    (id, group_id, from_member_id, to_member_id, amount, created_at, created_by)
  values (
    (p_settlement ->> 'id')::uuid, v_group_id, v_from, v_to,
    (p_settlement ->> 'amount')::numeric,
    coalesce((p_settlement ->> 'created_at')::timestamptz, now()),
    v_uid
  )
  on conflict (id) do nothing;
end;
$$;

create or replace function public.delete_settlement(p_settlement_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_group_id uuid;
begin
  select group_id into v_group_id from public.settlements where id = p_settlement_id;
  if not found then
    raise exception using errcode = 'SB404', message = 'settlement not found';
  end if;
  perform private.require_member(v_group_id);
  update public.settlements
  set deleted_at = coalesce(deleted_at, now()),
      deleted_by = coalesce(deleted_by, v_uid)
  where id = p_settlement_id;
end;
$$;

-- Reading ------------------------------------------------------------------

-- Everything in the caller's groups, without deleted expenses and
-- settlements. Row shapes match the app models' JSON.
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
                                 and s.deleted_at is null), '[]')
    )
  );
end;
$$;

-- Invites ------------------------------------------------------------------

create or replace function public.preview_invite(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_group public.groups;
begin
  perform private.require_user();
  select * into v_group from public.groups
  where invite_code = private.normalize_invite_code(p_code);
  if not found then
    raise exception using errcode = 'SB404', message = 'invite code not found';
  end if;
  return jsonb_build_object(
    'group_id', v_group.id,
    'group_name', v_group.name,
    'placeholders', coalesce((
      select jsonb_agg(jsonb_build_object('id', m.id, 'display_name', m.display_name)
                       order by m.display_name)
      from public.group_members m
      where m.group_id = v_group.id and m.user_id is null
    ), '[]')
  );
end;
$$;

create or replace function public.join_group(p_code text, p_claim_member_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_group_id uuid;
  v_name text;
begin
  select id into v_group_id from public.groups
  where invite_code = private.normalize_invite_code(p_code);
  if not found then
    raise exception using errcode = 'SB404', message = 'invite code not found';
  end if;

  if private.my_member_id(v_group_id) is not null then
    return v_group_id; -- already a member
  end if;

  select nullif(display_name, '') into v_name from public.profiles where id = v_uid;

  if p_claim_member_id is not null then
    update public.group_members
    set user_id = v_uid, is_virtual = false,
        display_name = coalesce(v_name, display_name)
    where id = p_claim_member_id and group_id = v_group_id and user_id is null;
    if not found then
      raise exception using errcode = 'SB409', message = 'this member is already taken';
    end if;
  else
    insert into public.group_members (id, group_id, user_id, display_name, is_virtual)
    values (gen_random_uuid(), v_group_id, v_uid, coalesce(v_name, 'Člen'), false);
  end if;

  return v_group_id;
end;
$$;

-- Turns a member back into a placeholder, so someone on a new phone can
-- claim it again.
create or replace function public.unlink_member(p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_member public.group_members;
begin
  select * into v_member from public.group_members where id = p_member_id;
  if not found then
    raise exception using errcode = 'SB404', message = 'member not found';
  end if;
  perform private.require_member(v_member.group_id);
  if v_member.user_id = v_uid then
    raise exception using errcode = 'SB403', message = 'cannot unlink yourself';
  end if;
  update public.group_members
  set user_id = null, is_virtual = true
  where id = p_member_id;
end;
$$;

-- Migration of data saved on a phone --------------------------------------

-- One-time upload of groups that were saved only on this phone. Same keys as
-- get_my_data; groups carry created_by_member_id. Rows that already exist are
-- left alone, so an interrupted upload can simply run again. It never writes
-- into a group the caller is not a member of, and only ever links members to
-- the caller.
create or replace function public.import_local_data(p_data jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_group_ids uuid[];
  v_expense_ids uuid[];
begin
  select coalesce(array_agg((g ->> 'id')::uuid), '{}') into v_group_ids
  from jsonb_array_elements(coalesce(p_data -> 'groups', '[]')) g;

  if exists (
    select 1 from public.groups g
    where g.id = any (v_group_ids) and private.my_member_id(g.id) is null
  ) then
    raise exception using errcode = 'SB403', message = 'group belongs to someone else';
  end if;

  insert into public.groups (id, name, type, invite_code, created_by, created_by_member_id, created_at)
  select r.id, r.name, coalesce(r.type, 'other'), private.normalize_invite_code(r.invite_code),
         v_uid, r.created_by_member_id, coalesce(r.created_at, now())
  from jsonb_populate_recordset(null::public.groups, coalesce(p_data -> 'groups', '[]')) r
  on conflict (id) do nothing;

  insert into public.group_members (id, group_id, user_id, display_name, is_virtual, created_at)
  select r.id, r.group_id,
         case when r.user_id = v_uid then v_uid end,
         r.display_name,
         r.user_id is distinct from v_uid,
         coalesce(r.created_at, now())
  from jsonb_populate_recordset(null::public.group_members, coalesce(p_data -> 'members', '[]')) r
  where r.group_id = any (v_group_ids)
  on conflict (id) do nothing;

  insert into public.expenses
    (id, group_id, paid_by_member_id, total_amount, title, source, created_at, created_by, updated_at)
  select r.id, r.group_id, r.paid_by_member_id, r.total_amount, r.title, r.source,
         coalesce(r.created_at, now()), v_uid, now()
  from jsonb_populate_recordset(null::public.expenses, coalesce(p_data -> 'expenses', '[]')) r
  where r.group_id = any (v_group_ids)
  on conflict (id) do nothing;

  select coalesce(array_agg(e.id), '{}') into v_expense_ids
  from public.expenses e where e.group_id = any (v_group_ids);

  insert into public.expense_items
    (id, expense_id, name, quantity, line_total, discount, everyone, rest_to_everyone, pieces)
  select r.id, r.expense_id, r.name, coalesce(r.quantity, 1), r.line_total,
         coalesce(r.discount, 0), coalesce(r.everyone, false),
         coalesce(r.rest_to_everyone, false), coalesce(r.pieces, '{}')
  from jsonb_populate_recordset(null::public.expense_items, coalesce(p_data -> 'expense_items', '[]')) r
  where r.expense_id = any (v_expense_ids)
  on conflict (id) do nothing;

  insert into public.expense_splits (id, expense_id, member_id, amount_owed)
  select r.id, r.expense_id, r.member_id, r.amount_owed
  from jsonb_populate_recordset(null::public.expense_splits, coalesce(p_data -> 'expense_splits', '[]')) r
  where r.expense_id = any (v_expense_ids)
  on conflict (id) do nothing;

  insert into public.settlements
    (id, group_id, from_member_id, to_member_id, amount, created_at, created_by)
  select r.id, r.group_id, r.from_member_id, r.to_member_id, r.amount,
         coalesce(r.created_at, now()), v_uid
  from jsonb_populate_recordset(null::public.settlements, coalesce(p_data -> 'settlements', '[]')) r
  where r.group_id = any (v_group_ids)
  on conflict (id) do nothing;
end;
$$;

-- Only signed-in users (including anonymous ones) may call these. -----------

revoke execute on function
  public.rename_me(text),
  public.create_group(jsonb, jsonb),
  public.rename_group(uuid, text),
  public.delete_group(uuid),
  public.add_virtual_member(jsonb),
  public.save_expense(jsonb, jsonb, jsonb, timestamptz),
  public.delete_expense(uuid, timestamptz),
  public.expense_revision_count(uuid),
  public.add_settlement(jsonb),
  public.delete_settlement(uuid),
  public.get_my_data(),
  public.preview_invite(text),
  public.join_group(text, uuid),
  public.unlink_member(uuid),
  public.import_local_data(jsonb)
from public, anon;

grant execute on function
  public.rename_me(text),
  public.create_group(jsonb, jsonb),
  public.rename_group(uuid, text),
  public.delete_group(uuid),
  public.add_virtual_member(jsonb),
  public.save_expense(jsonb, jsonb, jsonb, timestamptz),
  public.delete_expense(uuid, timestamptz),
  public.expense_revision_count(uuid),
  public.add_settlement(jsonb),
  public.delete_settlement(uuid),
  public.get_my_data(),
  public.preview_invite(text),
  public.join_group(text, uuid),
  public.unlink_member(uuid),
  public.import_local_data(jsonb)
to authenticated;

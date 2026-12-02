-- import_local_data only ever creates groups that don't exist yet.
--
-- Before, a member of a shared group could name that group in the payload
-- and add splits or items to friends' expenses there, without a revision,
-- updated_by or the version check that save_expense enforces. Now groups
-- that already exist are skipped with everything under them (an upload
-- runs in one transaction, so a group that exists was uploaded in full
-- before and re-running is still safe). Inside the new groups, payers,
-- split members and settlement members must belong to the same group.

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
  select coalesce(array_agg(r.id), '{}') into v_group_ids
  from jsonb_populate_recordset(null::public.groups, coalesce(p_data -> 'groups', '[]')) r
  where not exists (select 1 from public.groups g where g.id = r.id);

  if cardinality(v_group_ids) = 0 then
    return;
  end if;

  insert into public.groups (id, name, type, invite_code, created_by, created_by_member_id, created_at)
  select r.id, r.name, coalesce(r.type, 'other'), private.normalize_invite_code(r.invite_code),
         v_uid, r.created_by_member_id, coalesce(r.created_at, now())
  from jsonb_populate_recordset(null::public.groups, coalesce(p_data -> 'groups', '[]')) r
  where r.id = any (v_group_ids);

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
    and exists (
      select 1 from public.group_members m
      where m.id = r.paid_by_member_id and m.group_id = r.group_id
    )
  on conflict (id) do nothing;

  -- Only expenses of the groups created in this call.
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
  join public.expenses e on e.id = r.expense_id
  where r.expense_id = any (v_expense_ids)
    and exists (
      select 1 from public.group_members m
      where m.id = r.member_id and m.group_id = e.group_id
    )
  on conflict (id) do nothing;

  insert into public.settlements
    (id, group_id, from_member_id, to_member_id, amount, created_at, created_by)
  select r.id, r.group_id, r.from_member_id, r.to_member_id, r.amount,
         coalesce(r.created_at, now()), v_uid
  from jsonb_populate_recordset(null::public.settlements, coalesce(p_data -> 'settlements', '[]')) r
  where r.group_id = any (v_group_ids)
    and exists (
      select 1 from public.group_members m
      where m.id = r.from_member_id and m.group_id = r.group_id
    )
    and exists (
      select 1 from public.group_members m
      where m.id = r.to_member_id and m.group_id = r.group_id
    )
  on conflict (id) do nothing;
end;
$$;

-- create or replace keeps the grants; restated so this file stands alone.
revoke execute on function public.import_local_data(jsonb) from public, anon;
grant execute on function public.import_local_data(jsonb) to authenticated;

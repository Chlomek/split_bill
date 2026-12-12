-- Review fixes:
--  1. save_expense: a retried create now applies later edits (a create whose
--     answer was lost, then edited on the phone, used to drop the edit), and
--     checks the money adds up.
--  2. The server enforces the money rules itself instead of trusting the app.
--  3. A daily receipt-scan quota per user (the Gemini key is shared).

-- Money and text limits. NOT VALID: only new and changed rows are checked, so
-- data that is already stored can never block this migration.
alter table public.expenses
  add constraint expenses_total_amount_positive check (total_amount > 0) not valid,
  add constraint expenses_title_length check (char_length(title) <= 200) not valid;
alter table public.expense_splits
  add constraint expense_splits_amount_owed_nonneg check (amount_owed >= 0) not valid;
alter table public.groups
  add constraint groups_name_length check (char_length(name) <= 100) not valid;
alter table public.group_members
  add constraint group_members_name_length check (char_length(display_name) <= 100) not valid;

-- Expenses -----------------------------------------------------------------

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
  v_total numeric := (p_expense ->> 'total_amount')::numeric;
  v_split_sum numeric;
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

  -- The money has to add up: everything is computed from the splits and the
  -- total separately, so a mismatch would unbalance the whole group.
  select coalesce(sum(r.amount_owed), 0) into v_split_sum
  from jsonb_populate_recordset(null::public.expense_splits, coalesce(p_splits, '[]')) r;
  if v_total is null or v_total <= 0 then
    raise exception using errcode = 'SB422', message = 'the amount must be positive';
  end if;
  if exists (
    select 1
    from jsonb_populate_recordset(null::public.expense_splits, coalesce(p_splits, '[]')) r
    where r.amount_owed is null or r.amount_owed < 0
  ) then
    raise exception using errcode = 'SB422', message = 'a share cannot be negative';
  end if;
  if abs(v_split_sum - v_total) > 0.01 then
    raise exception using errcode = 'SB422', message = 'the shares do not add up to the total';
  end if;
  if char_length(coalesce(p_expense ->> 'title', '')) > 200 then
    raise exception using errcode = 'SB422', message = 'the title is too long';
  end if;

  select * into v_existing from public.expenses where id = v_id for update;

  if p_expected_updated_at is null then
    if found then
      if v_existing.group_id <> v_group_id then
        raise exception using errcode = 'SB403', message = 'expense belongs to another group';
      end if;
      -- Someone else's, deleted, or edited since it was created: a retry
      -- changes nothing, so nothing is duplicated, brought back or undone.
      if v_existing.deleted_at is not null
         or v_existing.created_by is distinct from v_uid
         or v_existing.updated_by is not null then
        return v_existing.updated_at;
      end if;
      -- Our own create, untouched since: this retry may carry edits made
      -- while the first answer was lost, so it replaces the content (the
      -- same content again changes nothing). updated_by stays empty, so a
      -- later retry still counts as unedited.
      update public.expenses set
        paid_by_member_id = v_payer,
        total_amount = v_total,
        title = p_expense ->> 'title',
        source = p_expense ->> 'source',
        updated_at = clock_timestamp()
      where id = v_id
      returning updated_at into v_updated_at;

      delete from public.expense_items where expense_id = v_id;
      delete from public.expense_splits where expense_id = v_id;
    else
      insert into public.expenses
        (id, group_id, paid_by_member_id, total_amount, title, source,
         created_at, created_by, updated_at)
      values (
        v_id, v_group_id, v_payer, v_total,
        p_expense ->> 'title',
        p_expense ->> 'source',
        coalesce((p_expense ->> 'created_at')::timestamptz, now()),
        v_uid,
        now()
      )
      returning updated_at into v_updated_at;
    end if;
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
      total_amount = v_total,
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

-- Receipt-scan quota -------------------------------------------------------

create table public.scan_usage (
  user_id uuid not null references auth.users (id) on delete cascade,
  day date not null,
  count integer not null default 0,
  primary key (user_id, day)
);
alter table public.scan_usage enable row level security;
revoke all on public.scan_usage from anon, authenticated;

-- Counts one scan for the caller today. False when the daily limit is used
-- up (nothing is counted then). The scan-receipt Edge Function calls this
-- with the user's own token before it spends any Gemini quota.
create or replace function public.take_scan_quota(p_daily_limit integer)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  v_count integer;
begin
  insert into public.scan_usage (user_id, day, count)
  values (v_uid, (now() at time zone 'utc')::date, 1)
  on conflict (user_id, day) do update set count = public.scan_usage.count + 1
    where public.scan_usage.count < p_daily_limit
  returning count into v_count;
  return v_count is not null;
end;
$$;

revoke execute on function public.take_scan_quota(integer) from public, anon;
grant execute on function public.take_scan_quota(integer) to authenticated;

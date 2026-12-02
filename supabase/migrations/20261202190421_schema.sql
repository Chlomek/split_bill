-- Shared groups: tables.
-- All ids are generated on the phone (uuid), so every write can be retried
-- safely. Money is numeric(12,2). Expenses and settlements are soft-deleted.

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default '',
  created_at timestamptz not null default now()
);

create table public.groups (
  id uuid primary key,
  name text not null,
  type text not null default 'other'
    check (type in ('trip', 'home', 'night', 'other')),
  invite_code text not null unique,
  created_by uuid references auth.users (id) on delete set null,
  -- The creator's membership; deleting the group is tied to it, not to a
  -- user id, so a creator who recovers on a new phone keeps the right.
  created_by_member_id uuid,
  created_at timestamptz not null default now()
);

create table public.group_members (
  id uuid primary key,
  group_id uuid not null references public.groups (id) on delete cascade,
  user_id uuid references auth.users (id) on delete set null,
  display_name text not null,
  is_virtual boolean not null default false,
  created_at timestamptz not null default now(),
  -- One membership per person per group (placeholders have no user).
  unique (group_id, user_id)
);
create index group_members_user_id_idx on public.group_members (user_id);

create table public.expenses (
  id uuid primary key,
  group_id uuid not null references public.groups (id) on delete cascade,
  paid_by_member_id uuid not null
    references public.group_members (id) on delete cascade,
  total_amount numeric(12, 2) not null,
  title text not null,
  source text,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users (id) on delete set null,
  deleted_at timestamptz,
  deleted_by uuid references auth.users (id) on delete set null
);
create index expenses_group_id_idx on public.expenses (group_id);
create index expenses_paid_by_member_id_idx on public.expenses (paid_by_member_id);

create table public.expense_items (
  id uuid primary key,
  expense_id uuid not null references public.expenses (id) on delete cascade,
  name text not null,
  quantity integer not null default 1 check (quantity >= 1),
  line_total numeric(12, 2) not null,
  discount numeric(12, 2) not null default 0,
  everyone boolean not null default false,
  rest_to_everyone boolean not null default false,
  -- member id -> number of pieces
  pieces jsonb not null default '{}'::jsonb
);
create index expense_items_expense_id_idx on public.expense_items (expense_id);

create table public.expense_splits (
  id uuid primary key,
  expense_id uuid not null references public.expenses (id) on delete cascade,
  member_id uuid not null references public.group_members (id) on delete cascade,
  amount_owed numeric(12, 2) not null
);
create index expense_splits_expense_id_idx on public.expense_splits (expense_id);
create index expense_splits_member_id_idx on public.expense_splits (member_id);

-- Previous versions of edited expenses, so a changed amount can be traced
-- and restored.
create table public.expense_revisions (
  id uuid primary key default gen_random_uuid(),
  expense_id uuid not null references public.expenses (id) on delete cascade,
  snapshot jsonb not null,
  changed_by uuid references auth.users (id) on delete set null,
  changed_at timestamptz not null default now()
);
create index expense_revisions_expense_id_idx on public.expense_revisions (expense_id);

create table public.settlements (
  id uuid primary key,
  group_id uuid not null references public.groups (id) on delete cascade,
  from_member_id uuid not null references public.group_members (id) on delete cascade,
  to_member_id uuid not null references public.group_members (id) on delete cascade,
  amount numeric(12, 2) not null check (amount > 0),
  created_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  deleted_at timestamptz,
  deleted_by uuid references auth.users (id) on delete set null
);
create index settlements_group_id_idx on public.settlements (group_id);
create index settlements_from_member_id_idx on public.settlements (from_member_id);
create index settlements_to_member_id_idx on public.settlements (to_member_id);

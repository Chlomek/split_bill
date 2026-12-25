-- The newest published app version, so the app can tell people to update.
-- One row. To publish a release, update it (SQL editor or `supabase db`):
--   update public.app_release set version = '0.1.4',
--     url = 'https://...apk', notes = 'Co je nového', updated_at = now()
--   where id = 1;

create table public.app_release (
  id         int primary key check (id = 1),
  version    text not null,
  url        text not null,
  notes      text not null default '',
  updated_at timestamptz not null default now()
);

alter table public.app_release enable row level security;
-- No policies: the table is only read through the function below.

insert into public.app_release (id, version, url, notes)
values (1, '0.1.3', 'https://example.com', '');

create or replace function public.latest_app_release()
returns jsonb
language sql
security definer
set search_path = public
stable
as $$
  select to_jsonb(r) - 'id' - 'updated_at' from public.app_release r where r.id = 1;
$$;

revoke execute on function public.latest_app_release() from public, anon;
grant execute on function public.latest_app_release() to authenticated;

-- Admin-dashboard, stap 1: alleen toevoegingen, het huidige dashboard blijft gewoon werken.

-- Wie mag marges en verkoop zien? Los van de rol beheerder (die gaat over planning en facturen).
alter table public.medewerkers add column if not exists admin boolean not null default false;
comment on column public.medewerkers.admin is 'Ziet het admin-dashboard: marges, verkoop en projecten';
update public.medewerkers set admin = true
where user_id = (select id from auth.users where email = 'gertjan@graanenzo.nl');

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.medewerkers m where m.user_id = auth.uid() and m.actief and m.admin);
$$;
revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;

-- Voor de afscherming: admin-account, edge functions (service_role) of rechtstreeks in de database.
create or replace function private.mag_marges() returns boolean
language sql stable security definer set search_path to '' as $$
  select session_user <> 'authenticator' or coalesce(auth.role(), '') = 'service_role' or public.is_admin();
$$;
revoke all on function private.mag_marges() from public, anon;
grant execute on function private.mag_marges() to authenticated, service_role;

-- Inkoopprijzen lopen voortaan via deze functie in plaats van rechtstreeks uit artikelen.
create or replace function public.inkoopprijzen() returns table (artikel_id uuid, inkoopprijs numeric)
language sql stable security definer set search_path to '' as $$
  select a.id, a.inkoopprijs from public.artikelen a
  where a.inkoopprijs is not null and (select private.mag_marges());
$$;
revoke all on function public.inkoopprijzen() from public, anon;
grant execute on function public.inkoopprijzen() to authenticated, service_role;

-- To-dolijst met openstaande projecten.
create table if not exists public.projecten (
  id uuid primary key default gen_random_uuid(),
  project text not null default 'Overig',
  titel text not null check (btrim(titel) <> ''),
  notitie text,
  wacht_op text,
  datum date,
  volgorde integer not null default 1000,
  klaar_op timestamptz,
  aangemaakt_op timestamptz not null default now()
);
comment on table public.projecten is 'To-dolijst op het admin-dashboard';
alter table public.projecten enable row level security;
revoke all on public.projecten from anon;
grant select, insert, update, delete on public.projecten to authenticated, service_role;
drop policy if exists admin on public.projecten;
create policy admin on public.projecten for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

-- De punten zelf staan alleen in de database, niet in deze openbare repository.

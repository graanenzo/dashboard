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

-- Beginlijst (23-12-2026), alleen als de lijst nog leeg is.
insert into public.projecten (project, titel, notitie, wacht_op, datum, volgorde)
select * from (values
  ('Winkel', 'Pinapparaat', null, null, null::date, 10),
  ('Webshop', 'Opvulspul voor de pakketten', null, null, null, 20),
  ('Webshop', 'Verpakkingen voor de webshop', null, null, null, 30),
  ('Marges en leveranciers', 'King Nuts & Raaphorst koppelen: artikelnummer en inkoopprijs', null, null, null, 40),
  ('Marges en leveranciers', 'Overige leveranciers koppelen', null, null, null, 50),
  ('Marges en leveranciers', 'Producten die niet meer in de winkel liggen uitzetten', 'Kan bij Winkel → Artikelen', null, null, 60),
  ('Marges en leveranciers', 'Verpakking en tijd meerekenen in de marge', 'Als alle producten gekoppeld zijn', null, null, 70),
  ('Dashboard', 'Reservekopieën in GitHub', null, null, null, 80),
  ('Mailchimp', 'Honingmail: testmail naar jezelf sturen', 'Concept staat klaar in Mailchimp', null, null, 90),
  ('Mailchimp', 'Honingmail inplannen', 'Zaterdag 2 januari 8:30 is ingevuld, nog niet ingepland. Code HONING15 loopt t/m 12 januari.', null, '2027-01-02', 100),
  ('Mailchimp', 'Workshopmail: videolink aanleveren of videoblok weglaten', null, 'Thirza', null, 110),
  ('Mailchimp', 'Workshopmail: verzenddatum kiezen', 'Voorstel dinsdag 5 januari; eerste workshop is 12 januari', 'Thirza', '2027-01-05', 120),
  ('Mailchimp', 'Workshopmail als concept in Mailchimp zetten', 'Na de videolink en de verzenddatum', null, null, 130),
  ('Mailchimp', 'Workshopmail: vrije plekken vergelijken met de site', 'Vlak voor verzending', null, null, 140),
  ('Mailchimp', 'Twee ongebruikte foto''s verwijderen uit Content Studio', 'Hoeft niet', null, null, 150),
  ('Website', 'Ontbijtkoekmix: interne notitie weghalen die klanten kunnen lezen', 'Gemeld 22 december; controleer of dit al gedaan is', null, null, 160),
  ('Website', 'Ontbijtkoekmix: hoeveelheden gelijk maken aan de verpakking', 'Verpakking: 2 eieren en 30-75 g honing. Site: 1 ei en 56-196 g honing. Controleer of dit al gedaan is.', null, null, 170),
  ('Website', 'Oliebollenrecept: klopt "niet lager dan 170 graden" bij tip 2?', null, 'Thirza', null, 180),
  ('Website', 'Oliebollenrecept: foto''s aanleveren', null, 'Thirza', null, 190),
  ('Website', 'Oliebollenrecept in WordPress zetten en publiceren', 'Tekst is klaar; plan was live vóór 23 december', null, null, 200),
  ('Prijsagent', 'Ontwerp en tien testproducten goedkeuren', 'Noten en zaden tegen De Notenshop', 'Thirza', null, 210),
  ('Prijsagent', 'Akkoord op privé GitHub-repository graanenzo-prijsagent', null, 'Thirza', null, 220),
  ('Prijsagent', 'Excel met inkoopprijzen en minimale brutomarge aanleveren', null, 'Thirza', null, 230),
  ('Prijsagent', 'WooCommerce-sleutels (alleen lezen) instellen', null, null, null, 240),
  ('Prijsagent', 'Hosting kiezen en partneraccounts bol.com en De Online Drogist regelen', null, 'Thirza', null, 250),
  ('Prijsagent', 'Prototype bouwen', 'Na goedkeuring van het ontwerp en de repository', null, null, 260)
) v(project, titel, notitie, wacht_op, datum, volgorde)
where not exists (select 1 from public.projecten);

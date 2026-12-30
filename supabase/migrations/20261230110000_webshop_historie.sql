-- Oude webshopbestellingen, alleen voor de cijfers. Staat los van `bestellingen`, dus niets hiervan
-- verschijnt bij verpakken. Geen namen, adressen of e-mailadressen. Alleen de service_role kan erbij.
create table public.webshop_historie (
  woo_id bigint primary key,
  ordernummer text not null,
  besteld_om timestamptz not null,
  status text not null,
  betaald_op timestamptz,
  subtotaal numeric not null default 0,
  verzendkosten numeric not null default 0,
  totaal numeric not null default 0,
  regels jsonb not null default '[]',
  opgehaald_op timestamptz not null default now()
);
create index webshop_historie_besteld on public.webshop_historie (besteld_om);
alter table public.webshop_historie enable row level security;
revoke all on public.webshop_historie from anon, authenticated;

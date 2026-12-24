-- Productgroep per artikel, voor het filter en het tabblad "Per productgroep" bij Admin → Verkoop.
-- Leeg = het dashboard bepaalt de groep uit de naam (productgroep() in verpakken.html);
-- alleen een met de hand gekozen groep staat hier.
alter table public.artikelen add column if not exists productgroep text;
comment on column public.artikelen.productgroep is 'Met de hand gekozen productgroep; leeg = automatisch uit de naam (zie PRODUCTGROEPEN in verpakken.html)';
grant select (productgroep) on public.artikelen to authenticated;

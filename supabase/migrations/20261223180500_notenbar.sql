-- Welke kassa-artikelen los verkocht worden in de notenbar, met de tekst voor het schaplabel.
-- Een rij in deze tabel = los in de notenbar. De prijs staat hier niet: die komt altijd uit artikelen.
-- Bij mixen blijft labelnaam leeg; naam, ingrediënten en recept staan in mengsels.

create table public.notenbar (
  artikel_id uuid primary key references public.artikelen(id) on delete cascade,
  labelnaam text check (length(btrim(labelnaam)) > 0),
  toelichting text,
  label_gram integer not null default 250 check (label_gram > 0),
  volgorde integer not null default 0,
  aangemaakt_op timestamptz not null default now()
);
comment on table public.notenbar is 'Kassa-artikelen die los in de notenbar verkocht worden (een rij = los in de notenbar).';

alter table public.notenbar enable row level security;
revoke all on public.notenbar from anon;
grant select, insert, update, delete on public.notenbar to authenticated;
create policy lezen on public.notenbar for select to authenticated using ((select public.is_actieve_medewerker()));
create policy toevoegen on public.notenbar for insert to authenticated with check ((select public.is_beheerder()));
create policy wijzigen on public.notenbar for update to authenticated
  using ((select public.is_beheerder())) with check ((select public.is_beheerder()));
create policy verwijderen on public.notenbar for delete to authenticated using ((select public.is_beheerder()));

insert into public.notenbar (artikel_id, labelnaam, toelichting, volgorde)
select a.id, v.labelnaam, v.toelichting, v.volgorde
from (values
  (1, 42, 'Walnoten', null), (2, 24, 'Paranoten', null), (3, 6, 'Amandelen wit', 'drooggeroosterd'),
  (4, 17, 'Hazelnoten wit', 'drooggeroosterd'), (5, 10, 'Cashewnoten', 'drooggeroosterd'),
  (6, 20, 'Macadamia''s', null), (7, 26, 'Pecan noten', 'drooggeroosterd'),
  (8, 30, 'Pistachio', 'gepeld, geroosterd'), (9, 27, 'Amerikaanse pinda''s', null), (10, 28, 'Pinda''s vlies', null),
  (11, 23, null, null), (12, 60, null, null), (13, 53, null, null), (14, 51, null, null), (15, 8, null, null),
  (16, 48, null, null), (17, 22, null, null), (18, 55, null, null), (19, 57, null, null), (20, 38, null, null),
  (21, 54, null, null), (22, 37, null, null), (23, 14, null, null),
  (24, 49, 'Granola', null), (25, 33, 'Sultana''s', null), (26, 34, 'Rozijnen blauw', 'uit Chili, ongezwaveld'),
  (27, 32, 'Rozijnen geel', null), (28, 2, 'Abrikozen geel', null), (29, 3, 'Abrikozen ongezwaveld', null),
  (30, 11, 'Zure abrikozen', 'uit Zuid-Afrika'), (31, 43, 'Tutti Frutti', null), (32, 9, 'Dadelstukjes', null),
  (33, 13, 'Medjoul dadels', null), (34, 12, 'Cranberry', 'met appel gezoet'), (35, 40, 'Vijgen', null),
  (36, 31, 'Pruimen', null)
) v(volgorde, plu, labelnaam, toelichting)
join public.artikelen a on a.plu = v.plu and a.actief and a.eenheid = 'kg'
on conflict (artikel_id) do nothing;

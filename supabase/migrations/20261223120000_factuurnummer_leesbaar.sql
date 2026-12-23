-- Winkel → Artikelen toont het artikelnummer van de factuur (staat in inkoop_bron; geen prijzen).
grant select (inkoop_bron) on public.artikelen to authenticated;

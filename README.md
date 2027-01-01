# Graan & Zo dashboard

Interne browser-app voor Graan & Zo (magazijn, winkel, restaurant), gekoppeld aan Supabase (project *graanenzo-app*), WooCommerce en MyParcel.

- `verpakken.html` – de hele app in één bestand.
- `planning.html` – personeelsplanning: rooster, beschikbaarheid, in- en uitklokken en urenoverzicht. Accountbeheer loopt via Edge Function `medewerker-beheer`.
- `supabase/functions/woocommerce-sync` – haalt elke 5 minuten betaalde webbestellingen op.
- `supabase/functions/myparcel-status` – neemt elke 15 minuten de status van zendingen over uit MyParcel.
- `supabase/functions/myparcel-label` – maakt het verzendlabel en koppelt de zending aan de order in MyParcel.
- `supabase/functions/afleverbon-lezen` – leest een foto van een Odin-afleverbon (Claude, geheim `ANTHROPIC_API_KEY`). PDF's worden in de browser gelezen.

Winkel → **Inkoop & voorraad**: Odin-levering inlezen en controleren (scannen), voorraad tellen, Odin-artikelen bijhouden. Boeken gaat via de databasefuncties `inkoop_ontvangst_boeken` en `voorraad_telling_boeken`.

Winkel → **Voorraad tellen**: jaartelling met de scanner, los van de huidige voorraad (tabellen `tellingen` en `telregels`). Elke keer tellen is een eigen regel, het totaal is de som. Typen gaat met knoppen in beeld, omdat het toetsenbord van de iPad niet opengaat als de scanner verbonden is.

## Admin

Accounts met `medewerkers.admin = true` (nu alleen Gertjan) krijgen het tabblad **Admin**: kerncijfers, marges per product, verkoop, webshop en de to-dolijst (tabel `projecten`). Andere accounts zien dit niet, en de database geeft hun ook geen verkoop, marges of inkoopprijzen (`private.mag_marges()`).

- Een account admin maken: `update medewerkers set admin = true where naam = '...'`.
- De inkoopprijs is niet rechtstreeks leesbaar uit `artikelen`; gebruik de databasefunctie `inkoopprijzen()`.
- Nieuwe kolom in `artikelen`? Maak die leesbaar met `grant select (kolom) on public.artikelen to authenticated`.
- Volgorde bij live zetten: migratie `admin_basis`, dan het dashboard, dan migratie `marges_afschermen`.

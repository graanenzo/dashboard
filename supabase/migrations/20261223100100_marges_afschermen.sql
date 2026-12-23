-- Admin-dashboard, stap 2: marges, inkoopprijzen en verkoop alleen voor het admin-account.
-- Pas draaien als het nieuwe dashboard online staat: een oude versie leest de inkoopprijs nog uit artikelen.

-- 1. Tabellen met verkoop- of inkoopcijfers. De kassa en het boeken van leveringen lopen via
--    eigen databasefuncties en merken hier niets van.
do $$
declare t text;
begin
  foreach t in array array['verkopen', 'verkoopregels', 'inkoopregels', 'inkoopproducten', 'prijsregels', 'prijsregels_maat',
    'import_artikelen_nieuw', 'import_artikelen_update', 'import_handelsartikel_inkoop', 'import_inkoopproducten'] loop
    execute format('alter policy lezen on public.%I using ((select private.mag_marges()))', t);
  end loop;
end $$;

-- 2. Overzichten met inkoopprijs of webshopomzet: zelfde inhoud, maar leeg voor wie geen admin is.
do $$
declare v text;
begin
  foreach v in array array['v_import_grondstoffen', 'v_import_koppelingen', 'v_import_label_producten',
    'v_prijslijst', 'v_webshop_prijzen', 'v_webshop_catalogus', 'v_webshop_ongekoppeld'] loop
    if pg_get_viewdef(format('public.%I', v)::regclass) not like '%mag_marges%' then
      execute format('create or replace view public.%I with (security_invoker = false) as select q.* from (%s) q where (select private.mag_marges())',
        v, rtrim(pg_get_viewdef(format('public.%I', v)::regclass), '; '));
    end if;
    execute format('revoke all on public.%I from anon', v);
    execute format('revoke insert, update, delete, truncate on public.%I from authenticated', v);
  end loop;
end $$;

-- 3. Artikelen blijft voor iedereen werken: wanneer en hoe vaak verkocht wel, omzet niet.
create or replace view public.v_artikel_verkoop with (security_invoker = false) as
 select r.artikel_id,
    max(v.tijd) as laatst_verkocht,
    sum(r.aantal) filter (where v.tijd > now() - interval '90 days') as aantal_90d,
    case when (select private.mag_marges()) then sum(r.bedrag) filter (where v.tijd > now() - interval '90 days') end as omzet_90d,
    count(distinct v.id) as bonnen
   from public.verkoopregels r
   join public.verkopen v on v.id = r.verkoop_id
  where v.geannuleerd_op is null and r.artikel_id is not null
    and ((select private.mag_marges()) or (select public.is_actieve_medewerker()))
  group by r.artikel_id;
revoke all on public.v_artikel_verkoop from anon;
revoke insert, update, delete, truncate on public.v_artikel_verkoop from authenticated;

do $$
begin
  if pg_get_viewdef('public.v_onbekende_stickers'::regclass) not like '%mag_marges%' then
    execute format('create or replace view public.v_onbekende_stickers with (security_invoker = false) as select q.* from (%s) q where (select private.mag_marges()) or (select public.is_actieve_medewerker())',
      rtrim(pg_get_viewdef('public.v_onbekende_stickers'::regclass), '; '));
  end if;
end $$;
revoke all on public.v_onbekende_stickers from anon;
revoke insert, update, delete, truncate on public.v_onbekende_stickers from authenticated;

-- 4. Verkoopoverzicht leest de inkoopprijs, dus met eigen rechten en een controle erop.
do $$
declare d text := pg_get_functiondef('public.verkoop_overzicht(timestamptz, timestamptz, text)'::regprocedure);
begin
  if d not like '%mag_marges%' then
    if d !~ 'i on true\s+\$function\$' or d !~ '\n STABLE\n' then
      raise exception 'verkoop_overzicht is gewijzigd; controleer stap 4 met de hand';
    end if;
    d := regexp_replace(d, 'i on true\s+\$function\$', E'i on true\n  where (select private.mag_marges())\n$function$');
    d := replace(d, E'\n STABLE\n', E'\n STABLE SECURITY DEFINER\n');
    execute d;
  end if;
end $$;
revoke all on function public.verkoop_overzicht(timestamptz, timestamptz, text) from public, anon;
grant execute on function public.verkoop_overzicht(timestamptz, timestamptz, text) to authenticated, service_role;

-- 5. De inkoopprijs zelf. Let op: wie later een kolom aan artikelen toevoegt, moet die ook
--    leesbaar maken: grant select (kolom) on public.artikelen to authenticated;
do $$
declare k text;
begin
  select string_agg(quote_ident(attname), ', ' order by attnum) into k from pg_attribute
  where attrelid = 'public.artikelen'::regclass and attnum > 0 and not attisdropped
    and attname not in ('inkoopprijs', 'opslag', 'inkoop_bron', 'inkoop_datum');
  revoke select on public.artikelen from anon, authenticated;
  execute format('grant select (%s) on public.artikelen to authenticated', k);
end $$;

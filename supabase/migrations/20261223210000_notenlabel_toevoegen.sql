-- Nieuwe notenlabels maken vanuit de labelapp, en labels van losse producten bewerken. Alleen voor beheerders.
-- Prijs en PLU blijven bij het kassa-artikel.

alter table public.notenbar add column bijgewerkt_op timestamptz;
comment on column public.notenbar.bijgewerkt_op is
  'Laatste wijziging via de labelapp; leeg = nog nooit gewijzigd. Later dan de laatste print = label verouderd.';

-- p_regels leeg (null) = los product, anders een mix met recept (zelfde vorm als bij schaplabel_bewaren).
create function public.notenlabel_toevoegen(
  p_artikel uuid, p_naam text, p_raw boolean, p_gram integer, p_tekst text, p_allergenen text, p_regels jsonb
) returns void language plpgsql security definer set search_path to '' as $$
declare
  v_mix uuid;
  v_volgorde integer;
begin
  if not (public.is_beheerder() or public.is_admin()) then
    raise exception 'Alleen een beheerder kan labels toevoegen.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.artikelen where id = p_artikel and actief and eenheid = 'kg' and plu is not null) then
    raise exception 'Kies een product dat in de kassa per kilo wordt verkocht.';
  end if;
  if exists (select 1 from public.notenbar where artikel_id = p_artikel) then
    raise exception 'Dit product heeft al een notenlabel.';
  end if;
  if coalesce(btrim(p_naam), '') = '' or p_gram is null or p_gram <= 0 then
    raise exception 'Vul de naam en het gewicht in.';
  end if;
  select coalesce(max(volgorde), 0) + 1 into v_volgorde from public.notenbar;

  if p_regels is null or jsonb_typeof(p_regels) = 'null' then
    insert into public.notenbar (artikel_id, labelnaam, raw, label_gram, toelichting, volgorde)
    values (p_artikel, btrim(p_naam), coalesce(p_raw, false), p_gram, nullif(btrim(p_tekst), ''), v_volgorde);
    return;
  end if;

  if exists (select 1 from public.mengsel_producten where artikel_id = p_artikel) then
    raise exception 'Dit product heeft al een recept.';
  end if;
  -- Tijdelijke naam: schaplabel_bewaren controleert alles en vult de rest in.
  insert into public.mengsels (naam, schaplabel) values (gen_random_uuid()::text, true) returning id into v_mix;
  perform public.schaplabel_bewaren(v_mix, null, p_naam, p_raw, p_gram, p_tekst, p_allergenen, p_regels);
  insert into public.mengsel_producten (artikel_id, mengsel_id) values (p_artikel, v_mix);
  insert into public.notenbar (artikel_id, label_gram, volgorde) values (p_artikel, p_gram, v_volgorde);
end $$;

-- p_gezien: bijgewerkt_op zoals de app die ophaalde, tegen het overschrijven van andermans wijziging.
create function public.notenlabel_los_bewaren(
  p_artikel uuid, p_gezien timestamptz, p_naam text, p_raw boolean, p_gram integer, p_tekst text
) returns void language plpgsql security definer set search_path to '' as $$
declare
  v_nu timestamptz;
begin
  if not (public.is_beheerder() or public.is_admin()) then
    raise exception 'Alleen een beheerder kan labels wijzigen.' using errcode = '42501';
  end if;
  select bijgewerkt_op into v_nu from public.notenbar where artikel_id = p_artikel and labelnaam is not null for update;
  if not found then
    raise exception 'Dit label bestaat niet meer.';
  end if;
  if v_nu is distinct from p_gezien then
    raise exception 'Iemand anders heeft dit label intussen gewijzigd. Sluit dit venster en open het opnieuw.';
  end if;
  if coalesce(btrim(p_naam), '') = '' or p_gram is null or p_gram <= 0 then
    raise exception 'Vul de naam en het gewicht in.';
  end if;
  update public.notenbar
     set labelnaam = btrim(p_naam), raw = coalesce(p_raw, false), label_gram = p_gram,
         toelichting = nullif(btrim(p_tekst), ''), bijgewerkt_op = clock_timestamp()
   where artikel_id = p_artikel;
end $$;

revoke all on function public.notenlabel_toevoegen(uuid, text, boolean, integer, text, text, jsonb) from public, anon;
grant execute on function public.notenlabel_toevoegen(uuid, text, boolean, integer, text, text, jsonb) to authenticated;
revoke all on function public.notenlabel_los_bewaren(uuid, timestamptz, text, boolean, integer, text) from public, anon;
grant execute on function public.notenlabel_los_bewaren(uuid, timestamptz, text, boolean, integer, text) to authenticated;

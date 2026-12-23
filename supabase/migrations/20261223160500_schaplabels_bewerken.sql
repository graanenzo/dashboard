-- Schaplabels bewerken vanuit de labelapp: teksten en recept, alleen voor beheerders.
-- Prijs, PLU en koppeling met het kassa-artikel zijn hier niet te wijzigen.

alter table public.mengsels add column bijgewerkt_op timestamptz;
comment on column public.mengsels.bijgewerkt_op is
  'Laatste wijziging via de labelapp; leeg = nog nooit gewijzigd. Later dan de laatste print = label verouderd.';

-- p_gezien: bijgewerkt_op zoals de app die ophaalde, tegen het overschrijven van andermans wijziging.
-- p_regels: [{ingredient, hoeveelheid, eenheid}] in volgorde.
create function public.schaplabel_bewaren(
  p_id uuid, p_gezien timestamptz, p_naam text, p_raw boolean, p_gram integer,
  p_voorkant text, p_allergenen text, p_regels jsonb
) returns void language plpgsql security definer set search_path to '' as $$
declare
  v_nu timestamptz;
  v_oud public.mengsel_regels[];
begin
  if not (public.is_beheerder() or public.is_admin()) then
    raise exception 'Alleen een beheerder kan labels wijzigen.' using errcode = '42501';
  end if;
  select bijgewerkt_op into v_nu from public.mengsels where id = p_id and schaplabel for update;
  if not found then
    raise exception 'Deze mix bestaat niet meer.';
  end if;
  if v_nu is distinct from p_gezien then
    raise exception 'Iemand anders heeft deze mix intussen gewijzigd. Sluit dit venster en open het opnieuw.';
  end if;
  if coalesce(btrim(p_naam), '') = '' or coalesce(btrim(p_voorkant), '') = '' or p_gram is null or p_gram <= 0 then
    raise exception 'Vul de naam, het gewicht en de ingrediënten in.';
  end if;
  if exists (select 1 from public.mengsels where id <> p_id and lower(naam) = lower(btrim(p_naam))) then
    raise exception 'Er is al een mengsel met deze naam.';
  end if;
  if jsonb_typeof(p_regels) is distinct from 'array' or jsonb_array_length(p_regels) = 0 then
    raise exception 'Het recept heeft minstens één regel nodig.';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_regels) n(ingredient text, hoeveelheid numeric, eenheid text)
             where coalesce(btrim(n.ingredient), '') = '' or n.hoeveelheid is null or n.hoeveelheid <= 0
                or n.eenheid is null or n.eenheid not in ('gram', 'schep', 'schepje')) then
    raise exception 'Vul bij elke receptregel een ingrediënt, hoeveelheid en eenheid in.';
  end if;
  if (select count(*) <> count(distinct lower(btrim(n.ingredient)))
        from jsonb_to_recordset(p_regels) n(ingredient text)) then
    raise exception 'Een ingrediënt staat dubbel in het recept.';
  end if;

  update public.mengsels
     set naam = btrim(p_naam), raw = coalesce(p_raw, false), label_gram = p_gram, voorkant = btrim(p_voorkant),
         allergenen = nullif(btrim(p_allergenen), ''), bijgewerkt_op = clock_timestamp()
   where id = p_id;

  -- Koppelingen blijven zolang het ingrediënt gelijk is. Het gewicht (kg) vervalt bij een andere hoeveelheid,
  -- want dan klopt het niet meer.
  select array_agg(r) into v_oud from public.mengsel_regels r where r.mengsel_id = p_id;
  delete from public.mengsel_regels where mengsel_id = p_id;
  insert into public.mengsel_regels
         (mengsel_id, volgorde, ingredient, hoeveelheid, eenheid, kg, artikel_id, inkoopproduct_id, deel_mengsel_id, vraag)
  select p_id, n.nr, n.ingredient, n.hoeveelheid, n.eenheid,
         case when (o.hoeveelheid, o.eenheid) is not distinct from (n.hoeveelheid, n.eenheid) then o.kg end,
         o.artikel_id, o.inkoopproduct_id, o.deel_mengsel_id, o.vraag
    from (select btrim(e.w ->> 'ingredient') as ingredient, (e.w ->> 'hoeveelheid')::numeric as hoeveelheid,
                 e.w ->> 'eenheid' as eenheid, e.nr
            from jsonb_array_elements(p_regels) with ordinality e(w, nr)) n
    left join unnest(v_oud) o on lower(o.ingredient) = lower(n.ingredient);
end $$;

revoke all on function public.schaplabel_bewaren(uuid, timestamptz, text, boolean, integer, text, text, jsonb) from public, anon;
grant execute on function public.schaplabel_bewaren(uuid, timestamptz, text, boolean, integer, text, text, jsonb) to authenticated;

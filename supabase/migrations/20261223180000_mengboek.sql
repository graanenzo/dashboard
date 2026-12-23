-- Mengboek bij Mengen: alle ingelogde medewerkers lezen de recepten, alleen de admin past ze aan.
-- Prijzen, leveranciersvragen en marges zitten hier bewust niet in. De recepten staan alleen in de database.

alter table public.mengsels
  add column if not exists groep text,
  add column if not exists notitie text;
alter table public.mengsel_regels add column if not exists apart boolean not null default false;
comment on column public.mengsel_regels.apart is
  'Gaat als los zakje mee en niet door het mengsel; telt wel mee in de kostprijs. Uitleg staat in mengsels.notitie.';

create or replace function public.mengboek()
returns table (id uuid, naam text, groep text, notitie text, bijgewerkt_op timestamptz, regels jsonb)
language sql stable security definer set search_path to '' as $$
  select m.id, m.naam, coalesce(m.groep, case when m.schaplabel then 'Losse noten- en fruitmixen' else 'Overig' end),
         m.notitie, m.bijgewerkt_op,
         (select jsonb_agg(jsonb_build_object('ingredient', r.ingredient, 'kg', r.kg,
                   'hoeveelheid', r.hoeveelheid, 'eenheid', r.eenheid) order by r.volgorde)
            from public.mengsel_regels r where r.mengsel_id = m.id and not r.apart)
  from public.mengsels m
  where (select public.is_actieve_medewerker())
  order by m.naam;
$$;
revoke all on function public.mengboek() from public, anon;
grant execute on function public.mengboek() to authenticated;

-- p_gezien: bijgewerkt_op zoals het scherm die ophaalde, tegen het overschrijven van andermans wijziging.
-- p_regels: [{ingredient, kg}] in volgorde. Losse mixen met een schaplabel worden in de labelapp aangepast.
create or replace function public.mengboek_bewaren(p_id uuid, p_gezien timestamptz, p_notitie text, p_regels jsonb)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_nu timestamptz;
  v_oud public.mengsel_regels[];
  v_factor numeric;
begin
  if not public.is_admin() then
    raise exception 'Alleen de admin kan het Mengboek aanpassen.' using errcode = '42501';
  end if;
  select bijgewerkt_op into v_nu from public.mengsels where id = p_id and not schaplabel for update;
  if not found then
    raise exception 'Dit recept kan hier niet aangepast worden.';
  end if;
  if v_nu is distinct from p_gezien then
    raise exception 'Iemand anders heeft dit recept intussen gewijzigd. Laad de pagina opnieuw.';
  end if;
  if jsonb_typeof(p_regels) is distinct from 'array' or jsonb_array_length(p_regels) = 0 then
    raise exception 'Het recept heeft minstens één ingrediënt nodig.';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_regels) n(ingredient text, kg numeric)
             where coalesce(btrim(n.ingredient), '') = '' or n.kg is null or n.kg <= 0) then
    raise exception 'Vul bij elk ingrediënt een naam en een gewicht in.';
  end if;
  if (select count(*) <> count(distinct lower(btrim(n.ingredient))) from jsonb_to_recordset(p_regels) n(ingredient text)) then
    raise exception 'Een ingrediënt staat dubbel in het recept.';
  end if;

  select array_agg(r) into v_oud from public.mengsel_regels r where r.mengsel_id = p_id;
  -- Een los zakje houdt dezelfde verhouding tot het mengsel.
  select (select sum(n.kg) from jsonb_to_recordset(p_regels) n(kg numeric)) / sum(o.kg)
    into v_factor from unnest(v_oud) o where not o.apart;

  update public.mengsels set notitie = nullif(btrim(p_notitie), ''), bijgewerkt_op = clock_timestamp() where id = p_id;
  delete from public.mengsel_regels where mengsel_id = p_id;
  -- De koppeling met het losse product blijft zolang de naam van het ingrediënt gelijk is.
  insert into public.mengsel_regels (mengsel_id, volgorde, ingredient, kg, artikel_id, inkoopproduct_id, deel_mengsel_id, vraag, apart)
  select p_id, n.nr, n.ingredient, n.kg, o.artikel_id, o.inkoopproduct_id, o.deel_mengsel_id, o.vraag, false
    from (select btrim(e.w ->> 'ingredient') as ingredient, (e.w ->> 'kg')::numeric as kg, e.nr
            from jsonb_array_elements(p_regels) with ordinality e(w, nr)) n
    left join unnest(v_oud) o on lower(o.ingredient) = lower(n.ingredient) and not o.apart
  union all
  select p_id, jsonb_array_length(p_regels) + row_number() over (order by o.volgorde), o.ingredient, o.kg * v_factor,
         o.artikel_id, o.inkoopproduct_id, o.deel_mengsel_id, o.vraag, true
    from unnest(v_oud) o where o.apart;
end $$;
revoke all on function public.mengboek_bewaren(uuid, timestamptz, text, jsonb) from public, anon;
grant execute on function public.mengboek_bewaren(uuid, timestamptz, text, jsonb) to authenticated;

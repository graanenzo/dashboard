-- Verkoopdashboard: webshopcijfers vanaf de eerste bestelling, kassacijfers pas vanaf 7 december 2026
-- (daarvoor test/onvolledig). Het dashboard geeft voortaan een eerdere begindatum mee.
do $$
declare f regprocedure; d text; n text;
begin
  foreach f in array array['public.verkoop_overzicht(timestamptz, timestamptz, text)'::regprocedure,
                           'public.verkoop_per_dag(timestamptz, timestamptz, text)'::regprocedure] loop
    d := pg_get_functiondef(f);
    if position('2026-12-07' in d) > 0 then continue; end if;
    n := regexp_replace(d, 'v\.tijd\s*>=\s*p_van', 'v.tijd >= greatest(p_van, timestamptz ''2026-12-07 00:00+01'')');
    if n = d then raise exception '% is gewijzigd; pas de kassadatum met de hand aan', f; end if;
    execute n;
  end loop;
end $$;

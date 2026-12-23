-- Eén prijs per product: artikelenlijst, labelapp, kassa en webshop.
-- Volgorde bij het live zetten: eerst Edge Function woocommerce-prijs-sync, dan deze migratie, dan het dashboard.

-- 1. Artikelen -> labelapp. (Labelapp -> artikelen bestond al: label_verpakking_naar_artikel.)
create or replace function public.artikel_prijs_naar_label() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  update public.label_verpakkingen v set prijs = new.prijs, bijgewerkt_op = now()
  where v.id = new.label_verpakking_id and v.prijs is distinct from new.prijs;
  return null;
end $$;
revoke all on function public.artikel_prijs_naar_label() from public, anon, authenticated;

drop trigger if exists artikel_prijs_naar_label on public.artikelen;
create trigger artikel_prijs_naar_label after update of prijs on public.artikelen
  for each row when (new.prijs is distinct from old.prijs and new.prijs is not null and new.label_verpakking_id is not null)
  execute function public.artikel_prijs_naar_label();

-- Komt de prijs net uit artikelen, dan hoeft hij niet terug. Anders zou een PLU of "uitgezet"
-- die alleen in artikelen staat door een prijswijziging worden overschreven.
create or replace function public.label_verpakking_sync() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'UPDATE' and pg_trigger_depth() > 1
     and to_jsonb(new) - 'prijs' - 'bijgewerkt_op' = to_jsonb(old) - 'prijs' - 'bijgewerkt_op' then
    return null;
  end if;
  perform public.label_naar_artikel(new.id);
  return null;
end $$;

-- 2. Wachtrij en meldingen: één regel per webshopproduct per prijswijziging.
create table public.webshop_prijs_wijzigingen (
  id bigint generated always as identity primary key,
  artikel_id uuid not null references public.artikelen(id) on delete cascade,
  woo_id bigint not null,
  naam text,
  prijs_oud numeric(10,2),
  prijs_nieuw numeric(10,2) not null,
  actieprijs numeric(10,2),
  status text not null default 'nieuw'
    check (status in ('nieuw', 'bezig', 'wacht', 'akkoord', 'gelukt', 'gelijk', 'mislukt', 'afgewezen', 'vervallen')),
  goedgekeurd boolean not null default false,
  pogingen integer not null default 0,
  fout text,
  gemaakt_op timestamptz not null default now(),
  geclaimd_op timestamptz,
  verwerkt_op timestamptz,
  gezien_op timestamptz
);
comment on table public.webshop_prijs_wijzigingen is 'Prijswijzigingen die vanzelf naar WooCommerce gaan, tegelijk de meldingen op het dashboard';
create unique index webshop_prijs_wijzigingen_open on public.webshop_prijs_wijzigingen (woo_id)
  where status in ('nieuw', 'akkoord', 'wacht');
create index webshop_prijs_wijzigingen_ongezien on public.webshop_prijs_wijzigingen (gemaakt_op) where gezien_op is null;
create index webshop_prijs_wijzigingen_artikel on public.webshop_prijs_wijzigingen (artikel_id);

create or replace function private.mag_webshopprijzen() returns boolean
language sql stable security definer set search_path to '' as $$
  select public.is_admin() or public.is_beheerder();
$$;
revoke all on function private.mag_webshopprijzen() from public, anon;
grant execute on function private.mag_webshopprijzen() to authenticated, service_role;

alter table public.webshop_prijs_wijzigingen enable row level security;
revoke all on public.webshop_prijs_wijzigingen from anon, authenticated;
grant select on public.webshop_prijs_wijzigingen to authenticated;
grant select, insert, update, delete on public.webshop_prijs_wijzigingen to service_role;
create policy lezen on public.webshop_prijs_wijzigingen for select to authenticated
  using ((select private.mag_webshopprijzen()));

create or replace function public.artikel_prijs_naar_webshop() returns trigger
language plpgsql security definer set search_path to '' as $$
begin
  update public.webshop_prijs_wijzigingen w set status = 'vervallen', verwerkt_op = now()
  where w.status in ('nieuw', 'akkoord', 'wacht', 'mislukt')
    and w.woo_id in (select k.woo_id from public.webshop_koppeling k where k.artikel_id = new.id);
  insert into public.webshop_prijs_wijzigingen (artikel_id, woo_id, naam, prijs_oud, prijs_nieuw)
  select distinct on (p.woo_id) new.id, p.woo_id, p.naam, p.normale_prijs, round(new.prijs * coalesce(k.aantal_per_stuk, 1), 2)
  from public.webshop_koppeling k join public.webshop_producten p on p.woo_id = k.woo_id
  where k.artikel_id = new.id
  order by p.woo_id;
  return null;
end $$;
revoke all on function public.artikel_prijs_naar_webshop() from public, anon, authenticated;

drop trigger if exists artikel_prijs_naar_webshop on public.artikelen;
create trigger artikel_prijs_naar_webshop after update of prijs on public.artikelen
  for each row when (new.prijs is distinct from old.prijs and new.prijs > 0 and new.actief)
  execute function public.artikel_prijs_naar_webshop();

-- 3. Voor de Edge Function (service_role): openstaande regels ophalen en op 'bezig' zetten.
-- Een regel wacht zolang er voor hetzelfde product nog een eerdere bezig is; na 5 minuten telt die als vastgelopen.
create or replace function public.webshop_prijs_claim(p_max integer default 20)
returns table (id bigint, woo_id bigint, parent_id bigint, type text, naam text, prijs_nieuw numeric, goedgekeurd boolean, pogingen integer)
language plpgsql security definer set search_path to '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('webshop_prijs_claim'));
  update public.webshop_prijs_wijzigingen w set status = 'vervallen', verwerkt_op = now()
  where w.status = 'bezig' and w.geclaimd_op < now() - interval '5 minutes'
    and exists (select 1 from public.webshop_prijs_wijzigingen n where n.woo_id = w.woo_id and n.id > w.id and n.status in ('nieuw', 'akkoord', 'wacht'));
  update public.webshop_prijs_wijzigingen w
  set status = case when w.pogingen >= 5 then 'mislukt' else 'nieuw' end,
      fout = coalesce(w.fout, 'Geen antwoord gekregen'), verwerkt_op = now()
  where w.status = 'bezig' and w.geclaimd_op < now() - interval '5 minutes';
  update public.webshop_prijs_wijzigingen w
  set status = 'mislukt', fout = 'Product staat niet meer in de webshop', verwerkt_op = now()
  where w.status in ('nieuw', 'akkoord') and not exists (select 1 from public.webshop_producten p where p.woo_id = w.woo_id);
  return query
  with gekozen as (
    select w.id from public.webshop_prijs_wijzigingen w
    where w.status in ('nieuw', 'akkoord')
      and (w.pogingen = 0 or w.verwerkt_op < now() - interval '1 minute' * w.pogingen)
      and not exists (select 1 from public.webshop_prijs_wijzigingen b where b.woo_id = w.woo_id and b.status = 'bezig')
    order by w.id limit p_max
  )
  update public.webshop_prijs_wijzigingen w
  set status = 'bezig', geclaimd_op = now(), pogingen = w.pogingen + 1
  from gekozen g, public.webshop_producten p
  where w.id = g.id and p.woo_id = w.woo_id
  returning w.id, w.woo_id, p.parent_id, p.type, p.naam, w.prijs_nieuw, w.goedgekeurd, w.pogingen;
end $$;
revoke all on function public.webshop_prijs_claim(integer) from public, anon, authenticated;
grant execute on function public.webshop_prijs_claim(integer) to service_role;

-- Uitkomst bewaren. Is er intussen een nieuwere prijs, dan hoeft een mislukte of wachtende regel niet meer.
create or replace function public.webshop_prijs_klaar(p_id bigint, p_status text, p_oud numeric, p_actie numeric, p_fout text)
returns void language plpgsql security definer set search_path to '' as $$
declare r public.webshop_prijs_wijzigingen; v_status text := p_status;
begin
  select * into r from public.webshop_prijs_wijzigingen where id = p_id and status = 'bezig' for update;
  if not found then return; end if;
  if v_status not in ('gelukt', 'gelijk') and exists (
    select 1 from public.webshop_prijs_wijzigingen n where n.woo_id = r.woo_id and n.id > r.id and n.status in ('nieuw', 'akkoord', 'wacht')) then
    v_status := 'vervallen';
  end if;
  update public.webshop_prijs_wijzigingen
  set status = v_status, prijs_oud = coalesce(p_oud, prijs_oud), actieprijs = p_actie, fout = p_fout, verwerkt_op = now()
  where id = p_id;
end $$;
revoke all on function public.webshop_prijs_klaar(bigint, text, numeric, numeric, text) from public, anon, authenticated;
grant execute on function public.webshop_prijs_klaar(bigint, text, numeric, numeric, text) to service_role;

-- 4. Knoppen op het dashboard.
create or replace function public.webshop_prijs_beslis(p_id bigint, p_actie text) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not private.mag_webshopprijzen() then raise exception 'Geen toegang'; end if;
  if p_actie = 'ja' then
    update public.webshop_prijs_wijzigingen set status = 'akkoord', goedgekeurd = true, pogingen = 0, fout = null
    where id = p_id and status = 'wacht';
  elsif p_actie = 'nee' then
    update public.webshop_prijs_wijzigingen set status = 'afgewezen', verwerkt_op = now(), gezien_op = now()
    where id = p_id and status = 'wacht';
  elsif p_actie = 'opnieuw' then
    update public.webshop_prijs_wijzigingen w set status = 'nieuw', pogingen = 0, fout = null
    where w.id = p_id and w.status = 'mislukt'
      and not exists (select 1 from public.webshop_prijs_wijzigingen n where n.woo_id = w.woo_id and n.id > w.id);
  else raise exception 'Onbekende actie';
  end if;
  if not found then raise exception 'Deze melding is intussen veranderd'; end if;
end $$;
create or replace function public.webshop_prijs_gezien(p_ids bigint[]) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not private.mag_webshopprijzen() then raise exception 'Geen toegang'; end if;
  update public.webshop_prijs_wijzigingen set gezien_op = now()
  where id = any(p_ids) and gezien_op is null and status in ('gelukt', 'mislukt');
end $$;
revoke all on function public.webshop_prijs_beslis(bigint, text) from public, anon;
revoke all on function public.webshop_prijs_gezien(bigint[]) from public, anon;
grant execute on function public.webshop_prijs_beslis(bigint, text) to authenticated;
grant execute on function public.webshop_prijs_gezien(bigint[]) to authenticated;

-- 5. Elke minuut kijken; alleen aanroepen als er iets te doen is.
select cron.schedule('webshop-prijzen', '* * * * *', $cron$
  select net.http_post(
    url := 'https://gxlbqxdloucaisnxmpky.supabase.co/functions/v1/woocommerce-prijs-sync',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-sync-geheim', (select decrypted_secret from vault.decrypted_secrets where name = 'woo_sync_geheim')),
    body := '{}'::jsonb, timeout_milliseconds := 120000)
  where exists (select 1 from public.webshop_prijs_wijzigingen where status in ('nieuw', 'akkoord', 'bezig'));
$cron$);

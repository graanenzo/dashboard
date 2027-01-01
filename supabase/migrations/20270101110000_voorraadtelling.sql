-- Voorraad tellen (jaartelling). Staat los van voorraad_mutaties: tellen verandert de huidige voorraad niet.
-- Elke keer tellen is een eigen regel; het totaal van een product is de som van de regels die niet zijn ingetrokken.
-- Het id van een regel komt van de iPad, zodat opnieuw versturen na een storing nooit dubbel telt.
create table public.tellingen (
  id uuid primary key default gen_random_uuid(),
  naam text not null,
  gestart_op timestamptz not null default now(),
  afgesloten_op timestamptz
);
-- Er is hooguit één telling tegelijk open.
create unique index tellingen_een_open on public.tellingen ((true)) where afgesloten_op is null;

create table public.telregels (
  id uuid primary key,
  telling_id uuid not null references public.tellingen (id),
  artikel_id uuid references public.artikelen (id),
  omschrijving text,           -- zelf opgeschreven product dat niet in de artikelen staat
  code text,                   -- gescande barcode
  aantal numeric not null check (aantal >= 0 and aantal < 100000),
  eenheid text not null check (eenheid in ('stuks', 'kg')),
  toelichting text,            -- bijv. "3 zakken × 25 kg + 4 kg los"
  apparaat text,
  geteld_op timestamptz not null default now(),
  ingetrokken boolean not null default false,
  door uuid default auth.uid(),
  bijgewerkt_op timestamptz not null default now(),
  check (artikel_id is not null or nullif(btrim(omschrijving), '') is not null)
);
create index telregels_bijgewerkt on public.telregels (telling_id, bijgewerkt_op, id);
create index telregels_artikel on public.telregels (artikel_id);

-- Bewaakt dat een afgesloten telling niet meer verandert en zet de wijzigtijd, waarop de andere iPad bijwerkt.
create function private.telregel_bewaken() returns trigger
language plpgsql security definer set search_path to '' as $$
declare v_dicht timestamptz;
begin
  if tg_op = 'UPDATE' then
    -- Alleen intrekken (of terugzetten) kan achteraf; de getelde regel zelf blijft staan zoals hij was.
    if (new.telling_id, new.artikel_id, new.omschrijving, new.code, new.aantal, new.eenheid)
       is distinct from (old.telling_id, old.artikel_id, old.omschrijving, old.code, old.aantal, old.eenheid) then
      raise exception 'Een telregel kan alleen worden ingetrokken';
    end if;
    new.door := old.door;
    new.geteld_op := old.geteld_op;
    if new.ingetrokken = old.ingetrokken then return new; end if;
  else
    new.door := auth.uid();
  end if;
  select afgesloten_op into v_dicht from public.tellingen where id = new.telling_id for share;
  if v_dicht is not null then raise exception 'Deze telling is afgesloten'; end if;
  new.bijgewerkt_op := clock_timestamp();
  return new;
end $$;
revoke all on function private.telregel_bewaken() from public;
create trigger telregel_bewaken before insert or update on public.telregels
  for each row execute function private.telregel_bewaken();

alter table public.tellingen enable row level security;
alter table public.telregels enable row level security;
revoke all on public.tellingen, public.telregels from anon, authenticated;
grant select, insert, update on public.tellingen to authenticated;
grant select, insert, update on public.telregels to authenticated;

create policy lezen on public.tellingen for select to authenticated using (true);
create policy admin_maken on public.tellingen for insert to authenticated with check ((select public.is_admin()));
create policy admin_wijzigen on public.tellingen for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
create policy lezen on public.telregels for select to authenticated using (true);
create policy tellen on public.telregels for insert to authenticated with check (true);
create policy intrekken on public.telregels for update to authenticated using (true) with check (true);

insert into public.tellingen (naam) values ('Jaartelling 1 januari 2027');

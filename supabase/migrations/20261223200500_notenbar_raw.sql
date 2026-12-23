-- Losse noten kunnen raw (ongebrand) zijn: kadertje "raw" op het schaplabel.
alter table public.notenbar add column raw boolean not null default false;
comment on column public.notenbar.raw is 'Raw (ongebrand): kadertje "raw" op het schaplabel van een los product.';
update public.notenbar set raw = true where labelnaam in ('Walnoten', 'Paranoten');

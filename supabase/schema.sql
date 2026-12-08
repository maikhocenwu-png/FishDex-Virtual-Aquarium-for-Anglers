-- FishDex database (Supabase / PostgreSQL)
--

-- It's documentation for the repo. If any teammate needs their own Supabase project, 
-- They can run the file to rebuild the same database.
-- The app never reads it, and running or committing it changes nothing in your live database.

-- security policies and the trigger were read from the database itself.
-- The species catalog is not included here, as it is data, not schema.

--This is for the Supabase SQL editor, not for psql, so no \c or \i commands.

-- ---------------------------------------------------------------- tables --

create table public.species (
  id              serial primary key,
  common_name     text not null unique,
  scientific_name text unique,
  habitat         text not null
                  check (habitat in ('freshwater', 'saltwater', 'brackish', 'unknown')),
  region          text,
  created_at      timestamptz not null default now()
);

create table public.profiles (
  id               uuid primary key references auth.users (id) on delete cascade,
  display_name     text check (char_length(display_name) between 1 and 30),
  share_location   boolean not null default false,
  share_photos     boolean not null default false,
  allow_comparison boolean not null default false,
  created_at       timestamptz not null default now()
);

create table public.catches (
  id            uuid primary key,  -- made on the phone before saving
  user_id       uuid not null default auth.uid()
                references auth.users (id) on delete cascade,
  species_id    integer not null references public.species (id),
  caught_at     timestamptz not null,
  photo_path    text,
  location_text text check (char_length(location_text) <= 200),
  latitude      numeric check (latitude between -90 and 90),
  longitude     numeric check (longitude between -180 and 180),
  length_cm     numeric check (length_cm > 0),
  weight_kg     numeric check (weight_kg > 0),
  notes         text check (char_length(notes) <= 500),
  created_at    timestamptz not null default now()
);

create table public.aquarium_fish (
  id          uuid primary key default gen_random_uuid(),
  catch_id    uuid not null unique
              references public.catches (id) on delete cascade,
  user_id     uuid not null references auth.users (id) on delete cascade,
  last_fed_at timestamptz,  -- hunger is worked out in the app: 6 hours
  created_at  timestamptz not null default now()
);

-- One fish per catch, made by the database (the app cannot create fish).
-- VERIFY: function body.
create or replace function public.create_fish_for_catch()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.aquarium_fish (catch_id, user_id)
  values (new.id, new.user_id);
  return new;
end;
$$;

create trigger on_catch_created
  after insert on public.catches
  for each row execute function public.create_fish_for_catch();

-- ------------------------------------------------- row-level security -----

alter table public.species       enable row level security;
alter table public.profiles      enable row level security;
alter table public.catches       enable row level security;
alter table public.aquarium_fish enable row level security;

create policy "species are readable" on public.species
  for select to anon, authenticated using (true);

create policy "own profile: read" on public.profiles
  for select to authenticated using (auth.uid() = id);
create policy "own profile: update" on public.profiles
  for update to authenticated
  using (auth.uid() = id) with check (auth.uid() = id);

create policy "own catches: read" on public.catches
  for select to authenticated using (auth.uid() = user_id);
create policy "own catches: add" on public.catches
  for insert to authenticated with check (auth.uid() = user_id);
create policy "own catches: edit" on public.catches
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);

create policy "own fish: read" on public.aquarium_fish
  for select to authenticated using (auth.uid() = user_id);
create policy "own fish: feed" on public.aquarium_fish
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- ------------------------------------------------------ photo storage -----
-- Private bucket; each account's photos live in a folder named after it:
--   catch-photos/<account id>/<catch id>.jpg
-- VERIFY: bucket settings.
insert into storage.buckets (id, name, public)
values ('catch-photos', 'catch-photos', false)
on conflict (id) do nothing;

create policy "own photos: read" on storage.objects
  for select to authenticated
  using (bucket_id = 'catch-photos'
         and (storage.foldername(name))[1] = (auth.uid())::text);
create policy "own photos: add" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'catch-photos'
              and (storage.foldername(name))[1] = (auth.uid())::text);
create policy "own photos: replace" on storage.objects
  for update to authenticated
  using (bucket_id = 'catch-photos'
         and (storage.foldername(name))[1] = (auth.uid())::text)
  with check (bucket_id = 'catch-photos'
              and (storage.foldername(name))[1] = (auth.uid())::text);

-- ------------------------------------------------ aquarium appearance -----
-- Tank style and decorations, so every phone shows the same tank. One row per
-- account. "modified" is a timestamp in milliseconds; the newer copy wins.
create table if not exists public.aquarium_settings (
  user_id  uuid primary key default auth.uid()
           references auth.users (id) on delete cascade,
  look     text   not null default 'Ocean',
  decor    jsonb  not null default '[]'::jsonb,
  modified bigint not null default 0
);

alter table public.aquarium_settings enable row level security;

create policy "own tank: read" on public.aquarium_settings
  for select to authenticated using (auth.uid() = user_id);
create policy "own tank: add" on public.aquarium_settings
  for insert to authenticated with check (auth.uid() = user_id);
create policy "own tank: edit" on public.aquarium_settings
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);

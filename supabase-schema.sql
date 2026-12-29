-- =====================================================================
-- Akoko Hangout — Supabase Schema, Storage & Real-Time Setup
-- Run this entire script ONCE in: Supabase Dashboard -> SQL Editor -> Run
-- =====================================================================

create extension if not exists pgcrypto;

-- 1) PRIVATE CREDENTIALS TABLE (never readable directly from client)
create table if not exists public.member_auth (
  member_id text primary key,
  username text unique not null,
  password_hash text not null,
  is_owner boolean not null default false,
  created_at timestamptz not null default now()
);

alter table public.member_auth enable row level security;
-- Intentionally NO select/insert/update policies on member_auth.
-- Clients interact only through SECURITY DEFINER RPC functions below.

-- 2) PUBLIC PROFILES TABLE (never contains username or password hash)
create table if not exists public.members (
  id text primary key,
  anon_alias text not null,
  real_name text not null default '',
  spot text not null default '',
  bio text not null default 'Anonymous Akoko Hangout member',
  color text not null default '#d96a2c',
  is_owner boolean not null default false,
  identity_revealed boolean not null default false,
  revealed_to text[] not null default '{}',
  friends text[] not null default '{}',
  joined_at bigint not null default (extract(epoch from now()) * 1000)::bigint,
  constraint members_max_15_friends check (coalesce(array_length(friends, 1), 0) <= 15)
);

-- 3) PHOTOS & COMMENTS
create table if not exists public.photos (
  id text primary key,
  author_id text references public.members(id) on delete set null,
  author text not null,
  location text not null default 'Akoko Hangout',
  caption text not null,
  tag text not null default 'Vibe',
  filter text not null default 'none',
  src text not null, -- Supabase Storage public URL or data URL
  is_sample boolean not null default false,
  reactions jsonb not null default '{"❤️":0,"🔥":0,"🎉":0,"😍":0}'::jsonb,
  created_at bigint not null default (extract(epoch from now()) * 1000)::bigint
);

create table if not exists public.photo_comments (
  id text primary key,
  photo_id text not null references public.photos(id) on delete cascade,
  author_id text references public.members(id) on delete set null,
  author text not null,
  text text not null,
  at bigint not null default (extract(epoch from now()) * 1000)::bigint
);

create index if not exists idx_photo_comments_photo_id on public.photo_comments(photo_id);

-- 4) PUBLIC CHAT ROOMS (owner-created only) & MESSAGES
create table if not exists public.chat_rooms (
  id text primary key,
  name text not null,
  icon text not null default '💬',
  topic text not null default 'Official Akoko Hangout room.',
  created_by text not null references public.members(id),
  created_at bigint not null default (extract(epoch from now()) * 1000)::bigint
);

create table if not exists public.chat_messages (
  id text primary key,
  room_id text not null references public.chat_rooms(id) on delete cascade,
  sender_id text references public.members(id) on delete set null,
  text text not null default '',
  img text not null default '',
  reactions jsonb not null default '{"❤️":0,"🔥":0,"👍":0,"😂":0}'::jsonb,
  created_at bigint not null default (extract(epoch from now()) * 1000)::bigint
);

create index if not exists idx_chat_messages_room_id on public.chat_messages(room_id);

-- 5) PRIVATE 1-ON-1 DMs (always exactly 2 participants) & MESSAGES
create table if not exists public.direct_messages (
  id text primary key,
  participants text[] not null,
  updated_at bigint not null default (extract(epoch from now()) * 1000)::bigint,
  constraint dm_exactly_two_users check (array_length(participants, 1) = 2)
);

create table if not exists public.dm_messages (
  id text primary key,
  dm_id text not null references public.direct_messages(id) on delete cascade,
  sender_id text references public.members(id) on delete set null,
  system boolean not null default false,
  text text not null default '',
  img text not null default '',
  video_url text not null default '',
  video_duration numeric,
  reactions jsonb not null default '{"❤️":0,"🔥":0,"👍":0,"😂":0}'::jsonb,
  created_at bigint not null default (extract(epoch from now()) * 1000)::bigint,
  constraint dm_video_max_3_min check (video_duration is null or video_duration <= 180)
);

create index if not exists idx_dm_messages_dm_id on public.dm_messages(dm_id);

-- 6) EVENTS & POLLS
create table if not exists public.events (
  id text primary key,
  title text not null,
  venue text not null,
  date text not null,
  capacity int not null default 120,
  rsvps int not null default 0,
  description text not null default '',
  created_at bigint not null default (extract(epoch from now()) * 1000)::bigint
);

create table if not exists public.polls (
  id text primary key,
  question text not null,
  options jsonb not null default '[]'::jsonb,
  created_at bigint not null default (extract(epoch from now()) * 1000)::bigint
);

-- =====================================================================
-- RLS POLICIES (client talks via anon key; credentials stay isolated)
-- Note: For production hardening against untrusted callers, move writes
-- behind authenticated JWTs / Edge Functions.
-- =====================================================================
alter table public.members enable row level security;
alter table public.photos enable row level security;
alter table public.photo_comments enable row level security;
alter table public.chat_rooms enable row level security;
alter table public.chat_messages enable row level security;
alter table public.direct_messages enable row level security;
alter table public.dm_messages enable row level security;
alter table public.events enable row level security;
alter table public.polls enable row level security;

-- Drop existing policies safely if re-running script
do $$
declare
  tbl text;
begin
  foreach tbl in array array[
    'members','photos','photo_comments','chat_rooms','chat_messages',
    'direct_messages','dm_messages','events','polls'
  ] loop
    execute format('drop policy if exists "akoko_public_read" on public.%I', tbl);
    execute format('drop policy if exists "akoko_public_insert" on public.%I', tbl);
    execute format('drop policy if exists "akoko_public_update" on public.%I', tbl);
    execute format('drop policy if exists "akoko_public_delete" on public.%I', tbl);
  end loop;
end $$;

-- Read policies (public community tables; member_auth has NO read policy)
create policy "akoko_public_read" on public.members for select using (true);
create policy "akoko_public_read" on public.photos for select using (true);
create policy "akoko_public_read" on public.photo_comments for select using (true);
create policy "akoko_public_read" on public.chat_rooms for select using (true);
create policy "akoko_public_read" on public.chat_messages for select using (true);
create policy "akoko_public_read" on public.direct_messages for select using (true);
create policy "akoko_public_read" on public.dm_messages for select using (true);
create policy "akoko_public_read" on public.events for select using (true);
create policy "akoko_public_read" on public.polls for select using (true);

-- Write policies for community content (chat_rooms insert/delete gated by RPC!)
create policy "akoko_public_insert" on public.photos for insert with check (true);
create policy "akoko_public_update" on public.photos for update using (true);
create policy "akoko_public_delete" on public.photos for delete using (true);

create policy "akoko_public_insert" on public.photo_comments for insert with check (true);
create policy "akoko_public_insert" on public.chat_messages for insert with check (true);
create policy "akoko_public_update" on public.chat_messages for update using (true);

create policy "akoko_public_insert" on public.direct_messages for insert with check (array_length(participants, 1) = 2);
create policy "akoko_public_update" on public.direct_messages for update using (true);

create policy "akoko_public_insert" on public.dm_messages for insert with check (video_duration is null or video_duration <= 180);
create policy "akoko_public_update" on public.dm_messages for update using (true);

create policy "akoko_public_insert" on public.events for insert with check (true);
create policy "akoko_public_update" on public.events for update using (true);

create policy "akoko_public_insert" on public.polls for insert with check (true);
create policy "akoko_public_update" on public.polls for update using (true);

-- =====================================================================
-- SECURE RPC FUNCTIONS (bcrypt hashed passwords, owner check, 15-friend cap)
-- =====================================================================

create or replace function public.akoko_signup(
  p_username text,
  p_password text,
  p_anon_alias text,
  p_color text default '#d96a2c',
  p_spot text default ''
) returns public.members
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text := lower(trim(p_username));
  v_id text := 'u_' || encode(gen_random_bytes(8), 'hex');
  v_row public.members;
begin
  if v_user !~ '^[a-z0-9_.-]{3,24}$' then
    raise exception 'Username must be 3-24 characters (letters, numbers, _, ., -).';
  end if;
  if length(coalesce(p_password, '')) < 4 then
    raise exception 'Password must be at least 4 characters.';
  end if;
  if exists (select 1 from public.member_auth where username = v_user) then
    raise exception 'That private username is already taken.';
  end if;

  insert into public.members (id, anon_alias, spot, color, is_owner, identity_revealed, revealed_to, friends)
  values (v_id, coalesce(nullif(trim(p_anon_alias), ''), 'Anon #' || (100 + floor(random() * 899))::int), coalesce(trim(p_spot), ''), coalesce(p_color, '#d96a2c'), false, false, '{}', '{}')
  returning * into v_row;

  insert into public.member_auth (member_id, username, password_hash, is_owner)
  values (v_id, v_user, crypt(p_password, gen_salt('bf')), false);

  return v_row;
end;
$$;

create or replace function public.akoko_login(
  p_username text,
  p_password text
) returns public.members
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_user text := lower(trim(p_username));
  v_auth public.member_auth;
  v_row public.members;
begin
  select * into v_auth from public.member_auth where username = v_user;
  if not found then
    raise exception 'Invalid private username or password.';
  end if;
  if v_auth.password_hash <> crypt(coalesce(p_password, ''), v_auth.password_hash) then
    raise exception 'Invalid private username or password.';
  end if;
  select * into v_row from public.members where id = v_auth.member_id;
  return v_row;
end;
$$;

create or replace function public.akoko_update_friends(
  p_member_id text,
  p_friends text[]
) returns public.members
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_clean text[];
  v_row public.members;
begin
  select coalesce(array_agg(distinct f), '{}') into v_clean
  from unnest(coalesce(p_friends, '{}')) as f
  where f <> p_member_id;

  if coalesce(array_length(v_clean, 1), 0) > 15 then
    raise exception 'Friend circle limit reached: maximum 15 friends allowed.';
  end if;

  update public.members set friends = v_clean where id = p_member_id returning * into v_row;
  return v_row;
end;
$$;

create or replace function public.akoko_update_identity(
  p_member_id text,
  p_real_name text,
  p_spot text,
  p_global_reveal boolean default null,
  p_reveal_target text default null,
  p_reveal_to_target boolean default null
) returns public.members
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_row public.members;
  v_revealed_to text[];
begin
  select * into v_row from public.members where id = p_member_id;
  if not found then raise exception 'Member not found.'; end if;

  v_revealed_to := coalesce(v_row.revealed_to, '{}');
  if p_reveal_target is not null and p_reveal_to_target is not null then
    if p_reveal_to_target then
      if not (p_reveal_target = any(v_revealed_to)) then
        v_revealed_to := array_append(v_revealed_to, p_reveal_target);
      end if;
    else
      v_revealed_to := array_remove(v_revealed_to, p_reveal_target);
    end if;
  end if;

  update public.members
  set real_name = coalesce(nullif(trim(p_real_name), ''), real_name),
      spot = coalesce(trim(p_spot), spot),
      identity_revealed = coalesce(p_global_reveal, identity_revealed),
      revealed_to = v_revealed_to
  where id = p_member_id
  returning * into v_row;

  return v_row;
end;
$$;

create or replace function public.akoko_owner_create_room(
  p_member_id text,
  p_name text,
  p_topic text,
  p_icon text default '💬'
) returns public.chat_rooms
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_is_owner boolean;
  v_slug text;
  v_room public.chat_rooms;
begin
  select is_owner into v_is_owner from public.member_auth where member_id = p_member_id;
  if not coalesce(v_is_owner, false) then
    raise exception 'Only the Akoko Hangout owner can create chat rooms.';
  end if;
  v_slug := regexp_replace(lower(trim(p_name)), '[^a-z0-9\s-]', '', 'g');
  v_slug := left(regexp_replace(v_slug, '\s+', '-', 'g'), 32);
  if v_slug = '' then v_slug := 'hangout-room'; end if;

  insert into public.chat_rooms (id, name, icon, topic, created_by)
  values ('room_' || encode(gen_random_bytes(6), 'hex'), v_slug, coalesce(nullif(p_icon, ''), '💬'), coalesce(nullif(trim(p_topic), ''), 'Official Akoko Hangout room.'), p_member_id)
  returning * into v_room;

  return v_room;
end;
$$;

create or replace function public.akoko_owner_delete_room(
  p_member_id text,
  p_room_id text
) returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_is_owner boolean;
  v_count int;
begin
  select is_owner into v_is_owner from public.member_auth where member_id = p_member_id;
  if not coalesce(v_is_owner, false) then
    raise exception 'Only the Akoko Hangout owner can delete chat rooms.';
  end if;
  select count(*) into v_count from public.chat_rooms;
  if v_count <= 1 then
    raise exception 'Keep at least one chat room open.';
  end if;
  delete from public.chat_rooms where id = p_room_id;
end;
$$;

-- =====================================================================
-- SEED DEFAULT OWNER & OFFICIAL ROOMS
-- Default owner login: username = owner | password = akoko2026
-- (Change the password in SQL later whenever you want!)
-- =====================================================================
insert into public.members (id, anon_alias, real_name, spot, bio, color, is_owner, identity_revealed)
values ('u_owner', 'Anon Host #001', 'Owner (Host)', 'Ikare-Akoko', 'Creator & host of Akoko Hangout', '#d96a2c', true, false)
on conflict (id) do nothing;

insert into public.member_auth (member_id, username, password_hash, is_owner)
values ('u_owner', 'owner', crypt('akoko2026', gen_salt('bf')), true)
on conflict (member_id) do nothing;

insert into public.chat_rooms (id, name, icon, topic, created_by)
values
  ('room_general', 'general-hangout', '💬', 'Open hangout chat for everyone — anonymous until you choose to reveal!', 'u_owner'),
  ('room_pics', 'picture-drops', '📸', 'Send your best snapshots straight into the chat and live gallery.', 'u_owner'),
  ('room_weekend', 'weekend-plans', '🎉', 'Ride shares, suya orders, music requests & event meetups.', 'u_owner')
on conflict (id) do nothing;

insert into public.events (id, title, venue, date, capacity, rsvps, description)
values
  ('ev_1', 'Akoko Sunset Hangout', 'Akoko Hills Courtyard, Ikare', to_char(now() + interval '4 days', 'YYYY-MM-DD"T"17:00'), 150, 94, 'Live acoustic sets, suya grill, open picture wall & sunset visualizer showcase.'),
  ('ev_2', 'Rooftop Games & Sip Night', 'Skyline Terrace, Akungba', to_char(now() + interval '10 days', 'YYYY-MM-DD"T"19:00'), 80, 52, 'Board games, trivia rounds, cold drinks & DJ classics all evening.')
on conflict (id) do nothing;

insert into public.polls (id, question, options)
values
  ('poll_1', 'Where should we host the next big Akoko Hangout?', '[{"id":"opt_a","label":"Ikare Hills Courtyard","votes":34},{"id":"opt_b","label":"Akungba Rooftop Lounge","votes":26},{"id":"opt_c","label":"Oka Rock Picnic Park","votes":19}]'::jsonb)
on conflict (id) do nothing;

-- =====================================================================
-- REALTIME PUBLICATION (live cross-phone updates!)
-- =====================================================================
do $$
declare
  tbl text;
begin
  foreach tbl in array array[
    'members','photos','photo_comments','chat_rooms','chat_messages',
    'direct_messages','dm_messages','events','polls'
  ] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = tbl
    ) then
      execute format('alter publication supabase_realtime add table public.%I', tbl);
    end if;
  end loop;
end $$;

-- =====================================================================
-- STORAGE BUCKET FOR PICTURES & SHORT VIDEOS (max 3 min)
-- =====================================================================
insert into storage.buckets (id, name, public, file_size_limit)
values ('akoko-media', 'akoko-media', true, 52428800) -- 50 MB max per clip/photo
on conflict (id) do update set public = true, file_size_limit = 52428800;

drop policy if exists "akoko_media_read" on storage.objects;
drop policy if exists "akoko_media_upload" on storage.objects;

create policy "akoko_media_read" on storage.objects
  for select using (bucket_id = 'akoko-media');

create policy "akoko_media_upload" on storage.objects
  for insert with check (bucket_id = 'akoko-media');


-- Required explicit table grants for newer Supabase sb_publishable_ keys
grant usage on schema public to anon, authenticated;
grant select on public.members to anon, authenticated;
grant select on public.chat_rooms to anon, authenticated;
grant select, insert, update, delete on public.photos to anon, authenticated;
grant select, insert on public.photo_comments to anon, authenticated;
grant select, insert, update on public.chat_messages to anon, authenticated;
grant select, insert, update on public.direct_messages to anon, authenticated;
grant select, insert, update on public.dm_messages to anon, authenticated;
grant select, insert, update on public.events to anon, authenticated;
grant select, insert, update on public.polls to anon, authenticated;

-- Allow the public anon client key to invoke Akoko Hangout RPCs
grant execute on function public.akoko_signup(text, text, text, text, text) to anon, authenticated;
grant execute on function public.akoko_login(text, text) to anon, authenticated;
grant execute on function public.akoko_update_friends(text, text[]) to anon, authenticated;
grant execute on function public.akoko_update_identity(text, text, text, boolean, text, boolean) to anon, authenticated;
grant execute on function public.akoko_owner_create_room(text, text, text, text) to anon, authenticated;
grant execute on function public.akoko_owner_delete_room(text, text) to anon, authenticated;


-- =====================================================================
-- Akoko Hangout — Quick 1-Run Permission & pgcrypto Fix for Supabase
-- Paste this into Supabase SQL Editor -> New query -> Run
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- 1) Fix search_path on RPC functions so crypt(), gen_salt(), gen_random_bytes() work
alter function public.akoko_signup(text, text, text, text) set search_path = public, extensions;
alter function public.akoko_login(text, text) set search_path = public, extensions;
alter function public.akoko_update_friends(text, text[]) set search_path = public, extensions;
alter function public.akoko_update_identity(text, text, text, boolean, text, boolean) set search_path = public, extensions;
alter function public.akoko_owner_create_room(text, text, text, text) set search_path = public, extensions;
alter function public.akoko_owner_delete_room(text, text) set search_path = public, extensions;

-- 2) Grant table permissions required by newer Supabase sb_publishable_ keys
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

-- Keep RPC execute permissions explicitly granted
grant execute on function public.akoko_signup(text, text, text, text) to anon, authenticated;
grant execute on function public.akoko_login(text, text) to anon, authenticated;
grant execute on function public.akoko_update_friends(text, text[]) to anon, authenticated;
grant execute on function public.akoko_update_identity(text, text, text, boolean, text, boolean) to anon, authenticated;
grant execute on function public.akoko_owner_create_room(text, text, text, text) to anon, authenticated;
grant execute on function public.akoko_owner_delete_room(text, text) to anon, authenticated;

-- 3) Ensure default Owner account & 3 official rooms exist
insert into public.members (id, anon_alias, real_name, spot, bio, color, is_owner, identity_revealed)
values ('u_owner', 'Anon Host #001', 'Owner (Host)', 'Ikare-Akoko', 'Creator & host of Akoko Hangout', '#d96a2c', true, false)
on conflict (id) do nothing;

insert into public.member_auth (member_id, username, password_hash, is_owner)
values ('u_owner', 'owner', extensions.crypt('akoko2026', extensions.gen_salt('bf')), true)
on conflict (member_id) do nothing;

insert into public.chat_rooms (id, name, icon, topic, created_by)
values
  ('room_general', 'general-hangout', '💬', 'Open hangout chat for everyone — anonymous until you choose to reveal!', 'u_owner'),
  ('room_pics', 'picture-drops', '📸', 'Send your best snapshots straight into the chat and live gallery.', 'u_owner'),
  ('room_weekend', 'weekend-plans', '🎉', 'Ride shares, suya orders, music requests & event meetups.', 'u_owner')
on conflict (id) do nothing;

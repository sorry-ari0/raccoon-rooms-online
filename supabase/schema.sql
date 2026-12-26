-- Raccoon Rooms, online part. Run once in the SQL editor of a new Supabase project.
-- Everything a player may do is decided here, because anyone can read the page's code and its public key.

create schema if not exists private; -- helpers the API does not expose
grant usage on schema private to authenticated;

/* ---------------- tables ---------------- */
create table public.saves ( -- one house per player, only theirs to see
  user_id uuid primary key default auth.uid() references auth.users on delete cascade,
  data jsonb not null check (octet_length(data::text) < 1200000),
  updated_at timestamptz not null default now()
);
create table public.homes ( -- houses their owners opened to visitors
  user_id uuid primary key default auth.uid() references auth.users on delete cascade,
  data jsonb not null check (octet_length(data::text) < 200000),
  updated_at timestamptz not null default now()
);
create table public.messages ( -- kept for a week so a report can be checked
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users on delete cascade,
  body text not null check (char_length(body) between 1 and 120),
  created_at timestamptz not null default now()
);
create index on public.messages (user_id, created_at desc);
create index on public.messages (created_at);
create table public.reports (
  id bigint generated always as identity primary key,
  reporter uuid not null default auth.uid() references auth.users on delete cascade,
  reported uuid not null references auth.users on delete cascade,
  why text not null default '' check (char_length(why) <= 300),
  created_at timestamptz not null default now(),
  unique (reporter, reported)
);
create table public.bans (
  user_id uuid primary key references auth.users on delete cascade,
  until timestamptz not null default 'infinity',
  why text not null default ''
);
create table private.blocked_words (word text primary key check (word = lower(word)));
create table private.nudges (user_id uuid primary key references auth.users on delete cascade, at timestamptz not null);

create function private.touch() returns trigger language plpgsql set search_path = '' as $$ begin new.updated_at := now(); return new; end $$;
create trigger touch before insert or update on public.saves for each row execute function private.touch();
create trigger touch before insert or update on public.homes for each row execute function private.touch();

/* ---------------- who may do what ---------------- */
create function private.banned() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.bans b where b.user_id = (select auth.uid()) and b.until > now()) $$;
create function private.guest() returns boolean language sql stable set search_path = '' as
$$ select coalesce(((select auth.jwt()) ->> 'is_anonymous')::boolean, true) $$;
revoke all on function private.banned(), private.guest() from public;
grant execute on function private.banned(), private.guest() to authenticated;

alter table public.saves enable row level security;
alter table public.homes enable row level security;
alter table public.messages enable row level security; -- no policies: only say() writes, only you read
alter table public.reports enable row level security;
alter table public.bans enable row level security;    -- no policies: only you
alter table private.blocked_words enable row level security;
alter table private.nudges enable row level security;

revoke all on public.saves, public.homes, public.messages, public.reports, public.bans from anon, authenticated;
grant select, insert, update, delete on public.saves, public.homes to authenticated;
grant insert (reported, why) on public.reports to authenticated;

-- a guest loses their account with their browser data, so saving for guests would only fill the database
create policy "own save" on public.saves for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and not (select private.guest()));
create policy "open homes can be visited" on public.homes for select to authenticated using (true);
create policy "own home: add" on public.homes for insert to authenticated with check (user_id = (select auth.uid()) and not (select private.guest()) and not (select private.banned()));
create policy "own home: change" on public.homes for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and not (select private.banned()));
create policy "own home: close" on public.homes for delete to authenticated using (user_id = (select auth.uid()));
create policy "report someone" on public.reports for insert to authenticated with check (reporter = (select auth.uid()) and reported <> (select auth.uid()));

/* ---------------- live channels ----------------
   lobby          who is online (presence); messages and far-away waves, sent by the database only
   place:<name>   movement and hugs between the players in one place, sent by the players
   RLS is already on for realtime.messages, and turning it on again fails, so there is no "enable" line. */
create policy "players listen" on realtime.messages for select to authenticated using (
  extension in ('presence', 'broadcast') and ((select realtime.topic()) = 'lobby' or (select realtime.topic()) like 'place:%') and not (select private.banned()));
create policy "players show up in the lobby" on realtime.messages for insert to authenticated with check (
  extension = 'presence' and (select realtime.topic()) = 'lobby' and not (select private.banned()));
create policy "players move" on realtime.messages for insert to authenticated with check (
  extension = 'broadcast' and (select realtime.topic()) like 'place:%' and not (select private.banned()));

/* ---------------- chat ---------------- */
create function public.say(p_text text) returns bigint language plpgsql security definer set search_path = '' as $$
declare me uuid := (select auth.uid()); t text; n bigint; w text;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if private.banned() then raise exception 'banned' using errcode = '42501'; end if;
  t := trim(regexp_replace(regexp_replace(normalize(coalesce(p_text, ''), nfkc), '[[:cntrl:]\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]', ' ', 'g'), '\s+', ' ', 'g'));
  t := regexp_replace(t, '(https?://|www\.)\S+|\S+@\S+\.\S+|\m[a-z0-9-]+\.(com|net|org|io|co|gg|xyz|me|app|ru|ly|link|site|info)\M\S*', '(link)', 'gi');
  t := left(trim(regexp_replace(t, '\+?\d([\s().-]*\d){6,}', '(number)', 'g')), 120);
  if t = '' then raise exception 'empty' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(me::text, 7)); -- two tabs cannot race past the limits
  if exists (select 1 from public.messages m where m.user_id = me and m.created_at > now() - interval '1 second')
    or (select count(*) from public.messages m where m.user_id = me and m.created_at > now() - interval '1 minute') >= 15
    then raise exception 'slow down' using errcode = '54000'; end if;
  for w in select b.word from private.blocked_words b where lower(t) ~ ('\m' || regexp_replace(b.word, '([^[:alnum:]])', '\\\1', 'g') || '(s|es|ed|er|ing)?\M') loop
    t := regexp_replace(t, '\m' || regexp_replace(w, '([^[:alnum:]])', '\\\1', 'g') || '(s|es|ed|er|ing)?\M', '****', 'gi'); end loop;
  t := left(t, 120); insert into public.messages (user_id, body) values (me, t) returning id into n;
  perform realtime.send(jsonb_build_object('id', me, 'n', n, 't', t), 'say', 'lobby', true);
  return n;
end $$;

create function public.wave(p_to uuid) returns void language plpgsql security definer set search_path = '' as $$
declare me uuid := (select auth.uid());
begin
  if me is null or private.banned() then raise exception 'not allowed' using errcode = '42501'; end if;
  insert into private.nudges as g (user_id, at) values (me, now()) on conflict (user_id) do update set at = now() where g.at < now() - interval '3 seconds';
  if not found then raise exception 'slow down' using errcode = '54000'; end if;
  perform realtime.send(jsonb_build_object('id', me, 'to', p_to, 'k', 'wave'), 'do', 'lobby', true);
end $$;
revoke all on function public.say(text), public.wave(uuid) from public, anon;
grant execute on function public.say(text), public.wave(uuid) to authenticated;

/* ---------------- sweeping up ---------------- */
create function private.sweep() returns void language sql security definer set search_path = '' as $$
  delete from public.messages m where m.created_at < now() - interval '7 days' and not exists (select 1 from public.reports r where r.reported = m.user_id);
  delete from auth.users u where u.is_anonymous and coalesce(u.last_sign_in_at, u.created_at) < now() - interval '30 days' and not exists (select 1 from public.reports r where r.reported = u.id);
$$;
revoke all on function private.sweep() from public, anon, authenticated;
-- Turn on the pg_cron extension first (Database > Extensions), then:
-- select cron.schedule('sweep', '17 4 * * *', 'select private.sweep()');

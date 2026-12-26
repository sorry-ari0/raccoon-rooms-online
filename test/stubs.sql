-- Just enough of Supabase to run schema.sql on a plain Postgres. Test use only.
create role anon nologin; create role authenticated nologin; create schema auth; create schema realtime;
create table auth.users (id uuid primary key default gen_random_uuid(), is_anonymous boolean not null default false, created_at timestamptz default now(), last_sign_in_at timestamptz);
create function auth.jwt() returns jsonb language sql stable as $$ select nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select (auth.jwt() ->> 'sub')::uuid $$;
create table realtime.messages (id bigint generated always as identity, topic text, extension text, event text, payload jsonb, private boolean); alter table realtime.messages enable row level security;
create function realtime.topic() returns text language sql stable as $$ select nullif(current_setting('realtime.topic', true), '') $$;
create function realtime.send(payload jsonb, event text, topic text, private boolean default true) returns void language sql security definer as $$ insert into realtime.messages (topic, extension, event, payload, private) values (topic, 'broadcast', event, payload, private) $$;
grant usage on schema auth, realtime, public to anon, authenticated; grant select, insert on realtime.messages to authenticated;
-- Supabase grants these by default, so the schema has to take them back
alter default privileges in schema public grant all on tables to anon, authenticated; alter default privileges in schema public grant execute on functions to anon, authenticated;

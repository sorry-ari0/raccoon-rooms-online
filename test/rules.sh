#!/bin/sh
# Runs schema.sql against a throwaway Postgres 16 and checks every rule. Needs postgres installed.
set -e; cd "$(dirname "$0")"; B=$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | tail -1); [ -n "$B" ] && PATH="$B:$PATH"; D=$(mktemp -d)
AS=""; if [ "$(id -u)" = 0 ]; then chown postgres "$D"; AS="setpriv --reuid=postgres --regid=postgres --clear-groups env PATH=$PATH"; fi
$AS initdb -D "$D/db" -U postgres -A trust -E UTF8 --locale=C.UTF-8 >/dev/null; $AS pg_ctl -D "$D/db" -o "-k $D -c listen_addresses=''" -l "$D/log" -w start >/dev/null
trap '$AS pg_ctl -D "$D/db" -m immediate stop >/dev/null; rm -rf "$D"' EXIT
P="psql -h $D -U postgres -q -v ON_ERROR_STOP=1 -f"; $P stubs.sql; $P ../supabase/schema.sql; $P rules.sql | grep -v '^ *$'

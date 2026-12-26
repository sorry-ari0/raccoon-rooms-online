# Raccoon Rooms online: notes for Jon

Everything needed to give the [GitHub copy of Raccoon Rooms](https://github.com/sorry-ari0/raccoon-rooms) other players, messages, and progress that follows a player between devices. Nothing here is switched on yet: no Supabase project exists. The game already contains the sign-in panel, the report button and the hooks for this; they stay hidden until `online.js` and a config are added.

**Status, 26 Dec 2026**

| Part | State |
| --- | --- |
| Database rules (`supabase/schema.sql`) | Written. 26 checks pass on a plain Postgres 16 (`test/rules.sh`) |
| Connecting code (`client/online.js`) | Written. 18 checks pass with two players in the real game (`test/players.py`), against a stand-in for Supabase |
| A real Supabase project | **Not created, so nothing has run against the real service.** First thing to verify |
| Sign-in panel, report button, refusal messages | Built into the game (in “Who’s online” and on a player’s card), tested against the stand-in |

## How it fits

The game already has all of this working on claude.ai, where the page provides three services: `room` (who is here), `user` (who am I) and `db` (saved documents). `client/online.js` provides the same three from Supabase, so `social.js` and `keep.js` run unchanged. The patch to the game is two script tags.

| The game does | Supabase gets |
| --- | --- |
| Shows up, changes outfit or place | Presence on the `lobby` channel, at most once every 6.5 s |
| Walks | A `move` broadcast on `place:<name>`, at most twice a second, only while moving |
| Hugs, high fives, tag | A `do` broadcast on the place channel |
| Sends a message | `rpc('say')`. The database cleans it, rate-limits it, logs it, and sends it to the lobby. Players cannot send to the lobby themselves |
| Waves at someone elsewhere | `rpc('wave')`, same idea |
| Saves the house | One row in `saves`, readable only by its owner |
| Opens the house to visitors | One row in `homes`, readable by signed-in players |

Players start as anonymous users, so presence and chat work with no sign-up. A guest's house stays on their device. Giving an email turns the guest into a member with the same id, and from then on the house is saved to the account.

## Set it up

1. Create a Supabase project. The free plan is enough to start. Check the cost shown before confirming.
2. SQL editor: run `supabase/schema.sql` once.
3. Authentication > Sign In / Providers: turn on **Anonymous sign-ins**. Turn on CAPTCHA (Turnstile) too, or anyone can fill the user table.
4. Authentication > URL Configuration: set the Site URL to `https://sorry-ari0.github.io/raccoon-rooms/`.
5. Realtime > Settings: turn **off** "Allow public access". Without this the channel rules are not enforced.
6. Database > Extensions: turn on `pg_cron`, then run the `cron.schedule` line at the bottom of the schema.
7. Add your blocked words: `insert into private.blocked_words values ('word'), ('other');` (lowercase).
8. In the game repo: copy `client/online.js` to `js/`, `client/vendor/supabase.js` to `vendor/`, and `client/online.config.example.js` to `online.config.js` with the project URL and the **publishable** key. Then `git apply client/game.patch`.
9. Open the site in two browsers and walk onto the street in both.

The publishable key is public by design. The secret key must never go in the game or this repo.

## Check on the real project first

These are the assumptions the stand-in could not prove:

- A private channel joins with an anonymous user's token (`online.js` calls `realtime.setAuth` before subscribing).
- `realtime.send(payload, event, topic, private)` takes its arguments in that order. The schema calls it positionally.
- The JWT of an anonymous user carries `is_anonymous: true`. `private.guest()` reads it, and treats a missing claim as a guest.
- Presence state arrives as one entry per user id (the channel sets `presence.key` to the user id).
- A banned player is refused on join. Bans take effect on the next connection or token refresh, not instantly.

## Free plan budget

Limits as of today: 200 connections at once, 100 messages a second, 2 million messages a month, 5 presence calls per client per 30 seconds, and the project pauses after a week without activity.

A message counts once when sent and once for every player who receives it. With *n* players moving in one place that is about 2n² a second:

| Players moving in one place | Messages a second |
| --- | --- |
| 2 | 8 (measured: 7.9) |
| 4 | 32 |
| 7 | 98, the free ceiling |

Standing still costs nothing. Two players moving nonstop use the monthly 2 million in about 69 hours. `MOVE`, `TRACK` and `POLL` at the top of `online.js` are the dials. The game shows at most 8 other raccoons per place (`MOST` in `social.js`); drop it to 6 on the free plan.

## Still to build

- **Email.** The sign-in panel sends a link by email (`ONLINE.account.keep` for a guest, `.signIn` on a second device). Supabase's built-in sender is for testing only, so set up SMTP before real players, and try the whole round trip: link in the email, back to the site, "Welcome back" offer.
- **A reason with a report.** The Report button sends the player's id with no text and mutes them locally.
- **Moderation.** There is no dashboard. To see reports with what was said: `select r.*, m.body, m.created_at from reports r join messages m on m.user_id = r.reported order by m.created_at desc;` To ban: `insert into bans (user_id, why) values ('…', '…');`
- **Open homes** refresh every 5 minutes by polling, to save messages.

## Rules a cheater runs into

All enforced in the database, and each one is in `test/rules.sql`: reading or writing another player's save, saving as a guest, oversized saves, writing chat without going through `say`, faking a message in the lobby, using an unknown channel, more than one message a second or 15 a minute, links, phone numbers, blocked words, acting while banned, and calling anything with the public key alone.

The game also filters chat on the receiving side, so text is checked twice. Everything received is shown as plain text.

## Run the tests

    ./test/rules.sh                                   # needs Postgres 16 installed
    python3 test/players.py ../raccoon-rooms-patched  # needs playwright and Chrome

## Files

| File | What it is |
| --- | --- |
| `supabase/schema.sql` | Tables, access rules, channel rules, `say`, `wave`, cleanup |
| `client/online.js` | The bridge between the game and Supabase |
| `client/game.patch` | The two script tags to add to the game's `index.html` |
| `client/online.config.example.js` | Where the project URL and public key go |
| `client/vendor/supabase.js` | supabase-js 2.121.0, MIT |
| `test/` | Rule checks, a Supabase stand-in for the browser, the two-player test |

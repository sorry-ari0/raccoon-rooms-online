/* Connects Raccoon Rooms to Supabase. Load it before js/main.js.
   The game asks a host for three things: room (who is here), user (who am I), db (saved houses).
   On claude.ai the page itself is the host. Here this file is. Without a config it does nothing,
   and if Supabase cannot be reached every answer is null, so the game plays on alone. */
(() => {
  const O = window.ONLINE; if (!O?.url || !O.key) return;
  const MOVE = 500, TRACK = 6500, POLL = 300000; // ms between: moves, lobby updates, looks at open homes. The free plan sets these: see README.
  const load = src => new Promise((ok, no) => { const s = document.createElement('script'); s.src = src; s.onload = ok; s.onerror = () => no(new Error('could not load ' + src)); document.head.append(s); });
  const same = (a, b) => JSON.stringify(a) === JSON.stringify(b), must = r => { if (r.error) throw r.error; return r.data; };
  let sb, me; const ready = (async () => {
    if (!window.supabase) await load(O.lib || './vendor/supabase.js'); sb = window.supabase.createClient(O.url, O.key);
    let { session } = must(await sb.auth.getSession()); if (!session) session = must(await sb.auth.signInAnonymously()).session; me = session.user; await sb.realtime.setAuth(session.access_token);
    sb.auth.onAuthStateChange((e, s) => { if (s?.user) me = s.user; }); return true;
  })().catch(e => { console.warn('online: playing alone,', e.message); return false; });

  // at most one call every `gap` ms, and the last one always goes out
  const paced = (gap, fn) => { let last = -1e9, t = 0; return () => { if (t) return; t = setTimeout(() => { t = 0; last = Date.now(); fn(); }, Math.max(0, last + gap - Date.now())); }; };
  const live = p => p === 'town' || p === 'under' || (typeof p === 'string' && /^(n:|[a-z]+$)/.test(p) && p !== 'home' && p !== 'boss');

  function room() {
    const peers = new Map(), mine = {}; let hear = null, joined = false, here = null, place = null, seen = null, did = null, moved = null, face = null;
    const tell = () => hear?.({ peers: [{ peer: me.id, kind: 'viewer', sameTab: true, presence: mine }, ...[...peers].map(([peer, p]) => ({ peer, kind: 'viewer', presence: p.state }))], left: [] });
    const lobby = sb.channel('lobby', { config: { private: true, presence: { key: me.id } } });
    lobby.on('presence', { event: 'sync' }, () => {
      const S = lobby.presenceState(); for (const id in S) { if (id === me.id) continue; const m = S[id].at(-1); let rac; try { rac = JSON.parse(m.rac); } catch { continue; } const p = peers.get(id) || { state: {}, t: 0 }; peers.set(id, p); Object.assign(p.state, { rac, foe: m.foe }); if (Date.now() - p.t > TRACK + 1500) p.state.in = m.in; } // the place channel knows sooner than the lobby where somebody is
      for (const id of peers.keys()) if (!S[id]) peers.delete(id); tell();
    });
    lobby.on('broadcast', { event: 'say' }, ({ payload: m }) => { const p = peers.get(m?.id); if (!p) return; p.state.say = [...(p.state.say || []), [m.n, m.t]].slice(-3); tell(); });
    lobby.on('broadcast', { event: 'do' }, ({ payload: m }) => { const p = peers.get(m?.id); if (!p || m.to !== me.id) return; p.state.do = { i: Date.now(), k: m.k, to: m.to }; tell(); });
    lobby.subscribe(s => { joined = s === 'SUBSCRIBED'; if (joined) { face = null; track(); } });
    const track = paced(TRACK, () => { const f = { rac: JSON.stringify(mine.rac), in: mine.in, foe: mine.foe }; if (!joined || !mine.rac || same(f, face)) return; face = f; lobby.track(f); });
    const send = (event, payload) => place?.on && place.ch.send({ type: 'broadcast', event, payload: { id: me.id, ...payload } });
    const move = paced(MOVE, () => { const m = { at: mine.at, act: mine.act }; if (same(m, moved)) return; moved = m; send('move', m); });
    function enter(p) {
      if (p === here) return; here = p; if (place) { send('bye', {}); sb.removeChannel(place.ch); place = null; } if (!live(p)) return;
      const c = place = { on: false, ch: sb.channel('place:' + p, { config: { private: true } }) }, at = (m, f) => { if (c !== place || !peers.has(m?.id)) return; const q = peers.get(m.id); q.t = Date.now(); f(q.state); tell(); };
      const hi = () => { moved = null; move(); };
      c.ch.on('broadcast', { event: 'move' }, ({ payload: m }) => at(m, s => { s.in = p; s.at = m.at; s.act = m.act; })).on('broadcast', { event: 'do' }, ({ payload: m }) => at(m, s => { s.do = { i: m.i, k: m.k, to: m.to }; }))
        .on('broadcast', { event: 'hi' }, ({ payload: m }) => { at(m, s => { s.in = p; }); hi(); }).on('broadcast', { event: 'bye' }, ({ payload: m }) => at(m, s => { s.in = 'home'; }))
        .subscribe(s => { c.on = s === 'SUBSCRIBED'; if (c.on && c === place) { send('hi', {}); hi(); } });
    }
    addEventListener('pagehide', () => send('bye', {}));
    return {
      async presence(p) {
        Object.assign(mine, p); enter(mine.in); track(); move();
        const says = Array.isArray(mine.say) ? mine.say : []; if (seen === null) seen = says.at(-1)?.[0] ?? 0; for (const [n, t] of says) if (n > seen) { seen = n; sb.rpc('say', { p_text: t }).then(r => r.error && dispatchEvent(new CustomEvent('online-refused', { detail: r.error.message }))); }
        const d = mine.do; if (d && d.i !== did) { did = d.i; if (peers.get(d.to)?.state.in === here && place) send('do', d); else if (d.k === 'wave') sb.rpc('wave', { p_to: d.to }).then(() => { }); }
      },
      onPeers(fn) { hear = fn; tell(); }
    };
  }

  /* The few document calls the game makes, mapped to two tables. */
  const TABLES = [[/^data\/users\/([^/]+)\/progress$/, 'saves'], [/^homes\/([^/]+)$/, 'homes']];
  const db = () => ({
    doc(path) {
      const [table, id] = TABLES.map(([re, t]) => [t, path.match(re)?.[1]]).find(x => x[1]) || []; if (!id) throw new Error('unknown document ' + path); const guest = () => { if (me.is_anonymous) throw new Error('guests keep their house on this device'); };
      return {
        async get() { guest(); const d = must(await sb.from(table).select('data').eq('user_id', id).maybeSingle()); return { exists: !!d, data: () => d?.data, metadata: {} }; },
        async set(data) { guest(); must(await sb.from(table).upsert({ user_id: id, data })); },
        async delete() { must(await sb.from(table).delete().eq('user_id', id)); }
      };
    },
    collection(name) {
      return { onSnapshot(ok, no) { let last = ''; const look = async () => { if (document.hidden) return; try { const rows = must(await sb.from(name).select('user_id,data').neq('user_id', me.id).order('updated_at', { ascending: false }).limit(6)), j = JSON.stringify(rows); if (j !== last) { last = j; ok({ docs: rows.map(r => ({ id: r.user_id, data: () => r.data })) }); } } catch (e) { no?.(e); } }; look(); const t = setInterval(look, POLL); return () => clearInterval(t); } };
    }
  });

  let one = null; window.__host = { use: async name => await ready ? name === 'room' ? one ||= room() : name === 'user' ? { id: async () => me.id } : name === 'db' ? db() : null : null };
  /* For the sign-in panel that is still to be built. Each resolves, or throws with a message to show. */
  const back = () => location.origin + location.pathname;
  O.account = {
    async state() { return await ready ? { guest: !!me.is_anonymous, email: me.email || null } : null; },
    async keep(email) { must(await sb.auth.updateUser({ email }, { emailRedirectTo: back() })); }, // a guest becomes a member and keeps everything
    async signIn(email) { must(await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: false, emailRedirectTo: back() } })); }, // on a second device
    async signOut() { must(await sb.auth.signOut()); location.reload(); }
  };
  O.report = async (id, why = '') => { must(await sb.from('reports').insert({ reported: id, why })); };
})();

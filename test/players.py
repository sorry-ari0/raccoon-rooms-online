"""Two players in the real game, joined through client/online.js and a stand-in for Supabase.
Usage: python3 test/players.py path/to/raccoon-rooms   (a copy with client/game.patch applied). Needs playwright and Chrome."""
import sys, os, functools, threading, http.server, shutil
from playwright.sync_api import sync_playwright
game = os.path.abspath(sys.argv[1]); here = os.path.dirname(os.path.abspath(__file__)); root = os.path.dirname(here)
shutil.copy(root + '/client/online.js', game + '/js/online.js')
class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
srv = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(H, directory=game)); threading.Thread(target=srv.serve_forever, daemon=True).start()
fake = open(here + '/fake-supabase.js').read(); bad = []
def check(what, ok, more=''): print('ok   ' if ok else 'WRONG', what, more); ok or bad.append(what)
with sync_playwright() as p:
    b = p.chromium.launch(channel='chrome', args=['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist']); c = b.new_context(viewport={'width': 390, 'height': 844}, has_touch=True, is_mobile=True)
    c.route('**/online.config.js', lambda r: r.fulfill(content_type='text/javascript', body="window.ONLINE={url:'https://x.supabase.co',key:'sb_publishable_x'};" + fake)); c.route('**/*google*/**', lambda r: r.abort())
    P = []
    for n in ('member-a', 'member-b'):
        g = c.new_page(); g.set_default_timeout(90000); g.on('pageerror', lambda e, n=n: check('no page errors', False, n + ' ' + str(e)[:200])); g.add_init_script(f"window.name='{n}';window.__hold=true"); g.goto(f'http://127.0.0.1:{srv.server_port}/index.html'); g.wait_for_function('window.__ok'); g.wait_for_timeout(600)
        g.evaluate("window.go=n=>{const R=__g.renderer.render;__g.renderer.render=()=>{};for(let i=0;i<n;i++)__g.advance(1/30);__g.renderer.render=R;__g.frame(.001)};0"); P.append(g)
    A, B = P; J = lambda g, s: g.evaluate(s)
    def both(n):
        for _ in range(n): J(A, 'go(6)'); J(B, 'go(6)'); A.wait_for_timeout(200)
    J(B, "__g.me.name='Biscuit';__g.me.dress();0"); both(30); check('each sees the other online', J(A, '__g.social.size') == 1 and J(B, '__g.social.size') == 1); check('private rooms stay private', J(A, '__g.social.guests.size') == 0)
    for g in P: J(g, "window.__at=0;__g.travel('town').then(()=>window.__at=1);0"); g.wait_for_function('window.__at===1')
    J(B, "__g.sim.run(__g.me,__g.sim.walk(__g.me,{x:1,z:3},{run:true}),'x',1);0"); both(24)
    d = J(A, "[...__g.social.guests.values()].map(a=>[a.name,a.pos.x,a.pos.z])[0]"); me = J(B, '[__g.me.pos.x,__g.me.pos.z]'); check('they meet on the street, in the right spot', bool(d) and abs(d[1] - me[0]) < .6 and abs(d[2] - me[1]) < .6, str(d))
    J(B, "__g.social.say('Hey neighbor');0"); both(4); check('messages arrive', J(A, "__g.social.log.some(m=>m.t==='Hey neighbor'&&m.who==='Biscuit')")); check('and are not doubled for the sender', J(B, "__g.social.log.length") == 1)
    J(A, "__g.social.send([...__g.social.people.keys()][0],'hug');0"); both(6); check('hugs arrive', 'hugged' in B.locator('#toast').inner_text(), B.locator('#toast').inner_text())
    # accounts and reports
    C = c.new_page(); C.set_default_timeout(90000); C.add_init_script("window.name='guest-c';window.__hold=true"); C.goto(f'http://127.0.0.1:{srv.server_port}/index.html'); C.wait_for_function('window.__ok'); C.wait_for_timeout(1200)
    C.evaluate("__g.sheets.people()"); C.get_by_text('Keep your house').wait_for(); C.locator('#acct-in').fill('nope'); C.get_by_role('button', name='Keep it').click(); check('a bad email is caught', 'look right' in C.locator('.acct .note').inner_text())
    C.locator('#acct-in').fill('taken@example.com'); C.get_by_role('button', name='Keep it').click(); C.wait_for_timeout(300); check('a taken email points to sign-in', 'already has a house' in C.locator('.acct .note').inner_text())
    C.locator('#acct-in').fill('new@example.com'); C.get_by_role('button', name='Keep it').click(); C.wait_for_timeout(300); check('a guest can keep their house', C.evaluate('__sb.kept') == 'new@example.com' and 'Check your email' in C.locator('.acct .note').inner_text())
    C.get_by_role('button', name='I already have a house').click(); C.wait_for_timeout(300); check('or sign in on a second device', C.evaluate('__sb.otp') == 'new@example.com'); C.close()
    J(A, "__g.sheets.people()"); A.get_by_text('Signed in as').wait_for(); check('a member sees their account', 'member-a@example.com' in A.locator('.acct').inner_text()); J(A, "document.querySelector('#sheet .rb').click()")
    J(A, "__g.select({rac:[...__g.social.guests.values()][0]})"); A.locator('#card').get_by_role('button', name='Report').click(); A.wait_for_timeout(300); both(2); check('reporting sends a report and mutes', J(A, "__sb.rows?.[0]?.[0]") == 'reports' and J(A, '__g.social.guests.size') == 0, A.locator('#toast').inner_text()); J(A, "__g.social.mute.clear();__g.social.keep()"); both(3)
    for g in P: J(g, 'Object.assign(__sb,{sent:0,got:0});0')
    t = 0
    for k in range(12):
        for g, s in ((A, 1), (B, -1)): J(g, f"__g.sim.run(__g.me,__g.sim.walk(__g.me,{{x:{(4 if k % 2 else -4)}*{s},z:2}},{{run:true}}),'x',1);0")
        both(5); t += 1
    secs = J(A, 'performance.now()') ; n = [J(g, '[__sb.sent,__sb.got]') for g in P]; both(0)
    for g in P: J(g, "window.__c=[__sb.sent+__sb.got,performance.now()];0")
    for k in range(20): J(A, f"__g.me.pos.x={k % 5};0"); J(B, f"__g.me.pos.x={-(k % 5)};0"); A.wait_for_timeout(500)
    r = sum(J(g, '(__sb.sent+__sb.got-__c[0])/((performance.now()-__c[1])/1000)') for g in P); check('two players moving nonstop stay near 8 messages a second', r < 9.5, f'{r:.1f}/s')
    for g in P: J(g, "window.__c=[__sb.sent+__sb.got,performance.now()];0")
    A.wait_for_timeout(5000); check('and standing still costs nothing', sum(J(g, '__sb.sent+__sb.got-__c[0]') for g in P) == 0)
    J(A, "window.__at=0;__g.travel('under',2).then(()=>window.__at=1);0"); A.wait_for_function('window.__at===1'); both(4); check('leaving the street shows at once', J(B, '__g.social.guests.size') == 0)
    J(A, "__g.keep.save();0"); A.wait_for_timeout(5500); check('the house is saved to the account', J(A, '!!__sb.store.saves?.[__sb.uid]?.items?.length'))
    check('no free-plan or access rule was broken', not J(A, '__sb.broken').__len__() and not J(B, '__sb.broken').__len__(), str(J(A, '__sb.broken') + J(B, '__sb.broken')))
    B.close(); both_ = [J(A, 'go(6)') or A.wait_for_timeout(200) for _ in range(5)]; check('closing the page removes the player', J(A, '__g.social.size') == 0); b.close()
print('all good' if not bad else f'{len(bad)} wrong'); sys.exit(bool(bad))

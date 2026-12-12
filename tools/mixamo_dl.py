#!/usr/bin/env python3
"""Claude-side downloader. Same rules as the app.
usage: mixamo_dl.py LIBRARY_DIR GAME "query" [--folder X] [--skin] [--inplace auto|on|off] [--limit N] [--pick "name1,name2"] [--list]
Reads LIBRARY_DIR/auth/mixamo_token.json, writes files + manifest.json into LIBRARY_DIR (commit/push separately)."""
import argparse, json, os, re, sys, time, urllib.parse, urllib.request
from datetime import datetime, timezone

B = 'https://www.mixamo.com/api/v1'
IP = ['walk', 'run', 'jog', 'sprint', 'strafe', 'crawl', 'sneak', 'swim', 'creep', 'march']

def cat(n):
    s = n.lower(); h = lambda w: any(x in s for x in w)
    if h(['death', 'dying', 'die', 'killed']): return 'death'
    if h(['hit', 'reaction', 'impact', 'stagger']): return 'hit'
    if h(['jump', 'fall', 'land', 'vault', 'roll', 'dodge']): return 'jump'
    if h(['shoot', 'fire', 'reload', 'aim', 'rifle', 'pistol', 'gun', 'grenade', 'throw']): return 'shooting'
    if h(['attack', 'slash', 'sword', 'punch', 'kick', 'block', 'stab', 'combo', 'strike', 'melee']): return 'melee'
    if h(['idle', 'stand', 'breath']): return 'idle'
    if h(['walk', 'run', 'jog', 'sprint', 'strafe', 'crawl', 'sneak', 'turn', 'crouch', 'swim']): return 'locomotion'
    if h(['dance', 'wave', 'cheer', 'talk', 'clap', 'salute', 'victory', 'laugh']): return 'emote'
    return 'other'

safe = lambda s: re.sub(r'_+', '_', re.sub(r'[^A-Za-z0-9\-]+', '_', s.strip()))

class M:
    def __init__(s, tok): s.h = {'Authorization': 'Bearer ' + tok, 'X-Api-Key': 'mixamo2', 'Accept': 'application/json', 'Content-Type': 'application/json'}
    def req(s, url, body=None, raw=False, auth=True):
        r = urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, headers=s.h if auth else {}, method='POST' if body is not None else 'GET')
        try:
            with urllib.request.urlopen(r, timeout=120) as f:
                d = f.read(); return (f.status, d if raw else (json.loads(d) if d else {}))
        except urllib.error.HTTPError as e:
            if e.code in (401, 403): sys.exit('SESSION_EXPIRED: open the app to refresh')
            return (e.code, {})
    def search(s, q, pages=5):
        out = []
        for p in range(1, pages + 1):
            _, j = s.req(f'{B}/products?page={p}&limit=96&order=&type=Motion&query={urllib.parse.quote(q)}')
            out += [(r['id'], r['name'], r.get('description', '')) for r in j.get('results', [])]
            if p >= j.get('pagination', {}).get('num_pages', 1): break
        return out
    def export(s, aid, name, cid, skin, want_ip):
        _, p = s.req(f'{B}/products/{aid}?similar=0&character_id={cid}')
        d = p.get('details', {}); g = dict(d.get('gms_hash') or {})
        g['params'] = ','.join(str(x[1]) if isinstance(x, list) and len(x) > 1 else str(x) for x in g.get('params', []))
        ip = bool(d.get('supports_inplace')) and want_ip
        if d.get('supports_inplace'): g['inplace'] = ip
        st, _ = s.req(f'{B}/animations/export', {'character_id': cid, 'gms_hash': [g], 'preferences': {'format': 'fbx7', 'skin': 'true' if skin else 'false', 'fps': '30', 'reducekf': '0'}, 'product_name': name, 'type': 'Motion'})
        if st >= 400: raise RuntimeError(f'export {st}')
        t0 = time.time()
        while time.time() - t0 < 120:
            time.sleep(1.5)
            st, j = s.req(f'{B}/characters/{cid}/monitor')
            if j.get('status') == 'completed':
                _, data = s.req(j['job_result'], raw=True, auth=False); return data, ip
            if j.get('status') == 'failed': raise RuntimeError('mixamo failed')
        raise RuntimeError('timeout')

def main():
    a = argparse.ArgumentParser(); a.add_argument('lib'); a.add_argument('game'); a.add_argument('query')
    a.add_argument('--folder'); a.add_argument('--skin', action='store_true'); a.add_argument('--inplace', default='auto')
    a.add_argument('--limit', type=int, default=0); a.add_argument('--pick'); a.add_argument('--list', action='store_true')
    a.add_argument('--character', action='store_true')
    o = a.parse_args()
    auth = json.load(open(os.path.join(o.lib, 'auth/mixamo_token.json')))
    m = M(auth['token']); cid, cname = auth['character_id'], auth['character_name']
    items = m.search(o.query)
    if o.pick:
        want = [x.strip().lower() for x in o.pick.split(',')]
        items = [i for i in items if i[1].lower() in want]
    if o.limit: items = items[:o.limit]
    if o.list:
        for i in items: print(f'{i[1]} | {cat(i[1])} | {i[2]}')
        return
    mp = os.path.join(o.lib, 'manifest.json')
    man = json.load(open(mp)) if os.path.exists(mp) else {'files': {}}
    files = man.setdefault('files', {}); g = safe(o.game)
    for aid, name, desc in items:
        c = 'character' if o.character else (safe(o.folder) if o.folder else cat(name))
        skin = o.skin or o.character
        key = f"{g}|{cid}|{aid}|{'s' if skin else 'n'}"
        if any(v.get('key') == key for v in files.values()): print('skip', name); continue
        n = str(len([k for k in files if k.startswith(f'{g}/{c}/')]) + 1).zfill(3)
        rel = f'{g}/character/{safe(cname)}.fbx' if o.character else f'{g}/{c}/{n}_{safe(desc or name)}.fbx'
        want = False if o.character else (o.inplace == 'on' or (o.inplace == 'auto' and any(w in name.lower() for w in IP)))
        data = None
        for attempt in range(2):
            try:
                data, ip = m.export(aid, name, cid, skin, want)
                if not data.startswith(b'Kaydara FBX Binary') or len(data) < 10000:
                    raise RuntimeError('invalid fbx')
                break
            except RuntimeError as e:
                print('retry' if attempt == 0 else 'FAIL', name, e); data = None; time.sleep(3)
        if data is None: continue
        path = os.path.join(o.lib, rel); os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, 'wb').write(data)
        files[rel] = {'key': key, 'name': name, 'mixamo_id': aid, 'character': cname, 'character_id': cid, 'skin': skin,
                      'in_place': ip, 'fps': 30, 'format': 'fbx7', 'keyframe_reduction': False, 'category': c,
                      'date': datetime.now(timezone.utc).isoformat()}
        json.dump(man, open(mp, 'w'), indent=2, ensure_ascii=False)
        print('OK', rel); time.sleep(1.2)

if __name__ == '__main__': main()

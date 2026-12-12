#!/usr/bin/env python3
"""Fetch OpenGameArt entries into the library with license/source records.
usage: oga_fetch.py LIBRARY_DIR CATEGORY slug [slug...]   (only CC0 / CC-BY / OGA-BY accepted)"""
import sys, os, re, json, zipfile, io, urllib.request, html

lib, cat, slugs = sys.argv[1], sys.argv[2], sys.argv[3:]
OK = ('CC0', 'CC-BY 3.0', 'CC-BY 4.0', 'OGA-BY 3.0')
SKIP_EXT = ('.blend', '.blend1', '.psd', '.xcf', '.kra', '.max', '.ma', '.mb', '.c4d', '.3ds', '.dae', '.obj', '.mtl', '.stl')

def get(u, t=300):
    return urllib.request.urlopen(urllib.request.Request(u, headers={'User-Agent': 'Mozilla/5.0'}), timeout=t).read()

for slug in slugs:
    try:
        page = get(f'https://opengameart.org/content/{slug}').decode('utf8', 'ignore')
    except Exception as e:
        print('PAGEFAIL', slug, e); continue
    lic = sorted(set(re.findall(r'(CC0|CC-BY-SA [0-9.]+|CC-BY [0-9.]+|OGA-BY [0-9.]+|GPL [0-9.]+|LGPL [0-9.]+)', page)))
    if not any(l in OK for l in lic):
        print('SKIP-LICENSE', slug, lic); continue
    title = html.unescape((re.search(r'<title>(.*?)\|', page) or re.search(r'<title>(.*?)</title>', page)).group(1)).strip()
    author = re.search(r'field-name-author-submitter.*?<a href="/users/[^"]+">([^<]+)</a>', page, re.S)
    files = sorted(set(re.findall(r'https://opengameart.org/sites/default/files/[^"\s]+\.(?:zip|png|ogg|wav|mp3|glb|gltf|fbx|flac)', page)))
    files = [f for f in files if '/styles/' not in f and 'preview' not in f.lower()]
    out = os.path.join(lib, '_packs', cat, slug); os.makedirs(out, exist_ok=True); n = 0
    for f in files:
        try:
            b = get(f)
        except Exception as e:
            print('  fail', f, e); continue
        name = urllib.request.unquote(f.rsplit('/', 1)[1])
        if name.lower().endswith('.zip'):
            try:
                z = zipfile.ZipFile(io.BytesIO(b))
            except Exception:
                continue
            for m in z.infolist():
                if m.is_dir() or m.filename.lower().endswith(SKIP_EXT) or '__MACOSX' in m.filename: continue
                if m.file_size > 40_000_000: continue
                t = os.path.join(out, m.filename); os.makedirs(os.path.dirname(t), exist_ok=True)
                open(t, 'wb').write(z.read(m)); n += 1
        else:
            open(os.path.join(out, name), 'wb').write(b); n += 1
    json.dump({'title': title, 'author': author.group(1) if author else '', 'licenses': lic,
               'attribution_required': not any(l == 'CC0' for l in lic),
               'url': f'https://opengameart.org/content/{slug}'}, open(os.path.join(out, 'SOURCE.json'), 'w'), indent=2)
    print('OK', cat, slug, lic, n, 'files')

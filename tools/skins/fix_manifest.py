import json
import os
import random
import sys

import xxhash

MOD = r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT'
INFO = os.path.join(MOD, 'mod_info', 'MAPEGRH7Z', 'info.json')


def h64(path):
    return xxhash.xxh64(open(path, 'rb').read()).hexdigest()


info = json.load(open(INFO, encoding='utf-8'))
man = {p.replace('\\', '/'): h for p, h in info['hashes']}
files = []
for dp, dn, fn in os.walk(MOD):
    dn[:] = [d for d in dn if d != '.git']
    for f in fn:
        rel = os.path.relpath(os.path.join(dp, f), MOD).replace('\\', '/')
        if rel.startswith('mod_info/'):
            continue
        files.append(rel)
print('manifest', len(man), 'files', len(files))
missing = sorted(set(files) - set(man))
extra = sorted(set(man) - set(files))
print('not in manifest:', len(missing))
for m in missing[:30]:
    print('  +', m)
print('in manifest but no file:', len(extra))
for m in extra[:20]:
    print('  -', m)

bad = 0
for p, h in random.sample(list(man.items()), min(10, len(man))):
    fp = os.path.join(MOD, p.replace('/', os.sep))
    got = h64(fp)
    if got != h:
        bad += 1
        print('MISMATCH', p, got, h)
print('sample mismatches', bad)

if '--write' in sys.argv:
    out = []
    for rel in sorted(files):
        out.append([rel, h64(os.path.join(MOD, rel.replace('/', os.sep)))])
    info['hashes'] = out
    with open(INFO, 'w', encoding='utf-8') as f:
        json.dump(info, f, indent=4)
    print('wrote', len(out), 'hashes')

import json
import os
import re
import sys
import glob

import dae_lib as D

MOD = r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT'
SKINS = os.path.join(MOD, 'vehicles', 'common', 'driverArms', 'skins')
lua = open(os.path.join(MOD, 'lua', 'ge', 'driverArms', '29_skins.lua'), encoding='utf-8').read()
ids = re.findall(r"\{ id = '([a-z0-9]+)'", lua)
print('skin ids in Lua:', len(ids))
folders = sorted(d for d in os.listdir(SKINS) if os.path.isdir(os.path.join(SKINS, d)))
print('skin folders:', len(folders))
assert sorted(ids) == folders, (set(ids) ^ set(folders))

weapons = re.findall(r"id = '([a-z0-9]+)', name = '([^']+)', mesh = '([a-z0-9_]+)'",
                     open(os.path.join(MOD, 'lua', 'ge', 'driverArms', '34_pistol.lua'), encoding='utf-8').read())
print('weapons:', len(weapons), [w[0] for w in weapons])

errs = []
for key in folders:
    d = os.path.join(SKINS, key)
    dae = os.path.join(d, key + '.dae')
    js = os.path.join(d, key + '.json')
    mats = os.path.join(d, key + '.materials.json')
    for p in (dae, js, mats):
        if not os.path.isfile(p):
            errs.append('missing ' + p)
    if not os.path.isfile(dae):
        continue
    meta = json.load(open(js, encoding='utf-8'))
    m = json.load(open(mats, encoding='utf-8'))
    if meta['character'] != key:
        errs.append(key + ' meta character mismatch')
    if meta.get('meshPrefix') != key + '_':
        errs.append(key + ' meta meshPrefix')
    doc = D.Doc(dae)
    txt = open(dae, encoding='utf-8').read()
    for m_ in re.finditer(r'<(float_array|Name_array|IDREF_array) id="([^"]+)" count="(\d+)">([^<]*)</\1>', txt):
        actual = len(m_.group(4).split())
        if actual != int(m_.group(3)):
            errs.append(key + ' bad array count ' + m_.group(2) + ': ' + m_.group(3) + ' != ' + str(actual))
    for m_ in re.finditer(r'<geometry id="([^"]+)-mesh"[^>]*>(.*?)</geometry>', txt, re.S):
        ps = re.findall(r'<p>([^<]*)</p>', m_.group(2))
        if len(ps) != len(set(ps)):
            errs.append(key + ' duplicate triangle primitives in ' + m_.group(1))
        if m_.group(1).startswith(key + '_dars_skin'):
            if '-uv-a' not in m_.group(2) or '-nrm-a' not in m_.group(2):
                errs.append(key + ' mesh missing uv/normal: ' + m_.group(1))
    for want in ('dars_skin', 'dars_skin_head', 'dars_skin_hands', 'dars_skin_feet', 'dars_gun_body', 'dars_gear_helmet'):
        if key + '_' + want + '-mesh' not in doc.geometries:
            errs.append(key + ' missing mesh ' + want)
    for mesh in meta.get('meshes', {}):
        if mesh + '-mesh' not in doc.geometries:
            errs.append(key + ' meta lists missing mesh ' + mesh)
    for wid, name, mesh in weapons:
        for part in ('body', 'slide', 'trigger', 'lever', 'mag'):
            gid = key + '_' + mesh + '_' + part + '-mesh'
            if gid not in doc.geometries:
                errs.append(key + ' missing weapon mesh ' + gid)
        if key + '_' + mesh + '_body-mesh' in doc.geometries:
            geom = doc.geometries[key + '_' + mesh + '_body-mesh']
            pos = geom.sources[geom.vertex_pos_source].reshape(-1, 3)
            # should be around the right hand of THIS character, not at the origin
            if not (-1.0 < pos[:, 0].min() < 0.0 and 0.9 < pos[:, 2].min() < 1.7):
                errs.append(key + ' weapon ' + wid + ' body not at the hand rest: ' + str(pos.min(0)))
    textured = 0
    for name, info in m.items():
        bcm = info.get('Stages', [{}])[0].get('baseColorMap')
        if bcm:
            textured += 1
            p = MOD + bcm.replace('/', os.sep)
            if not os.path.isfile(p):
                errs.append(key + ' missing texture ' + bcm)
    if key not in ('ybot', 'xbot') and textured <= 3:
        errs.append(key + ' has no skin textures')
    # bone references all present?
    nodes = set(doc.node_by_id)
    for cid, sk in doc.skins.items():
        if not cid.startswith(key + '_dars_skin'):
            continue
        for jn in sk.joint_names:
            if jn not in nodes and jn != 'dars_pose_clock':
                errs.append(key + ' ' + cid + ' references missing bone ' + jn)
    for mesh, tris in meta['meshes'].items():
        if mesh + '-mesh' not in doc.geometries:
            errs.append(key + ' meta mesh missing ' + mesh)

for fp in ('walker_skin/skin.dae', 'walker_skin/racer.dae'):
    doc = D.Doc(os.path.join(MOD, 'vehicles', 'common', 'driverArms', fp))
    txt = open(os.path.join(MOD, 'vehicles', 'common', 'driverArms', fp), encoding='utf-8').read()
    for m_ in re.finditer(r'<(float_array|Name_array|IDREF_array) id="([^"]+)" count="(\d+)">([^<]*)</\1>', txt):
        actual = len(m_.group(4).split())
        if actual != int(m_.group(3)):
            errs.append(fp + ' bad array count ' + m_.group(2) + ': ' + m_.group(3) + ' != ' + str(actual))
    for wid, name, mesh in weapons:
        for part in ('body', 'slide', 'trigger', 'lever', 'mag'):
            gid = mesh + '_' + part + '-mesh'
            if gid not in doc.geometries:
                errs.append(fp + ' missing weapon mesh ' + gid)
    # orientation check vs the mod's own pistol: body in the gun frame (relative to DarsGunBody rest): z top negative
    rg = doc.node_by_id['DarsGunBody'].world[:3, 3]
    for wid, name, mesh in weapons:
        geom = doc.geometries[mesh + '_body-mesh']
        pos = geom.sources[geom.vertex_pos_source].reshape(-1, 3) - rg
        # Y range must be forward-dominant (muzzle > 0), Z must have the body below (grip) positive
        need_y = 0.10 if wid in ('pistol', 'micro') else 0.15
        if not (pos[:, 1].max() > need_y and pos[:, 2].max() > 0.08 and pos[:, 2].min() < -0.02):
            errs.append(fp + ' weapon ' + wid + ' body orientation wrong: ' + str(pos.min(0)) + str(pos.max(0)))

for p in ('vehicles/unicycle/driverArms_walker.jbeam', 'driverArms_data/pistol.json', 'driverArms_data/walker/skin.json'):
    try:
        json.load(open(os.path.join(MOD, p), encoding='utf-8'))
    except Exception as e:
        errs.append('json ' + p + ': ' + str(e))

if errs:
    print('ERRORS', len(errs))
    for e in errs[:60]:
        print(' ', e)
    sys.exit(1)
print('ALL OK')

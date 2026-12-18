"""Inject the procedural weapon meshes into a DARS character DAE.

The weapon part meshes are in each DarsGun* bone's LOCAL frame (weapons_v2.py: Blender authoring -> gun frame
x right, y forward, z down -> inverse of the part's hold frame from pistol.json). The mod's own pistol is stored
the other way round: in the character's rest-world (bind) space around the right hand, with
IBM = translate(-DarsGun rest position). We do exactly the same: the bind vertices are R_g + local, and the
controller's inverse bind matrix is translate(-R_g), where R_g is the DarsGunBody rest position of THIS DAE.
That way the engine's skinning (whether it uses our IBM or derives the inverse bind from the node's rest) gives
   T_bone * IBM * v_bind = (T_gun * P_part) * (R_g + local - R_g) = T_gun * P_part * local = T_gun * v_gun.
"""
import copy
import json
import os
import re
import sys
import xml.etree.ElementTree as ET

import numpy as np

NS = '{http://www.collada.org/2005/11/COLLADASchema}'
ET.register_namespace('', NS[1:-1])
HERE = os.path.dirname(os.path.abspath(__file__))
WEAPONS_JSON = os.path.join(HERE, 'weapon_models', 'weapons_local.json')

BONE = {'body': 'DarsGunBody', 'slide': 'DarsGunSlide', 'trigger': 'DarsGunTrigger', 'lever': 'DarsGunLever', 'mag': 'DarsGunMag'}
MATS = {'metal': 'dars_weapon_metal', 'polymer': 'dars_weapon_polymer', 'wood': 'dars_weapon_wood'}
WM_JSON = os.path.join(HERE, 'weapon_models', 'weapon_materials.json')
WM_TEXDIR = os.path.join(HERE, 'weapon_models', 'textures')


def load_weapon_materials():
    if os.path.isfile(WM_JSON):
        with open(WM_JSON, encoding='utf-8') as f:
            return json.load(f)
    return {}


def mat_name(key, wm=None):
    if wm and key in wm:
        return wm[key].get('name', 'dars_weapon_' + key)
    return MATS.get(key, 'dars_weapon_' + key)


def install_weapon_textures(folder):
    import shutil
    os.makedirs(folder, exist_ok=True)
    if not os.path.isdir(WM_TEXDIR):
        return
    for fn in os.listdir(WM_TEXDIR):
        src = os.path.join(WM_TEXDIR, fn)
        dst = os.path.join(folder, fn)
        if os.path.isfile(src):
            same = os.path.isfile(dst) and open(src, 'rb').read() == open(dst, 'rb').read()
            if not same:
                shutil.copy2(src, dst)


def e(tag, **attrs):
    return ET.Element(NS + tag, {k: str(v) for k, v in attrs.items() if v is not None})


def add(p, tag, **attrs):
    c = e(tag, **attrs)
    p.append(c)
    return c


def ftext(a):
    return ' '.join('%.6f' % v for v in np.asarray(a).ravel())


def make_textures(folder):
    from PIL import Image, ImageDraw
    import random
    random.seed(7)
    os.makedirs(folder, exist_ok=True)
    n = 256
    im = Image.new('RGB', (n, n), (58, 61, 66))
    d = ImageDraw.Draw(im)
    for y in range(n):
        c = 46 + int(22 * random.random())
        d.line([(0, y), (n, y)], fill=(c, c + 2, c + 5))
    for _ in range(180):
        x = random.randrange(n); y = random.randrange(n); ln = random.randrange(4, 40)
        c = random.randrange(80, 130)
        d.line([(x, y), (min(n, x + ln), y + random.choice([-1, 0, 1]))], fill=(c, c, c + 3))
    im.save(os.path.join(folder, 'weapon_metal.color.png'), optimize=True)
    im = Image.new('RGB', (n, n), (26, 27, 29))
    d = ImageDraw.Draw(im)
    for _ in range(3200):
        x = random.randrange(n); y = random.randrange(n)
        c = random.randrange(20, 46)
        d.point((x, y), fill=(c, c, c + 2))
    im.save(os.path.join(folder, 'weapon_polymer.color.png'), optimize=True)
    im = Image.new('RGB', (n, n), (104, 64, 35))
    d = ImageDraw.Draw(im)
    for y in range(n):
        base = 88 + int(28 * random.random())
        d.line([(0, y), (n, y)], fill=(base + 16, int(base * 0.62), int(base * 0.32)))
    for _ in range(120):
        x0 = random.randrange(-n, n); y0 = random.randrange(n)
        pts = []
        for k in range(0, n, 8):
            pts.append((x0 + k, y0 + int(10 * np.sin(k / 40.0 + random.random()))))
        d.line(pts, fill=(70 + random.randrange(30), 42 + random.randrange(18), 20 + random.randrange(10)), width=random.choice([1, 1, 2]))
    im.save(os.path.join(folder, 'weapon_wood.color.png'), optimize=True)


def material_entry(name, tex, rough, metal):
    return {'name': name, 'mapTo': name, 'class': 'Material', 'version': 1.5,
            'materialTag0': 'beamng', 'materialTag1': 'vehicle',
            'Stages': [{'baseColorMap': tex, 'baseColorFactor': [1, 1, 1, 1], 'roughnessFactor': rough, 'metallicFactor': metal}, {}, {}, {}]}


def write_materials(mats_path, texture_url):
    with open(mats_path, encoding='utf-8') as f:
        d = json.load(f)
    wm = load_weapon_materials()
    addm = {}
    if wm:
        for key, info in wm.items():
            name = info.get('name', 'dars_weapon_' + key)
            stage = {}
            if info.get('texture'):
                stage['baseColorMap'] = texture_url + info['texture']
                stage['baseColorFactor'] = [1, 1, 1, 1]
            else:
                c = info.get('color') or [0.5, 0.5, 0.5, 1.0]
                stage['baseColorFactor'] = [c[0], c[1], c[2], 1.0]
            stage['roughnessFactor'] = info.get('roughness', 0.45)
            stage['metallicFactor'] = info.get('metallic', 0.55)
            addm[name] = {'name': name, 'mapTo': name, 'class': 'Material', 'version': 1.5,
                          'materialTag0': 'beamng', 'materialTag1': 'vehicle',
                          'Stages': [stage, {}, {}, {}]}
    else:
        addm = {
            'dars_weapon_metal': material_entry('dars_weapon_metal', texture_url + 'weapon_metal.color.png', 0.42, 0.85),
            'dars_weapon_polymer': material_entry('dars_weapon_polymer', texture_url + 'weapon_polymer.color.png', 0.72, 0.05),
            'dars_weapon_wood': material_entry('dars_weapon_wood', texture_url + 'weapon_wood.color.png', 0.62, 0.0),
        }
    changed = False
    for k, v in addm.items():
        if d.get(k) != v:
            d[k] = v
            changed = True
    if changed:
        with open(mats_path, 'w', encoding='utf-8') as f:
            json.dump(d, f, indent=1)


def ensure_material_defs(root, mat_names=None):
    effects = root.find(NS + 'library_effects')
    materials = root.find(NS + 'library_materials')
    if effects is None or materials is None:
        return
    have = {m.attrib['id'] for m in materials}
    names = mat_names if mat_names is not None else list(MATS.values())
    for name in names:
        if name in have:
            continue
        ef = add(effects, 'effect', id=name + '-fx')
        p = add(ef, 'profile_COMMON')
        te = add(p, 'technique', sid='common')
        lam = add(te, 'lambert')
        dif = add(lam, 'diffuse')
        add(dif, 'color').text = '0.8 0.8 0.8 1'
        m = add(materials, 'material', id=name, name=name)
        add(m, 'instance_effect', url='#' + name + '-fx')


def node_world_pos(scene, want):
    """World translation of node `want` in the visual scene (these DAEs have translation-only matrices)."""
    def trans(n):
        mx = n.find(NS + 'matrix')
        if mx is None:
            return np.zeros(3)
        v = np.array([float(x) for x in mx.text.split()])
        return v[3:12:4]  # row-major flat: translation at 3, 7, 11

    found = [None]

    def rec(n, base):
        wp = base + trans(n)
        if n.attrib.get('id') == want:
            found[0] = wp
            return True
        for c in n.findall(NS + 'node'):
            if rec(c, wp):
                return True
        return False

    for r in scene.findall(NS + 'node'):
        if rec(r, np.zeros(3)):
            break
    return found[0]


def all_node_world(scene):
    def trans(n):
        mx = n.find(NS + 'matrix')
        if mx is None:
            return np.zeros(3)
        v = np.array([float(x) for x in mx.text.split()])
        return v[3:12:4]

    out = {}

    def rec(n, base):
        wp = base + trans(n)
        if n.attrib.get('id'):
            out[n.attrib['id']] = wp
        for c in n.findall(NS + 'node'):
            rec(c, wp)

    for r in scene.findall(NS + 'node'):
        rec(r, np.zeros(3))
    return out


def canonical_joint_order(ctrls):
    """The full joint list of this file: the Name_array of the controller that lists the most joints
    (the mod's files list ALL skeleton joints in every controller, in the template's fixed order)."""
    best = []
    for c in ctrls:
        sk = c.find(NS + 'skin')
        if sk is None:
            continue
        for src in sk.findall(NS + 'source'):
            for el in src:
                if el.tag == NS + 'Name_array':
                    names = (el.text or '').split()
                    if len(names) > len(best):
                        best = names
    return best


def inject(path, mats_path=None, tex_url='/vehicles/common/driverArms/pistol/', prefix=''):
    with open(WEAPONS_JSON, encoding='utf-8') as f:
        weapons = json.load(f)
    tree = ET.parse(path)
    root = tree.getroot()
    geoms = root.find(NS + 'library_geometries')
    ctrls = root.find(NS + 'library_controllers')
    scene = root.find(NS + 'library_visual_scenes/' + NS + 'visual_scene')
    wm = load_weapon_materials()
    used_names = []
    for w_ in weapons.values():
        for part_ in w_['parts'].values():
            for mat_, tri_ in part_['tris']:
                nm_ = mat_name(mat_, wm)
                if nm_ not in used_names:
                    used_names.append(nm_)
    ensure_material_defs(root, used_names)
    nw = all_node_world(scene)
    # DarsGun rest position in THIS file
    rg = nw.get('DarsGunBody')
    if rg is None:
        raise RuntimeError('no DarsGunBody node in ' + path)
    # full canonical joint list (as the mod's own controllers have it) and an IBM for every joint
    joints = canonical_joint_order(ctrls)
    if 'DarsGunBody' not in joints:
        raise RuntimeError('canonical joint list has no DarsGunBody in ' + path)
    jidx = {nm: i for i, nm in enumerate(joints)}
    binds_all = []
    for nm in joints:
        ibm = np.eye(4)
        wp = nw.get(nm)
        if wp is None:
            raise RuntimeError('joint %r is not a node in %s' % (nm, path))
        ibm[:3, 3] = -np.array(wp)
        binds_all.append(ibm)
    print('  DarsGun rest', np.round(rg, 5), 'prefix', repr(prefix), 'joints', len(joints))
    # drop any previous injection for these weapon ids (re-injection safe)
    wids = list(weapons.keys())
    pat = re.compile('^' + re.escape(prefix) + r'dars_gun_(?:' + '|'.join(map(re.escape, wids)) + r')_')
    for g in list(geoms):
        if pat.match(g.attrib.get('id', '')):
            geoms.remove(g)
    for c in list(ctrls):
        if pat.match(c.attrib.get('id', '')):
            ctrls.remove(c)
    for n in list(scene.findall(NS + 'node')):
        if pat.match(n.attrib.get('id', '')):
            scene.remove(n)
    for wid, w in weapons.items():
        for pname, part in w['parts'].items():
            mesh = prefix + 'dars_gun_%s_%s' % (wid, pname)
            gid = mesh + '-mesh'
            pos = np.array(part['pos'], dtype=np.float64).reshape(-1, 3) + rg
            nrm = np.array(part['nrm'], dtype=np.float64).reshape(-1, 3)
            uv = np.array(part['uv'], dtype=np.float64).reshape(-1, 2)
            tris = part['tris']
            g = add(geoms, 'geometry', id=gid, name=mesh)
            me = add(g, 'mesh')
            for sid, arr, stride, params in ((mesh + '-pos', pos, 3, [('X', 'float'), ('Y', 'float'), ('Z', 'float')]),
                                             (mesh + '-nrm', nrm, 3, [('X', 'float'), ('Y', 'float'), ('Z', 'float')]),
                                             (mesh + '-uv', uv, 2, [('S', 'float'), ('T', 'float')])):
                arr = np.asarray(arr, dtype=np.float64).ravel()
                s = add(me, 'source', id=sid)
                fa = add(s, 'float_array', id=sid + '-a', count=arr.size)
                fa.text = ftext(arr)
                tc = add(s, 'technique_common')
                acc = add(tc, 'accessor', source='#' + sid + '-a', count=arr.size // stride, stride=stride)
                for nm, tp in params:
                    add(acc, 'param', name=nm, type=tp)
            vtx = add(me, 'vertices', id=mesh + '-vtx')
            add(vtx, 'input', semantic='POSITION', source='#' + mesh + '-pos')
            by_mat = {}
            for mat, tri in tris:
                by_mat.setdefault(mat, []).append(tri)
            syms = []
            for mat, tl in by_mat.items():
                sym = 'm%d' % len(syms)
                syms.append((sym, mat_name(mat, wm)))
                tr = add(me, 'triangles', material=sym, count=len(tl))
                add(tr, 'input', semantic='VERTEX', source='#' + mesh + '-vtx', offset='0')
                add(tr, 'input', semantic='NORMAL', source='#' + mesh + '-nrm', offset='0')
                add(tr, 'input', semantic='TEXCOORD', source='#' + mesh + '-uv', offset='0', set='0')
                add(tr, 'p').text = ' '.join(str(x) for t in tl for x in t)
            cid = mesh + '-skin'
            ctrl = add(ctrls, 'controller', id=cid, name=cid)
            skin = add(ctrl, 'skin', source='#' + gid)
            add(skin, 'bind_shape_matrix').text = ftext(np.eye(4))
            js = add(skin, 'source', id=mesh + '-joints')
            na = add(js, 'Name_array', id=mesh + '-joints-a', count=len(joints))
            na.text = ' '.join(joints)
            tc = add(js, 'technique_common')
            acc = add(tc, 'accessor', source='#' + mesh + '-joints-a', count=len(joints), stride=1)
            add(acc, 'param', name='JOINT', type='name')
            bs = add(skin, 'source', id=mesh + '-binds')
            fa = add(bs, 'float_array', id=mesh + '-binds-a', count=16 * len(joints))
            fa.text = ftext(np.array(binds_all))
            tc = add(bs, 'technique_common')
            acc = add(tc, 'accessor', source='#' + mesh + '-binds-a', count=len(joints), stride=16)
            add(acc, 'param', name='TRANSFORM', type='float4x4')
            ws = add(skin, 'source', id=mesh + '-w')
            fa = add(ws, 'float_array', id=mesh + '-w-a', count=len(pos))
            fa.text = ' '.join('1.000000' for _ in range(len(pos)))
            tc = add(ws, 'technique_common')
            acc = add(tc, 'accessor', source='#' + mesh + '-w-a', count=len(pos), stride=1)
            add(acc, 'param', name='WEIGHT', type='float')
            jn = add(skin, 'joints')
            add(jn, 'input', semantic='JOINT', source='#' + mesh + '-joints')
            add(jn, 'input', semantic='INV_BIND_MATRIX', source='#' + mesh + '-binds')
            vw = add(skin, 'vertex_weights', count=len(pos))
            add(vw, 'input', semantic='JOINT', source='#' + mesh + '-joints', offset='0')
            add(vw, 'input', semantic='WEIGHT', source='#' + mesh + '-w', offset='1')
            bi = jidx[BONE[pname]]
            add(vw, 'vcount').text = ' '.join('1' for _ in range(len(pos)))
            add(vw, 'v').text = ' '.join('%d %d' % (bi, i) for i in range(len(pos)))
            node = add(scene, 'node', id=mesh, name=mesh)
            ic = add(node, 'instance_controller', url='#' + cid)
            add(ic, 'skeleton').text = '#Hips'
            bm = add(ic, 'bind_material')
            tcm = add(bm, 'technique_common')
            for sym, matname in syms:
                add(tcm, 'instance_material', symbol=sym, target='#' + matname)
    ET.indent(root, space=' ')
    tree.write(path, encoding='utf-8', xml_declaration=True)
    if mats_path:
        write_materials(mats_path, tex_url)


if __name__ == '__main__':
    args = sys.argv[1:]
    prefix = ''
    if '--prefix' in args:
        i = args.index('--prefix'); prefix = args[i + 1]; del args[i:i + 2]
    if args:
        for p in args:
            for pair in p.split('|'):
                pass
    base = r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT\vehicles\common\driverArms'
    if os.path.isdir(WM_TEXDIR):
        install_weapon_textures(os.path.join(base, 'pistol'))
    else:
        make_textures(os.path.join(base, 'pistol'))
    mats = os.path.join(base, 'pistol', 'main.materials.json')
    files = args or [os.path.join(base, 'walker_skin', f) for f in ('skin.dae', 'racer.dae')]
    for fp in files:
        print('inject', fp)
        inject(fp, mats, prefix=prefix)

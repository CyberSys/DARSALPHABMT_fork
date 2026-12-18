"""Bake a Mixamo character DAE into a DARS-compatible skinned character.

Run:
  uv run --with numpy --with pillow python bake_skin.py <src.dae> <key> <outdir> [--max-tex 1024]
"""
import os
import sys
import copy
import shutil
import re
import xml.etree.ElementTree as ET

import numpy as np

import dae_lib as D

NS = D.NS
ET.register_namespace('', NS[1:-1])

TEMPLATE = r"R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT\vehicles\common\driverArms\walker_skin\skin.dae"

# Mixamo: cm, Y-up -> DARS: m, Z-up
M = np.array([[0.01, 0.0, 0.0, 0.0],
              [0.0, 0.0, -0.01, 0.0],
              [0.0, 0.01, 0.0, 0.0],
              [0.0, 0.0, 0.0, 1.0]])
R3 = M[:3, :3].copy()

def jname(s):
    # Mixamo exports prefix the rig per download: mixamorig_, mixamorig7_, mixamorig7:Hips ...
    return re.sub(r'^mixamorig\d*[_:]?', '', s)

HEAD = {'Head', 'HeadTop_End', 'LeftEye', 'RightEye'}
NECK = {'Neck'}
FEET = {'LeftFoot', 'LeftToeBase', 'RightFoot', 'RightToeBase'}


def region_of(joint):
    if joint in HEAD:
        return 'head'
    if joint in NECK:
        return 'neck'
    if joint in FEET:
        return 'feet'
    if joint.startswith('LeftHand') or joint.startswith('RightHand'):
        return 'hands'
    return 'body'


def e(tag, **attrs):
    return ET.Element(NS + tag, {k: v for k, v in attrs.items() if v is not None})


def add(parent, tag, **attrs):
    c = e(tag, **attrs)
    parent.append(c)
    return c


def ftext(a, fmt='%.6f'):
    return ' '.join((fmt % v) for v in np.asarray(a).ravel())


def source(parent, sid, arr, stride, params, count=None):
    arr = np.asarray(arr)
    s = add(parent, 'source', id=sid)
    fa = add(s, 'float_array', id=sid + '-a', count=str(arr.size))
    fa.text = ftext(arr)
    tc = add(s, 'technique_common')
    acc = add(tc, 'accessor', source='#' + sid + '-a',
              count=str(count if count is not None else arr.size // stride), stride=str(stride))
    for name, typ in params:
        add(acc, 'param', name=name, type=typ)
    return s


def name_source(parent, sid, names):
    s = add(parent, 'source', id=sid)
    na = add(s, 'Name_array', id=sid + '-a', count=str(len(names)))
    na.text = ' '.join(names)
    tc = add(s, 'technique_common')
    acc = add(tc, 'accessor', source='#' + sid + '-a', count=str(len(names)), stride='1')
    add(acc, 'param', name='JOINT', type='name')
    return s


def material_texture(doc, mat_id):
    """Return (texture_relpath, diffuse_rgb) for a Mixamo material."""
    mat = doc.materials.get(mat_id)
    if mat is None:
        return None, None
    inst = None
    for c in mat:
        if D.tag(c) == 'instance_effect':
            inst = c.attrib.get('url', '')[1:]
    if not inst:
        return None, None
    eff = None
    for ef in doc.root.iter(NS + 'effect'):
        if ef.attrib.get('id') == inst:
            eff = ef
            break
    if eff is None:
        return None, None
    # find diffuse texture / color under profile_COMMON
    tex = None
    rgb = None
    for sh in eff.iter():
        t = D.tag(sh)
        if t == 'diffuse':
            for c in sh:
                if D.tag(c) == 'texture':
                    tex = c.attrib.get('texture')
                elif D.tag(c) == 'color':
                    try:
                        rgb = tuple(float(x) for x in (c.text or '').split()[:3])
                    except ValueError:
                        pass
    if not tex:
        return None, rgb
    # resolve sampler -> surface -> image (the newer Mixamo exports chain newparam -> newparam)
    images = {}
    for img in doc.root.iter(NS + 'image'):
        for c in img.iter():
            if D.tag(c) == 'init_from':
                images[img.attrib.get('id')] = (c.text or '').strip()
    params = {}
    for np_ in eff.iter():
        if D.tag(np_) == 'newparam':
            params[np_.attrib.get('sid')] = np_

    def resolve(sid, depth=0):
        if not sid or depth > 8:
            return None
        if sid in images:
            return images[sid]
        np_ = params.get(sid)
        if np_ is None:
            return None
        for el in np_.iter():
            t = D.tag(el)
            if t == 'init_from':
                r = resolve((el.text or '').strip(), depth + 1)
                if r:
                    return r
            elif t == 'source':
                r = resolve((el.text or '').strip(), depth + 1)
                if r:
                    return r
        return None

    path = resolve(tex)
    return path, rgb


def build(src_path, key, outdir, max_tex=1024):
    tpl = D.Doc(TEMPLATE)
    src = D.Doc(src_path)
    os.makedirs(outdir, exist_ok=True)
    texdir = os.path.join(outdir, 'textures')
    os.makedirs(texdir, exist_ok=True)
    src_tex_root = os.path.dirname(os.path.abspath(src_path))

    # ---------- skeleton ----------
    joints = {}
    order = []
    for n in src.all_nodes():
        if n.type == 'JOINT':
            name = jname(n.id)
            joints[name] = n
    # topological order by tree depth
    def depth(n):
        d = 0
        while n.parent is not None:
            d += 1
            n = n.parent
        return d
    # document (depth-first) order of the source skeleton - the same order the template's nodes and
    # controller joint lists have (Hips, Spine, ..., Head, HeadTop_End, RightEye, LeftEye, LeftShoulder ...)
    order = list(joints.keys())

    tskeleton = {}
    for n in tpl.all_nodes():
        tskeleton[n.id] = n

    # ---------- the TRUE bind pose (from the inverse bind matrices) ----------
    # The node rest transforms are not always the bind pose: e.g. James's DAE has its bones resting in an
    # arms-down idle pose while the mesh is bound in the T-pose. The mesh is in the bind pose, so the skeleton
    # rest positions we write MUST be the bind positions = inverse(IBM) translations (the controller with the
    # most joints first, any other controller fills joints it does not have).
    bind_t = {}
    for sk_ in sorted(src.skins.values(), key=lambda s_: -len(s_.joint_names)):
        for nm, ibm in zip(sk_.joint_names, sk_.binds):
            j = jname(nm)
            if j in joints and j not in bind_t:
                try:
                    bind_t[j] = np.linalg.inv(ibm)[:3, 3]
                except Exception:
                    pass
    def rest_world(name):
        if name in bind_t:
            return (M @ np.append(bind_t[name], 1.0))[:3]
        return (M @ np.append(joints[name].world_pos(), 1.0))[:3]

    # ---------- scene skeleton nodes ----------
    scene = e('visual_scene', id='scene', name='Scene')
    nodes = {}
    rest_positions = {}
    for name in order:
        n = joints[name]
        par = n.parent
        while par is not None and par.type != 'JOINT':
            par = par.parent
        parname = jname(par.id) if par is not None and par.type == 'JOINT' else None
        wp = rest_world(name)
        pp = rest_world(parname) if parname else np.zeros(3)
        m = np.eye(4)
        m[:3, 3] = wp - pp
        node = e('node', id=name, name=name, sid=name, type='JOINT')
        mx = add(node, 'matrix', sid='transform')
        mx.text = ftext(m)
        nodes[name] = node
        rest_positions[name] = wp
        if parname and parname in nodes:
            nodes[parname].append(node)
        else:
            scene.append(node)

    # extra bones from the template, copied verbatim under their parents
    extra = ['DarsHelmet', 'LeftForeArmTwist', 'RightForeArmTwist',
             'DarsGunBody', 'DarsGunSlide', 'DarsGunTrigger', 'DarsGunLever', 'DarsGunMag',
             'LeftEye', 'RightEye']
    for ex in extra:
        if ex in nodes:
            continue
        tn = tskeleton.get(ex)
        if tn is None:
            continue
        par = tn.parent.id if tn.parent else None
        if par not in nodes:
            continue
        newNode = copy.deepcopy(tsnode(tpl, ex))
        newNode.attrib['id'] = ex
        newNode.attrib['name'] = ex
        if 'sid' in newNode.attrib:
            newNode.attrib['sid'] = ex
        nodes[par].append(newNode)
        nodes[ex] = newNode


    # ---------- canonical joint order + rest world positions of EVERY node ----------
    # The mod's own models list ALL skeleton joints in every controller, in the template's fixed order (Hips,
    # Spine, ..., extras last). The engine resolves the controller's joints against the skeleton; a subset in
    # arbitrary order is not safe (skinned vertices can end up on the wrong bones - stretched black fans).
    def _trans(n):
        mx = n.find(NS + 'matrix')
        if mx is None:
            return np.zeros(3)
        v = np.array([float(x) for x in mx.text.split()])
        return v[3:12:4]

    node_world = {}

    def _walk_nodes(n, base):
        wp = base + _trans(n)
        node_world[n.attrib.get('id')] = wp
        for c in n.findall(NS + 'node'):
            _walk_nodes(c, wp)

    for r_ in scene.findall(NS + 'node'):
        _walk_nodes(r_, np.zeros(3))

    tpl_order = list(tpl.skins['dars_skin-skin'].joint_names)
    GUN_BONES_ = ('DarsGunBody', 'DarsGunSlide', 'DarsGunTrigger', 'DarsGunLever', 'DarsGunMag')
    canonical = [n_ for n_ in tpl_order if n_ in node_world]
    for n_ in nodes:
        if n_ not in canonical and n_ not in GUN_BONES_ and n_ in node_world:
            canonical.append(n_)
    jidx = {nm: i for i, nm in enumerate(canonical)}
    print('   canonical joints:', len(canonical))

    # ---------- collect source geometry ----------
    materials = {}  # output material name -> {map, rgb, hair}
    gouts = []      # dicts for output geoms
    for gid, g in src.geometries.items():
        sk = src.skin_of.get(gid)
        if sk is None or not sk.joint_names:
            continue
        if gid.lower().startswith('eyelashes'):
            continue
        # per-source arrays: positions come through <vertices>; in Mixamo/Blender Collada the primitive
        # NORMAL and TEXCOORD inputs have their OWN index streams (the UV array often has fewer entries
        # than the position array and a different index per corner) - taking uv[pos_index] scrambles the
        # texture, so every corner must use its own uv/normal index.
        pos = g.sources[g.vertex_pos_source].reshape(-1, 3)
        fallback_uv = None
        for k, v in g.sources.items():
            if 'uv' in k.lower() or 'map' in k.lower():
                fallback_uv = v.reshape(-1, 2)
                break
        # dominant region per source vertex
        jnames = [jname(j) for j in sk.joint_names]
        vreg = []
        for infl in sk.influences:
            best, bw = None, -1.0
            for ji, w in infl:
                if w > bw:
                    best, bw = ji, w
            vreg.append(region_of(jnames[best]) if best is not None and best < len(jnames) else 'body')
        # material per triangle: group
        # (some Mixamo exports repeat the same primitive once per material with an identical index list;
        # keep the first copy of each triangle so faces are not drawn several times on top of each other)
        tris = []
        seen_tris = {}
        norm_map = {}
        def mat_score(mat_name, reg):
            ml = mat_name.lower()
            s = 0
            if 'eyelash' in ml:
                s -= 2
            if reg == 'head' and 'head' in ml:
                s += 3
            if reg != 'head' and 'head' in ml:
                s -= 1
            if 'body' in ml:
                s += 1
            return s
        for mat, sem, idx in g.tris:
            pidx = idx[:, sem['VERTEX'][1]].astype(int)
            uidx = None
            uarr = None
            if 'TEXCOORD' in sem:
                sid_, off_ = sem['TEXCOORD']
                if sid_ == g.vertices_id:
                    sid_ = g.vertices_inputs.get('TEXCOORD')
                if sid_ in g.sources:
                    uidx = idx[:, off_].astype(int)
                    uarr = g.sources[sid_].reshape(-1, 2)
            if uarr is None and fallback_uv is not None:
                uidx, uarr = pidx, fallback_uv
            if uarr is None:
                uidx = pidx
            nidx = None
            narr = None
            if 'NORMAL' in sem:
                sid_, off_ = sem['NORMAL']
                if sid_ == g.vertices_id:
                    sid_ = g.vertices_inputs.get('NORMAL')
                if sid_ in g.sources:
                    nidx = idx[:, off_].astype(int)
                    narr = g.sources[sid_].reshape(-1, 3)
            if narr is None:
                nidx = pidx
            else:
                # weld equal normals (Mixamo writes one normal index per corner; shared smooth corners
                # have identical vectors) so the mesh does not grow to 3 vertices per triangle
                nidx = np.array([norm_map.setdefault(tuple(np.round(narr[int(k_)] * 1e4).astype(int)), int(k_))
                                 for k_ in nidx], dtype=int)
            nkey = nidx if narr is not None else np.zeros(len(pidx), dtype=int)
            tkey = tuple(sorted((int(a_), int(b_), int(c_)) for a_, b_, c_ in zip(pidx, uidx, nkey)))
            # region score
            score = {}
            for vi in pidx:
                r = vreg[int(vi)]
                score[r] = score.get(r, 0) + 1
            reg = max(score, key=score.get)
            if tkey in seen_tris:
                # duplicate primitive (same triangle under another material): keep the material that
                # fits this region (e.g. SWAT's head mesh lists body and head materials; use the head one)
                pi = seen_tris[tkey]
                if mat_score(mat, reg) > mat_score(tris[pi][1], reg):
                    tris[pi] = (reg, mat, pidx, uidx, nidx, uarr, narr)
                continue
            seen_tris[tkey] = len(tris)
            tris.append((reg, mat, pidx, uidx, nidx, uarr, narr))
        # primitive symbols -> the real material ids (the bind_material target)
        symmap = src.symbol_target.get(gid, {})
        def real_mat(sym):
            m_ = symmap.get(sym, sym)
            if m_ not in src.materials and m_.endswith('SG'):
                m_ = m_[:-2]
            return m_
        # output material for this source material
        for mat in set(t[1] for t in tris):
            rm = real_mat(mat)
            outname = ('driverArms_%s_%s' % (key, clean(rm))).lower()
            tex, rgb = material_texture(src, rm)
            hair = 'hair' in rm.lower()
            materials.setdefault(outname, {'map': tex, 'rgb': rgb, 'hair': hair, 'src': rm})
        for reg, mat, pidx, uidx, nidx, uarr, narr in tris:
            gouts.append({'region': reg, 'mat': ('driverArms_%s_%s' % (key, clean(real_mat(mat)))).lower(),
                          'p': pidx, 'u': uidx, 'n': nidx, 'gid': gid, 'pos': pos, 'nrm': narr, 'uv': uarr,
                          'infl': sk.influences, 'jnames': jnames})
    # merge output geoms per region
    regions = {}
    for go in gouts:
        regions.setdefault(go['region'], []).append(go)

    library_geometries = e('library_geometries')
    library_controllers = e('library_controllers')
    mesh_nodes = []
    mesh_tris = {}
    for reg, gos in regions.items():
        meshname = (key + '_dars_skin') if reg == 'body' else (key + '_dars_skin_' + reg)
        # gather unique source corners: one output vertex per (position, uv, normal) index triple
        verts = {}
        order_v = []
        per = {}
        has_nrm = True
        has_uv = True
        for go in gos:
            per[go['gid']] = go
            if go['nrm'] is None:
                has_nrm = False
            if go['uv'] is None:
                has_uv = False
            nvals = go['n'] if go['nrm'] is not None else np.zeros(len(go['p']), dtype=int)
            for a_, u_, n_ in zip(go['p'], go['u'], nvals):
                key_v = (go['gid'], int(a_), int(u_), int(n_))
                if key_v not in verts:
                    verts[key_v] = len(order_v)
                    order_v.append(key_v)
        vpos = np.array([per[x[0]]['pos'][x[1]] for x in order_v])
        vnrm = None
        if has_nrm:
            vnrm = np.array([per[x[0]]['nrm'][x[3]] for x in order_v])
        vuv = None
        if has_uv:
            vuv = np.array([per[x[0]]['uv'][x[2]] for x in order_v])
        # transform
        vpos = (M[:3, :3] @ vpos.T).T + M[:3, 3]
        if vnrm is not None:
            vnrm = (R3 @ vnrm.T).T
            ln = np.linalg.norm(vnrm, axis=1)
            ln[ln < 1e-9] = 1
            vnrm = vnrm / ln[:, None]
        # joints and weights (skin weights are indexed by the POSITION vertex index)
        influences = []
        used = []
        for gid_, vi, _u_, _n_ in order_v:
            infl = per[gid_]['infl'][vi]
            row = []
            for ji, w in infl:
                if w <= 0:
                    continue
                name = per[gid_]['jnames'][ji]
                if name not in nodes:
                    continue
                if name not in used:
                    used.append(name)
                row.append((name, w))
            if len(row) > 4:
                row = sorted(row, key=lambda x: -x[1])[:4]
            s = sum(w for _, w in row) or 1.0
            influences.append([(n, w / s) for n, w in row])
        # normalize weights to 1
        # geometry
        gid_out = meshname + '-mesh'
        geom = add(library_geometries, 'geometry', id=gid_out, name=meshname)
        mesh = add(geom, 'mesh')
        source(mesh, meshname + '-pos', vpos, 3, [('X', 'float'), ('Y', 'float'), ('Z', 'float')])
        if vnrm is not None:
            source(mesh, meshname + '-nrm', vnrm, 3, [('X', 'float'), ('Y', 'float'), ('Z', 'float')])
        if vuv is not None:
            source(mesh, meshname + '-uv', vuv, 2, [('S', 'float'), ('T', 'float')])
        vtx = add(mesh, 'vertices', id=meshname + '-vtx')
        add(vtx, 'input', semantic='POSITION', source='#' + meshname + '-pos')
        # triangles grouped by material
        mats = {}
        for go in gos:
            m = go['mat']
            mats.setdefault(m, [])
            if go['nrm'] is not None:
                tri_idx = [verts[(go['gid'], int(a_), int(u_), int(n_))]
                           for a_, u_, n_ in zip(go['p'], go['u'], go['n'])]
            else:
                tri_idx = [verts[(go['gid'], int(a_), int(u_), 0)]
                           for a_, u_ in zip(go['p'], go['u'])]
            mats[m].append(tri_idx)
        syms = []
        for m, tris in mats.items():
            sym = 'm%d' % len(syms)
            syms.append((sym, m))
            tr = add(mesh, 'triangles', material=sym, count=str(len(tris)))
            add(tr, 'input', semantic='VERTEX', source='#' + meshname + '-vtx', offset='0')
            if vnrm is not None:
                add(tr, 'input', semantic='NORMAL', source='#' + meshname + '-nrm', offset='0')
            if vuv is not None:
                add(tr, 'input', semantic='TEXCOORD', source='#' + meshname + '-uv', offset='0', set='0')
            p = add(tr, 'p')
            p.text = ' '.join(str(i) for t in tris for i in t)
        # controller
        cid = meshname + '-skin'
        ctrl = add(library_controllers, 'controller', id=cid, name=cid)
        skin = add(ctrl, 'skin', source='#' + gid_out)
        bsm = add(skin, 'bind_shape_matrix')
        bsm.text = ftext(np.eye(4).T)
        name_source(skin, meshname + '-joints', canonical)
        binds = []
        for name in canonical:
            wp = np.array([float(x) for x in node_world[name]])
            ibm = np.eye(4)
            ibm[:3, 3] = -wp
            binds.append(ibm)
        source(skin, meshname + '-binds', np.array(binds), 16, [('TRANSFORM', 'float4x4')], count=len(canonical))
        # weights: per influence (no dedupe)
        flat = []
        vcount = []
        widx = []
        for row in influences:
            vcount.append(len(row))
            for name, w in row:
                widx.append([jidx[name], len(flat)])
                flat.append(w)
        ws = add(skin, 'source', id=meshname + '-w')
        fa = add(ws, 'float_array', id=meshname + '-w-a', count=str(len(flat)))
        fa.text = ftext(flat)
        tc = add(ws, 'technique_common')
        acc = add(tc, 'accessor', source='#' + meshname + '-w-a', count=str(len(flat)), stride='1')
        add(acc, 'param', name='WEIGHT', type='float')
        jn = add(skin, 'joints')
        add(jn, 'input', semantic='JOINT', source='#' + meshname + '-joints')
        add(jn, 'input', semantic='INV_BIND_MATRIX', source='#' + meshname + '-binds')
        vw = add(skin, 'vertex_weights', count=str(len(influences)))
        add(vw, 'input', semantic='JOINT', source='#' + meshname + '-joints', offset='0')
        add(vw, 'input', semantic='WEIGHT', source='#' + meshname + '-w', offset='1')
        vc = add(vw, 'vcount')
        vc.text = ' '.join(str(x) for x in vcount)
        vv = add(vw, 'v')
        vv.text = ' '.join('%d %d' % (a, b) for a, b in widx)
        # scene node
        node = e('node', id=meshname, name=meshname)
        ic = add(node, 'instance_controller', url='#' + cid)
        add(ic, 'skeleton').text = '#Hips'
        bm = add(ic, 'bind_material')
        tcm = add(bm, 'technique_common')
        for sym, m in syms:
            add(tcm, 'instance_material', symbol=sym, target='#' + m)
        mesh_nodes.append(node)
        mesh_tris[meshname] = sum(len(t) for t in mats.values())

    # ---------- copy template gun + helmet geometry ----------
    tpl_geoms = tpl.root.find(NS + 'library_geometries')
    tpl_ctrls = tpl.root.find(NS + 'library_controllers')
    tpl_scene = tpl.root.find(NS + 'library_visual_scenes/' + NS + 'visual_scene')
    keep_geoms = ['dars_gear_helmet-mesh'] + ['dars_gun_%s-mesh' % p for p in ('body', 'slide', 'trigger', 'lever', 'mag')]
    keep_nodes = ['dars_gear_helmet'] + ['dars_gun_%s' % p for p in ('body', 'slide', 'trigger', 'lever', 'mag')]
    for gid in keep_geoms:
        for g in tpl_geoms:
            if g.attrib['id'] == gid:
                library_geometries.append(copy.deepcopy(g))
        cid = gid.replace('-mesh', '-skin')
        for c in tpl_ctrls:
            if c.attrib['id'] == cid:
                library_controllers.append(copy.deepcopy(c))
    for nid in keep_nodes:
        for n in tpl_scene.findall(NS + 'node'):
            if n.attrib['id'] == nid:
                mesh_nodes.append(copy.deepcopy(n))

    # ---------- materials ----------
    library_effects = e('library_effects')
    library_materials = e('library_materials')
    # copy template effects/materials for kept meshes
    for want in ('dars_pistol', 'driverArms_gear_helmet'):
        for m in tpl.root.find(NS + 'library_materials'):
            if m.attrib['id'] == want:
                library_materials.append(copy.deepcopy(m))
        effid = want + '-fx'
        for ef in tpl.root.find(NS + 'library_effects'):
            if ef.attrib['id'] == effid:
                library_effects.append(copy.deepcopy(ef))
    mat_json = {}
    used_tex = set()
    for name, info in materials.items():
        ef = add(library_effects, 'effect', id=name + '-fx')
        p = add(ef, 'profile_COMMON')
        tech = add(p, 'technique', sid='common')
        lam = add(tech, 'lambert')
        dif = add(lam, 'diffuse')
        c = add(dif, 'color')
        rgb = info['rgb'] or (0.8, 0.8, 0.8)
        c.text = '%.6f %.6f %.6f 1' % tuple(rgb)
        mat = add(library_materials, 'material', id=name, name=name)
        add(mat, 'instance_effect', url='#' + name + '-fx')
        entry = {'name': name, 'mapTo': name, 'class': 'Material', 'version': 1.5,
                 'materialTag0': 'beamng', 'materialTag1': 'object', 'Stages': [{}]}
        st = entry['Stages'][0]
        if info['map']:
            src_tex = os.path.normpath(os.path.join(src_tex_root, info['map']))
            if os.path.isfile(src_tex):
                base = os.path.basename(src_tex)
                dst = os.path.join(texdir, base)
                if base not in used_tex:
                    save_tex(src_tex, dst, max_tex)
                    used_tex.add(base)
                st['baseColorMap'] = ('/vehicles/common/driverArms/skins/%s/textures/%s' % (key, base))
        if 'baseColorMap' not in st:
            st['baseColorFactor'] = [rgb[0], rgb[1], rgb[2], 1]
        st['roughnessFactor'] = 0.62
        st['metallicFactor'] = 0.0
        if info['hair']:
            entry['translucent'] = True
            entry['translucentBlendOp'] = 'Alpha'
            entry['doubleSided'] = True
        mat_json[name] = entry

    # ---------- animations, clip, asset ----------
    root = e('COLLADA', version='1.4.1')
    asset = add(root, 'asset')
    contrib = add(asset, 'contributor')
    add(contrib, 'authoring_tool').text = 'DARS skin_bake.py (Mixamo -> DARS)'
    add(asset, 'unit', meter='1', name='meter')
    add(asset, 'up_axis').text = 'Z_UP'
    root.append(library_effects)
    root.append(library_materials)
    root.append(library_geometries)
    root.append(library_controllers)
    for lib in ('library_animations', 'library_animation_clips'):
        src_lib = tpl.root.find(NS + lib)
        if src_lib is not None:
            root.append(copy.deepcopy(src_lib))
    lvs = add(root, 'library_visual_scenes')
    lvs.append(scene)
    # clock node
    clockn = None
    for n in tpl_scene.findall(NS + 'node'):
        if n.attrib['id'] == 'dars_pose_clock':
            clockn = copy.deepcopy(n)
    if clockn is not None:
        scene.append(clockn)
    for mn in mesh_nodes:
        scene.append(mn)
    sc = add(root, 'scene')
    add(sc, 'instance_visual_scene', url='#scene')

    out = os.path.join(outdir, key + '.dae')
    ET.indent(root, space=' ')
    xml = ET.tostring(root, encoding='unicode')
    # copied from the template (pistol + helmet): give them this character's own mesh names (the engine keeps
    # every mesh by name - shared names across files are logged as duplicates and risk mixing)
    for base in ('dars_gear_helmet', 'dars_gun_body', 'dars_gun_slide', 'dars_gun_trigger', 'dars_gun_lever', 'dars_gun_mag'):
        xml = re.sub(r'(["#])' + re.escape(base) + r'(["\-/])', lambda m: m.group(1) + key + '_' + base + m.group(2), xml)
    with open(out, 'w', encoding='utf-8') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n' + xml)
    mesh_tris = {k.replace('dars_skin', key + '_dars_skin', 1) if not k.startswith(key + '_') else k: v for k, v in mesh_tris.items()}
    return out, mat_json, mesh_tris


def clean(s):
    return ''.join(ch if ch.isalnum() else '_' for ch in s.lower()).strip('_')


def save_tex(src, dst, max_tex):
    from PIL import Image
    im = Image.open(src)
    if im.mode not in ('RGB', 'RGBA'):
        im = im.convert('RGBA')
    if max(im.size) > max_tex:
        im.thumbnail((max_tex, max_tex), Image.LANCZOS)
    im.save(dst, optimize=True)


def tsnode(doc, nid):
    for n in doc.root.iter(NS + 'node'):
        if n.attrib.get('id') == nid:
            return n


if __name__ == '__main__':
    src_path = sys.argv[1]
    key = sys.argv[2]
    outdir = sys.argv[3]
    max_tex = 1024
    if '--max-tex' in sys.argv:
        max_tex = int(sys.argv[sys.argv.index('--max-tex') + 1])
    out, mats, tris = build(src_path, key, outdir, max_tex)
    import json
    with open(os.path.join(outdir, key + '.materials.json'), 'w', encoding='utf-8') as f:
        json.dump(mats, f, indent=1)
    meta = {
        'character': key,
        'meshes': tris,
        'attire': {},
        'helmetBone': 'DarsHelmet',
        'extraBones': {'DarsHelmet': 'Head', 'LeftForeArmTwist': 'LeftForeArm', 'RightForeArmTwist': 'RightForeArm',
                       'DarsGunBody': 'RightHand', 'DarsGunSlide': 'RightHand', 'DarsGunTrigger': 'RightHand',
                       'DarsGunLever': 'RightHand', 'DarsGunMag': 'RightHand'},
        'clothesAlways': [],
        'textures': {},
        'facing': [0, -1, 0],
        'wristShift': {'walk': 0.0, 'drv': 0.0},
        'built': True,
    }
    with open(os.path.join(outdir, key + '.json'), 'w', encoding='utf-8') as f:
        json.dump(meta, f, indent=1)
    print(out)
    print('tris', tris)

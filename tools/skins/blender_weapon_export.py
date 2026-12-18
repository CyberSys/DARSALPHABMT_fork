"""Runs inside the live Blender (exec with a global CFG dict).

Takes the currently imported weapon model (one Sketchfab asset in the scene), normalizes it to the
DARS authoring frame (x right, y forward, z up), decimates, splits into the DARS gun pieces
(body/slide/trigger/lever/mag), converts to the game gun frame (x right, y forward, z DOWN) and
each non-body piece to its DARS bone-local frame (inverse of the hold frame in pistol.json),
saves the used base-colour textures and writes weapon_work/<wid>.json.
"""
import bpy, json, math, os
import numpy as np
from mathutils import Matrix

HERE = r'R:\TMP\dars-work'
PJ = r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT\driverArms_data\pistol.json'
WORK = os.path.join(HERE, 'weapon_work')
TEXDIR = os.path.join(WORK, 'textures')
os.makedirs(TEXDIR, exist_ok=True)


def fr_from_vec(a):
    return np.array(a[:3], dtype=np.float64), np.array(a[3:12], dtype=np.float64).reshape(3, 3)


def trace_base_image(mat):
    if not mat or not mat.use_nodes:
        return None, None
    bsdf = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
    if not bsdf:
        return None, None
    col = bsdf.inputs.get('Base Color')
    if not col:
        return None, None
    if col.is_linked:
        stack = [col.links[0].from_node]
        seen = set()
        while stack:
            nd = stack.pop()
            if nd in seen:
                continue
            seen.add(nd)
            if nd.type == 'TEX_IMAGE' and nd.image:
                return nd.image, None
            for inp in nd.inputs:
                for l in inp.links:
                    stack.append(l.from_node)
        img = next((n.image for n in mat.node_tree.nodes if n.type == 'TEX_IMAGE' and n.image), None)
        return img, None
    return None, list(col.default_value)


def mat_factors(mat):
    r, m = 0.45, 0.55
    if mat and mat.use_nodes:
        bsdf = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
        if bsdf:
            ri = bsdf.inputs.get('Roughness')
            mi = bsdf.inputs.get('Metallic')
            if ri and not ri.is_linked:
                r = float(ri.default_value)
            if mi and not mi.is_linked:
                m = float(mi.default_value)
    r = max(0.18, min(0.9, r if 0.05 < r < 0.95 else 0.45))
    m = max(0.0, min(0.95, m if m > 0.02 else 0.0))
    return round(r, 3), round(m, 3)


def save_image(img, dst, max_side=1024):
    im = img.copy()
    try:
        w, h = im.size[:]
        if max(w, h) > max_side:
            sc = max_side / float(max(w, h))
            im.scale(max(1, int(round(w * sc))), max(1, int(round(h * sc))))
        im.file_format = 'PNG'
        im.filepath_raw = dst
        im.save()
    finally:
        bpy.data.images.remove(im)


def main(cfg):
    wid = cfg['wid']
    name = cfg.get('name', wid)
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH' and not o.hide_render]
    for pref in cfg.get('exclude_objects', []):
        for o in list(meshes):
            if o.name.startswith(pref):
                meshes.remove(o)
                bpy.data.objects.remove(o, do_unlink=True)
    if not meshes:
        raise RuntimeError('no mesh objects in scene')
    # remember which source object each vertex came from (survives join as an INT attribute)
    def effective_name(o):
        p = o.parent
        while p is not None:
            nm = p.name
            generic = (nm in ('Sketchfab_model', 'RootNode', 'Collada visual scene group', 'Scene')
                       or nm.endswith('.fbx') or nm.startswith('Sketchfab_model')
                       or (len(nm) == 32 and all(c in '0123456789abcdef' for c in nm.lower())))
            if not generic:
                return nm
            p = p.parent
        return o.name
    src_names = [effective_name(o) for o in meshes]
    for si, o in enumerate(meshes):
        attr = o.data.attributes.get('dars_src')
        if attr is None:
            attr = o.data.attributes.new('dars_src', 'INT', 'POINT')
        attr.data.foreach_set('value', [si] * len(o.data.vertices))
    bpy.ops.object.select_all(action='DESELECT')
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    obj.select_set(True)
    mw = obj.matrix_world.copy()
    obj.parent = None
    obj.data.transform(mw)
    obj.matrix_world = Matrix.Identity(4)

    R = np.array(cfg.get('rot', np.eye(3)), dtype=np.float64)
    sc = float(cfg.get('scale', 1.0))
    piv = np.array(cfg.get('pivot_new', [0, 0, 0]), dtype=np.float64)
    N = np.eye(4)
    N[:3, :3] = R * sc
    N[:3, 3] = -piv
    obj.data.transform(Matrix(N.tolist()))
    obj.data.update()

    me = obj.data
    cur_tris = sum(len(p.vertices) - 2 for p in me.polygons)
    target = cfg.get('decimate_to')
    if target and cur_tris > target * 1.08:
        mod = obj.modifiers.new('DARS_dec', 'DECIMATE')
        mod.ratio = float(target) / float(cur_tris)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=mod.name)
        me = obj.data
    mod = obj.modifiers.new('DARS_tri', 'TRIANGULATE')
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)
    me = obj.data
    me.update()

    V = np.array([tuple(obj.matrix_world @ v.co) for v in me.vertices], dtype=np.float64)
    src_attr = me.attributes.get('dars_src')
    if src_attr is not None:
        src_idx = [0] * len(me.vertices)
        src_attr.data.foreach_get('value', src_idx)
    else:
        src_idx = [0] * len(me.vertices)
    try:
        me.calc_normals_split()
    except Exception:
        pass
    try:
        cn = me.corner_normals
        LN = np.array([tuple(cn[i].vector) for i in range(len(me.loops))], dtype=np.float64)
    except Exception:
        LN = None
    uv_layer = me.uv_layers.active
    UV = np.array([tuple(uv_layer.data[i].uv) for i in range(len(me.loops))], dtype=np.float64) if uv_layer else None

    nv = len(me.vertices)
    par = list(range(nv))

    def find(x):
        while par[x] != x:
            par[x] = par[par[x]]
            x = par[x]
        return x

    for e in me.edges:
        a, b = e.vertices
        ra, rb = find(a), find(b)
        if ra != rb:
            par[ra] = rb
    roots = [find(i) for i in range(nv)]
    isl = {}
    for i, r in enumerate(roots):
        isl.setdefault(r, []).append(i)
    isl = {r: np.array(ids, dtype=int) for r, ids in isl.items()}
    isl_bbox = {}
    for r, ids in isl.items():
        p = V[ids]
        isl_bbox[r] = (p.min(0), p.max(0), p.mean(0), len(ids))

    mat_info = {}
    mat_keys = {}

    def get_matkey(mat):
        nm = mat.name if mat else '__none__'
        if nm in mat_keys:
            return mat_keys[nm]
        key = '%s_m%d' % (wid, len(mat_keys))
        mat_keys[nm] = key
        img, col = trace_base_image(mat)
        texfile = None
        if img is not None:
            texfile = 'weapon_%s.color.png' % key
            save_image(img, os.path.join(TEXDIR, texfile))
        rough, metal = mat_factors(mat)
        mat_info[key] = {'name': 'dars_weapon_' + key, 'texture': texfile,
                         'color': [round(float(c), 4) for c in col] if col is not None else [0.5, 0.5, 0.5, 1.0],
                         'roughness': rough, 'metallic': metal, 'source_name': nm}
        return key

    for sl in obj.material_slots:
        get_matkey(sl.material)
    poly_mat_key = {}
    for p in me.polygons:
        mat = obj.material_slots[p.material_index].material if obj.material_slots else None
        poly_mat_key[p.index] = get_matkey(mat)

    rules = cfg.get('island_rules', [])

    def classify_island(bb):
        mn, mx, ctr, n = bb
        for rule in rules:
            part = rule['part']
            b = rule.get('bbox')
            if b is not None:
                if rule.get('mode', 'inside') == 'inside':
                    if (mn[0] >= b[0] - 1e-6 and mx[0] <= b[1] + 1e-6 and
                            mn[1] >= b[2] - 1e-6 and mx[1] <= b[3] + 1e-6 and
                            mn[2] >= b[4] - 1e-6 and mx[2] <= b[5] + 1e-6 and n >= rule.get('min_verts', 0)):
                        return part
                else:
                    if (b[0] <= ctr[0] <= b[1] and b[2] <= ctr[1] <= b[3] and b[4] <= ctr[2] <= b[5]
                            and n >= rule.get('min_verts', 0)):
                        return part
        return 'body'

    isl_part = {r: classify_island(bb) for r, bb in isl_bbox.items()}

    P = {}

    def build_part():
        verts = {}
        pos = []
        nrm = []
        uvs = []
        tris = []

        def vert_at(vi, li):
            p = V[vi]
            n = LN[li] if LN is not None else np.array([0.0, 0.0, 1.0])
            ln = np.linalg.norm(n)
            if ln > 1e-9:
                n = n / ln
            uv = UV[li] if UV is not None else np.array([0.0, 0.0])
            key = (round(p[0], 5), round(p[1], 5), round(p[2], 5),
                   round(n[0], 3), round(n[1], 3), round(n[2], 3), round(uv[0], 4), round(uv[1], 4))
            if key in verts:
                return verts[key]
            i = len(pos)
            verts[key] = i
            pos.append(p.copy())
            nrm.append(n.copy())
            uvs.append(uv.copy())
            return i

        return pos, nrm, uvs, tris, vert_at

    part_stats = {}
    mat_parts = cfg.get('material_parts', {})
    obj_parts = cfg.get('object_parts', [])  # list of [part, substring/prefix match]
    def object_part(name):
        for part, pat in obj_parts:
            if name == pat or name.startswith(pat):
                return part
        return None
    for p in me.polygons:
        if len(p.vertices) != 3:
            continue
        mk = poly_mat_key[p.index]
        part = object_part(src_names[src_idx[p.vertices[0]]])
        if part is None:
            part = mat_parts.get(mat_info[mk]['source_name'])
        if part is None:
            r = roots[p.vertices[0]]
            part = isl_part.get(r, 'body')
        if part not in P:
            P[part] = build_part()
        pos, nrm, uvs, tris, vert_at = P[part]
        idx = []
        for k in range(3):
            li = p.loop_start + k
            vi = me.loops[li].vertex_index
            idx.append(vert_at(vi, li))
        tris.append((poly_mat_key[p.index], idx[0], idx[1], idx[2]))
        part_stats[part] = part_stats.get(part, 0) + 1

    REQUIRED = ['body', 'slide', 'trigger', 'lever', 'mag']
    cfg_dummy = cfg.get('dummy', {})
    fallback_mat = None
    for part in P:
        if P[part][3]:
            fallback_mat = P[part][3][0][0]
            break
    for part in REQUIRED:
        if part in P and P[part][3]:
            continue
        dpos = np.array(cfg_dummy.get(part, cfg.get('dummy_default', [0.0, 0.0, 0.0])), dtype=np.float64)
        s = 0.0025
        c = [dpos + np.array([sx * s, sy * s, sz * s]) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
        faces = [(0, 1, 3), (0, 3, 2), (4, 6, 7), (4, 7, 5), (0, 4, 5), (0, 5, 1),
                 (2, 3, 7), (2, 7, 6), (0, 2, 6), (0, 6, 4), (1, 5, 7), (1, 7, 3)]
        pos = [np.array(x) for x in c]
        nrm = [(np.array(x) - dpos) / (np.linalg.norm(np.array(x) - dpos) or 1.0) for x in c]
        uvs = [np.array([0.5, 0.5]) for _ in c]
        tris = [(fallback_mat, a, b, cc) for a, b, cc in faces]
        P[part] = (pos, nrm, uvs, tris, None)
        part_stats[part] = len(tris)
        print('DUMMY part', part, 'at', dpos.tolist())

    pj = json.load(open(PJ, encoding='utf-8'))
    hold = pj['anims']['hold']['frames'][0]['parts']
    out_parts = {}
    for part in REQUIRED:
        pos, nrm, uvs, tris, _ = P[part]
        pos_a = np.array(pos)
        nrm_a = np.array(nrm)
        uv_a = np.array(uvs)
        vG = pos_a * np.array([1.0, 1.0, -1.0])
        nG = nrm_a * np.array([1.0, 1.0, -1.0])
        tr_game = [(m, a, c, b) for m, a, b, c in tris]
        if part == 'body':
            vL, nL = vG, nG
        else:
            o, Rf = fr_from_vec(hold[part])
            vL = (Rf.T @ (vG - o).T).T
            nL = (Rf.T @ nG.T).T
            ln = np.linalg.norm(nL, axis=1)
            ln[ln < 1e-9] = 1.0
            nL = nL / ln[:, None]
        out_parts[part] = {
            'pos': np.round(vL, 6).tolist(),
            'nrm': np.round(nL, 6).tolist(),
            'uv': np.round(uv_a, 6).tolist(),
            'tris': [[m, [a, b, c]] for m, a, b, c in tr_game],
        }

    mn = V.min(0)
    mx = V.max(0)
    meta = {}
    meta['muzzleY'] = round(float(mx[1]), 4)
    bore_z = cfg.get('bore_z', None)
    if bore_z is None:
        front = V[V[:, 1] > mx[1] - 0.03]
        bore_z = float(np.median(front[:, 2])) if len(front) else 0.0
    meta['muzzleZ'] = round(-float(bore_z), 4)
    meta['rearY'] = round(float(cfg.get('rearY', mn[1] + 0.03)), 4)
    sight = cfg.get('sightZ', None)
    if sight is None:
        mid = V[(V[:, 1] > -0.02) & (V[:, 1] < 0.10)]
        sight = float(mid[:, 2].max()) if len(mid) else float(mx[2])
    meta['sightZ'] = round(float(sight), 4)
    if 'left' in cfg:
        meta['left'] = cfg['left']
    elif 'left' in cfg.get('meta', {}):
        meta['left'] = cfg['meta']['left']
    for k, v in cfg.get('meta', {}).items():
        meta[k] = v

    entry = {wid: {'name': name, 'meta': meta, 'parts': out_parts, 'materials': mat_info}}
    outp = os.path.join(WORK, wid + '.json')
    with open(outp, 'w', encoding='utf-8') as f:
        json.dump(entry, f)
    print('EXPORTED', wid, 'tris', sum(part_stats.values()), 'parts', part_stats,
          'norm bbox', np.round(mn, 3).tolist(), np.round(mx, 3).tolist())
    print('META', meta)
    print('MATERIALS', {k: (v['texture'], v['roughness'], v['metallic'], v['source_name']) for k, v in mat_info.items()})
    return outp

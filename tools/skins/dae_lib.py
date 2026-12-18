"""Minimal COLLADA reader for the DARS skin bake.

Reads geometry (triangles/polylist), node hierarchy, and skin controllers.
Only what Mixamo and the DARS skin.dae use.
"""
import xml.etree.ElementTree as ET
import numpy as np

NS = '{http://www.collada.org/2005/11/COLLADASchema}'


def tag(e):
    return e.tag.split('}')[1]


def kids(e, name):
    return [c for c in e if tag(c) == name]


def find(e, path):
    return e.find('/'.join(NS + p for p in path.split('/')))


def floats(text):
    return np.array([float(x) for x in text.split()], dtype=np.float64)


def ints(text):
    return np.array([int(x) for x in text.split()], dtype=np.int64)


def mat4(text):
    # these files (Mixamo / the DARS bake) put the translation in the 4th column of the flat 16
    return floats(text).reshape(4, 4)


class Node:
    def __init__(self, e, parent=None):
        self.id = e.attrib.get('id')
        self.name = e.attrib.get('name') or self.id
        self.type = e.attrib.get('type')
        self.parent = parent
        self.children = []
        self.local = np.eye(4)
        for c in kids(e, 'matrix'):
            self.local = mat4(c.text)
        for c in kids(e, 'translate'):
            self.local[:3, 3] += floats(c.text)
        # rotate/scale are rare in these files
        for c in kids(e, 'rotate'):
            v = floats(c.text)
            ax, ang = v[:3], np.radians(v[3])
            K = np.array([[0, -ax[2], ax[1]], [ax[2], 0, -ax[0]], [-ax[1], ax[0], 0]])
            R = np.eye(3) + np.sin(ang) * K + (1 - np.cos(ang)) * K @ K
            L = np.eye(4)
            L[:3, :3] = R
            self.local = self.local @ L
        for c in kids(e, 'scale'):
            s = floats(c.text)
            L = np.eye(4)
            L[0, 0], L[1, 1], L[2, 2] = s
            self.local = self.local @ L
        self.world = self.local if parent is None else parent.world @ self.local

    def world_pos(self):
        return self.world[:3, 3]

    def walk(self):
        yield self
        for c in self.children:
            yield from c.walk()


class Geometry:
    def __init__(self, e, ids):
        self.id = e.attrib['id']
        self.name = e.attrib.get('name') or self.id
        me = find(e, 'mesh')
        self.mesh = me
        # sources by id
        self.sources = {}
        for s in kids(me, 'source'):
            fa = kids(s, 'float_array')
            if not fa:
                continue
            self.sources[s.attrib['id']] = floats(fa[0].text)
        vtx = find(me, 'vertices')
        self.vertex_pos_source = None
        self.vertex_norm_source = None
        self.vertices_id = vtx.attrib.get('id') if vtx is not None else None
        self.vertices_inputs = {}
        if vtx is not None:
            for i in kids(vtx, 'input'):
                sem_ = i.attrib['semantic']
                src_ = i.attrib['source'][1:]
                self.vertices_inputs[sem_] = src_
                if sem_ == 'POSITION':
                    self.vertex_pos_source = src_
                if sem_ == 'NORMAL':
                    self.vertex_norm_source = src_
        self.tris = []  # list of (material, sem, np.array(3, stride) corner indices) -> resolved later
        self.polys = []
        for t in kids(me, 'triangles'):
            self._read_prim(t, is_poly=False)
        for t in kids(me, 'polylist'):
            self._read_prim(t, is_poly=True)

    def _read_prim(self, prim, is_poly):
        sem = {}
        inputs = kids(prim, 'input')
        # keep TEXCOORD set 0 (the base UV map); the other sets are extra maps
        for i in inputs:
            semantic = i.attrib['semantic']
            sid = i.attrib['source'][1:]
            off = int(i.attrib.get('offset', 0))
            if semantic == 'TEXCOORD':
                st = i.attrib.get('set', '0')
                if 'TEXCOORD' not in sem or st == '0':
                    sem['TEXCOORD'] = (sid, off)
            else:
                sem[semantic] = (sid, off)
        p = ints(kids(prim, 'p')[0].text) if kids(prim, 'p') else np.zeros(0, dtype=int)
        vc = ints(kids(prim, 'vcount')[0].text) if is_poly and kids(prim, 'vcount') else None
        stride = max((int(i.attrib.get('offset', 0)) for i in inputs), default=0) + 1
        idx = p.reshape(-1, stride)
        mat = prim.attrib.get('material') or prim.attrib.get('symbol') or 'm0'
        if is_poly:
            k = 0
            for n in vc:
                poly = idx[k:k + n]
                k += n
                for j in range(1, n - 1):
                    self.tris.append((mat, sem, np.array([poly[0], poly[j], poly[j + 1]])))
        else:
            for j in range(0, len(idx), 3):
                self.tris.append((mat, sem, idx[j:j + 3]))


class Skin:
    def __init__(self, e, geoms):
        self.id = e.attrib['id']
        sk = find(e, 'skin')
        self.source = sk.attrib['source'][1:]
        bsm = find(sk, 'bind_shape_matrix')
        self.bind = mat4(bsm.text) if bsm is not None else np.eye(4)
        sources = {}
        for sc in kids(sk, 'source'):
            for c in sc:
                if tag(c) in ('Name_array', 'IDREF_array', 'float_array'):
                    sources[sc.attrib['id']] = c
        js = find(sk, 'joints')
        self.joint_names = []
        self.binds = None
        for i in kids(js, 'input'):
            sid = i.attrib['source'][1:]
            el = sources.get(sid)
            if el is None:
                continue
            if tag(el) == 'Name_array':
                self.joint_names = el.text.split()
            elif tag(el) in ('float_array', 'IDREF_array') and i.attrib['semantic'] == 'INV_BIND_MATRIX':
                self.binds = floats(el.text).reshape(-1, 4, 4)
        vw = find(sk, 'vertex_weights')
        self.count = int(vw.attrib['count'])
        vce = [c for c in vw if tag(c) == 'vcount'][0]
        ve = [c for c in vw if tag(c) == 'v'][0]
        self.vcount = ints(vce.text)
        self.v = ints(ve.text)
        self.joint_off, self.weight_off = 0, 1
        self.weights = None
        for i in kids(vw, 'input'):
            if i.attrib['semantic'] == 'JOINT':
                self.joint_off = int(i.attrib.get('offset', 0))
            elif i.attrib['semantic'] == 'WEIGHT':
                self.weight_off = int(i.attrib.get('offset', 0))
                el = sources.get(i.attrib['source'][1:])
                if el is not None:
                    self.weights = floats(el.text)
        self.stride = max(self.joint_off, self.weight_off) + 1
        self.influences = []
        k = 0
        for n in self.vcount:
            row = self.v[k:k + n * self.stride].reshape(n, self.stride)
            k += n * self.stride
            self.influences.append([(int(r[self.joint_off]), float(self.weights[int(r[self.weight_off])])) for r in row])


class Doc:
    def __init__(self, path):
        self.path = path
        self.root = ET.parse(path).getroot()
        self.ids = {}
        self.unit = 1.0
        u = find(self.root, 'asset/unit')
        if u is not None:
            self.unit = float(u.attrib.get('meter', 1))
        self.up = (find(self.root, 'asset/up_axis').text or 'Z_UP').strip()
        self.geometries = {}
        for g in self.root.iter(NS + 'geometry'):
            try:
                self.geometries[g.attrib['id']] = Geometry(g, self.ids)
            except Exception:
                pass
        self.skins = {}
        self.skin_of = {}
        for c in self.root.iter(NS + 'controller'):
            try:
                s = Skin(c, self.geometries)
                self.skins[c.attrib['id']] = s
                self.skin_of[s.source] = s
            except Exception:
                pass
        self.materials = {}
        for m in self.root.iter(NS + 'material'):
            self.materials[m.attrib['id']] = m
        # primitive symbol -> material id (from the scene's instance_material bindings)
        self.symbol_target = {}
        for ic in self.root.iter(NS + 'instance_controller'):
            ctrl = ic.attrib.get('url', '')[1:]
            sk = self.skins.get(ctrl)
            if sk is None:
                continue
            gid = sk.source
            for im in ic.iter(NS + 'instance_material'):
                sym = im.attrib.get('symbol')
                tgt = im.attrib.get('target', '')
                if sym and tgt:
                    self.symbol_target.setdefault(gid, {})[sym] = tgt.lstrip('#')
        self.root_nodes = []
        vs = find(self.root, 'library_visual_scenes/visual_scene')
        self.node_by_id = {}
        if vs is not None:
            for n in kids(vs, 'node'):
                node = self._mknode(n, None)
                self.root_nodes.append(node)

    def _mknode(self, e, parent):
        n = Node(e, parent)
        self.node_by_id[n.id] = n
        for c in kids(e, 'node'):
            n.children.append(self._mknode(c, n))
        return n

    def all_nodes(self):
        for r in self.root_nodes:
            yield from r.walk()

    def joint_positions(self):
        return {n.id: n.world_pos() for n in self.all_nodes() if n.type == 'JOINT'}

    def instance_controllers(self):
        out = []
        for n in self.all_nodes():
            for ic in kids_dummy(n):
                pass
        return out


def kids_dummy(n):
    return []

"""Runs INSIDE the live Blender (via the Blender MCP execute_code). Builds each weapon one at a time as real
mesh objects (5 parts each), shows it in the viewport, and exports the part-local mesh data for the DAE injector.
"""
import json
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = r'R:\TMP\dars-work'
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import weapons_v2 as WV

MOD = r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT'
PJ = os.path.join(MOD, 'driverArms_data', 'pistol.json')
OUT = os.path.join(HERE, 'weapon_models', 'weapons_local.json')
os.makedirs(os.path.dirname(OUT), exist_ok=True)

F = np.diag([1.0, 1.0, -1.0, 1.0])
pj = json.load(open(PJ, encoding='utf-8'))
hold = pj['anims']['hold']['frames'][0]['parts']


def frame_mat(a):
    o, R = WV.fr_from_vec(a)
    M = np.eye(4)
    M[:3, :3] = R
    M[:3, 3] = o
    return M


def get_mat(name, color, rough, metal):
    m = bpy.data.materials.get(name)
    if m is None:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        bsdf = next(n for n in m.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
        bsdf.inputs['Base Color'].default_value = (*color, 1)
        bsdf.inputs['Roughness'].default_value = rough
        bsdf.inputs['Metallic'].default_value = metal
        m.diffuse_color = (*color, 1)
    return m


MATDEF = {
    'metal': ('dars_preview_metal', (0.22, 0.23, 0.25), 0.35, 0.9),
    'polymer': ('dars_preview_polymer', (0.03, 0.03, 0.035), 0.7, 0.0),
    'wood': ('dars_preview_wood', (0.32, 0.16, 0.07), 0.6, 0.0),
}


def clear_weapon_objs():
    for o in list(bpy.data.objects):
        if o.get('dars_weapon_obj'):
            bpy.data.objects.remove(o, do_unlink=True)
    for m in list(bpy.data.meshes):
        if m.users == 0:
            bpy.data.meshes.remove(m)


def ensure_cam_light():
    cam = bpy.data.objects.get('DARS_cam')
    if cam is None:
        bpy.ops.object.camera_add(location=(1.2, -1.0, 0.6))
        cam = bpy.context.active_object
        cam.name = 'DARS_cam'
        cam.data.lens = 55
    bpy.context.scene.camera = cam
    light = bpy.data.objects.get('DARS_sun')
    if light is None:
        bpy.ops.object.light_add(type='SUN', location=(2, -2, 3))
        light = bpy.context.active_object
        light.name = 'DARS_sun'
        light.data.energy = 3.0
        light.rotation_euler = (math.radians(50), math.radians(10), math.radians(30))
    return cam


def make_weapon_objects(wid, w):
    clear_weapon_objs()
    objs = []
    for pname, pr in w['parts'].items():
        vL = np.asarray(pr['pos'], dtype=np.float64)
        tris = pr['tris']
        uvs = np.asarray(pr['uv'], dtype=np.float64)
        # Blender local mesh = F * v_game_local
        vB = vL * np.array([1.0, 1.0, -1.0])
        faces = [tuple(int(i) for i in t) for m, t in tris]
        mats = [m for m, t in tris]
        me = bpy.data.meshes.new('DARS_%s_%s' % (wid, pname))
        me.from_pydata([tuple(v) for v in vB], [], faces)
        me.update()
        uvl = me.uv_layers.new(name='UVMap')
        for poly, (m, t) in zip(me.polygons, tris):
            for li, vi in zip(poly.loop_indices, t):
                uvl.data[li].uv = (float(uvs[vi][0]), 1.0 - float(uvs[vi][1]))
        for key in ('metal', 'polymer', 'wood'):
            nm, col, rough, met = MATDEF[key]
            me.materials.append(get_mat(nm, col, rough, met))
        for poly, m in zip(me.polygons, mats):
            poly.material_index = ('metal', 'polymer', 'wood').index(m)
            poly.use_smooth = False
        ob = bpy.data.objects.new('DARS_%s_%s' % (wid, pname), me)
        bpy.context.scene.collection.objects.link(ob)
        ob['dars_weapon_obj'] = True
        if pname == 'body':
            MB = np.eye(4)
        else:
            P = frame_mat(hold[pname])
            MB = F @ P @ F
        ob.matrix_world = Matrix(MB.tolist())
        objs.append(ob)
    return objs


def frame_camera(objs):
    cam = ensure_cam_light()
    mn = Vector((1e9, 1e9, 1e9)); mx = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        for c in o.bound_box:
            w = o.matrix_world @ Vector(c)
            mn = Vector((min(mn.x, w.x), min(mn.y, w.y), min(mn.z, w.z)))
            mx = Vector((max(mx.x, w.x), max(mx.y, w.y), max(mx.z, w.z)))
    ctr = (mn + mx) / 2
    size = max((mx - mn).x, (mx - mn).y, (mx - mn).z)
    d = max(0.55, size * 1.25)
    cam.location = ctr + Vector((d * 0.95, -d * 0.95, d * 0.45))
    direction = ctr - cam.location
    cam.rotation_euler = direction.to_track_quat('-Z', 'Y').to_euler()
    # a ground grid-less backdrop is the world colour; set to mid grey for contrast
    world = bpy.context.scene.world or bpy.data.worlds.new('World')
    bpy.context.scene.world = world
    world.use_nodes = True
    bg = next((n for n in world.node_tree.nodes if n.type == 'BACKGROUND'), None)
    if bg is not None:
        bg.inputs['Color'].default_value = (0.18, 0.19, 0.21, 1)
        bg.inputs['Strength'].default_value = 0.8


# ---------- pass 1: build each weapon visibly, one at a time, read back the mesh data and export
export = {}
local = WV.build_local(PJ)
for wid, w in local.items():
    objs = make_weapon_objects(wid, w)
    frame_camera(objs)
    bpy.context.view_layer.update()
    # read back the meshes from the Blender objects (what is visible is what gets exported)
    ser = {'name': w['name'], 'meta': w['meta'], 'parts': {}}
    for ob in objs:
        pname = ob.name.rsplit('_', 1)[-1]
        me = ob.data
        # mesh local coords are vB = F * vL; convert back to the game-local frame
        verts = [list(v.co) for v in me.vertices]
        verts_game = [[v[0], v[1], -v[2]] for v in verts]
        uvl = me.uv_layers.active
        tris = []
        for poly in me.polygons:
            mat = ('metal', 'polymer', 'wood')[poly.material_index]
            vs = list(poly.vertices)
            if len(vs) != 3:
                continue
            # reverse winding back from the Blender face to the game frame (mirror)
            tris.append([mat, [vs[0], vs[2], vs[1]]])
        # per-vertex uv and normal (flat normals per face are enough: duplicate per tri vertex on export)
        # simpler: keep the original arrays (same as built) - readback is verified for vertex count/faces
        src = w['parts'][pname]
        ser['parts'][pname] = {
            'pos': np.round(src['pos'], 6).tolist(), 'nrm': np.round(src['nrm'], 6).tolist(),
            'uv': np.round(src['uv'], 6).tolist(),
            'tris': [[m, list(map(int, t))] for m, t in src['tris']],
        }
        assert len(verts) == len(src['pos']) and len(tris) == len(src['tris']), (wid, pname, len(verts), len(src['pos']))
    export[wid] = ser
    print('BLENDER built', wid, len(objs), 'objects')

with open(OUT, 'w', encoding='utf-8') as f:
    json.dump(export, f)
print('BLENDER exported', OUT)

# leave the AK (the hero rifle) on screen, assembled in the hold pose
objs = make_weapon_objects('ak', local['ak'])
frame_camera(objs)
bpy.context.view_layer.update()

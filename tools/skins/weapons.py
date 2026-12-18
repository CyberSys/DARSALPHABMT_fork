"""Procedural weapon models for DARS, authored in the Blender frame:
   x right, y forward (barrel), z up, origin at the trigger / hand web, grip below (z < 0), centred on x = 0.

The DARS gun frame (from the mod's own pistol: tools/pistol) is x right, y forward, z DOWN - so the game
conversion is z_game = -z_blender (and the face winding is reversed to keep the outward normals).

Every weapon has the pistol's five moving parts so driverArms_data/pistol.json's animations apply:
   body (DarsGunBody - the gun frame), slide (DarsGunSlide), trigger (DarsGunTrigger),
   lever (DarsGunLever), mag (DarsGunMag).
The mesh of a moving part is stored in THAT part's local frame (the inverse of its hold frame from pistol.json),
exactly like the mod's pistol: the engine sets each DarsGun* bone to gun * hold_frame(part), which brings the
mesh back to the modelled position and then animates it from there.
"""
import json
import math
import os

import numpy as np

VERTS = []
NRMS = []
UVS = []
TRIS = []


def reset():
    global VERTS, NRMS, UVS, TRIS
    VERTS, NRMS, UVS, TRIS = [], [], [], []


def _add_quad(p0, p1, p2, p3, n, uvs=((0, 0), (1, 0), (1, 1), (0, 1)), mat='metal'):
    i = len(VERTS)
    for p, uv in zip((p0, p1, p2, p3), uvs):
        VERTS.append(p)
        NRMS.append(n)
        UVS.append(uv)
    TRIS.append((mat, (i, i + 1, i + 2)))
    TRIS.append((mat, (i, i + 2, i + 3)))


def box(x0, x1, y0, y1, z0, z1, mat='metal'):
    if z0 > z1:
        z0, z1 = z1, z0
    _add_quad((x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1), (0, 0, 1), mat=mat)   # top
    _add_quad((x0, y1, z0), (x1, y1, z0), (x1, y0, z0), (x0, y0, z0), (0, 0, -1), mat=mat)   # bottom
    _add_quad((x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1), (1, 0, 0), mat=mat)    # +x
    _add_quad((x0, y1, z0), (x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (-1, 0, 0), mat=mat)   # -x
    _add_quad((x0, y1, z0), (x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (0, 1, 0), mat=mat)    # +y
    _add_quad((x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (x0, y0, z0), (0, -1, 0), mat=mat)   # -y


def cyl_x(x0, x1, y, z, r, seg=14, mat='metal'):
    """A cylinder along X (for scopes / tubes): caps at x0 and x1."""
    for i in range(seg):
        a0 = 2 * math.pi * i / seg
        a1 = 2 * math.pi * (i + 1) / seg
        p0 = (x0, y + r * math.cos(a0), z + r * math.sin(a0))
        p1 = (x1, y + r * math.cos(a0), z + r * math.sin(a0))
        p2 = (x1, y + r * math.cos(a1), z + r * math.sin(a1))
        p3 = (x0, y + r * math.cos(a1), z + r * math.sin(a1))
        n = (0, math.cos((a0 + a1) / 2), math.sin((a0 + a1) / 2))
        _add_quad(p0, p1, p2, p3, n, ((i / seg, 0), (i / seg, 1), ((i + 1) / seg, 1), ((i + 1) / seg, 0)), mat)
    for x, sgn in ((x0, -1), (x1, 1)):
        i = len(VERTS)
        VERTS.append((x, y, z)); NRMS.append((sgn, 0, 0)); UVS.append((0.5, 0.5))
        for j in range(seg):
            a = 2 * math.pi * j / seg
            VERTS.append((x, y + r * math.cos(a), z + r * math.sin(a)))
            NRMS.append((sgn, 0, 0)); UVS.append((0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)))
        for j in range(seg):
            a, b = i + 1 + j, i + 1 + (j + 1) % seg
            TRIS.append((mat, (i, a, b) if sgn > 0 else (i, b, a)))


# --------------------------------------------------------------------------- the weapons (Blender frame)
# reference lines shared by all: bore centre z = +0.012 (game z = -0.012), receiver top z ~ +0.035,
# grip from z -0.015 down to -0.087 (like the pistol: grip y -0.08..0.015, trigger y 0.01..0.03)
BORE = 0.012


def grip(x=0.012, y0=-0.080, y1=0.012, z0=-0.087, z1=-0.012, mat='polymer'):
    box(-x, x, y0, y1, z0, z1, mat)


def trigger():
    box(-0.004, 0.004, 0.010, 0.028, -0.030, -0.002, 'metal')


def lever():
    box(-0.002, 0.002, -0.004, 0.016, 0.012, 0.024, 'metal')


# --- Combat Pistol (Desert Eagle-like)
def deagle_body():
    box(-0.014, 0.014, -0.080, 0.150, 0.000, 0.034, 'metal')
    grip(0.013, -0.080, 0.005, -0.087, -0.004, 'polymer')
    box(-0.008, 0.008, 0.150, 0.176, 0.004, 0.020, 'metal')        # muzzle end
    box(-0.010, 0.010, -0.078, -0.050, 0.034, 0.048, 'metal')      # rear sight
    box(-0.004, 0.004, 0.140, 0.150, 0.034, 0.048, 'metal')        # front sight


def deagle_slide():
    box(-0.015, 0.015, -0.080, 0.176, 0.022, 0.048, 'metal')


def deagle_mag():
    box(-0.008, 0.008, -0.066, -0.022, -0.082, -0.018, 'metal')


# --- Micro SMG (Micro Uzi-like)
def micro_body():
    box(-0.016, 0.016, -0.090, 0.220, -0.004, 0.038, 'metal')
    grip(0.012, -0.082, -0.002, -0.087, -0.004, 'polymer')
    box(-0.010, 0.010, 0.050, 0.072, -0.012, 0.006, 'metal')      # mag housing collar
    box(-0.007, 0.007, 0.220, 0.285, 0.005, 0.019, 'metal')       # barrel
    box(-0.010, 0.010, -0.090, -0.060, 0.038, 0.050, 'metal')     # rear sight
    box(-0.004, 0.004, 0.208, 0.222, 0.038, 0.052, 'metal')       # front sight
    box(-0.006, 0.006, -0.110, -0.090, -0.030, 0.030, 'metal')    # folded stock plate


def micro_slide():
    box(-0.005, 0.005, -0.010, 0.070, 0.036, 0.050, 'metal')      # bolt / cocking handle on top


def micro_mag():
    box(-0.009, 0.009, 0.044, 0.076, -0.215, -0.010, 'metal')


# --- SMG (MP5-like)
def mp5_body():
    box(-0.016, 0.016, -0.130, 0.330, -0.004, 0.038, 'metal')
    grip(0.012, -0.086, -0.004, -0.087, -0.004, 'polymer')
    box(-0.015, 0.015, 0.110, 0.230, -0.034, 0.006, 'polymer')    # handguard (under and round the barrel)
    box(-0.007, 0.007, 0.330, 0.405, 0.005, 0.019, 'metal')       # barrel
    box(-0.018, 0.018, -0.350, -0.130, -0.030, 0.030, 'polymer')  # stock
    box(-0.012, 0.012, -0.130, -0.060, 0.038, 0.052, 'metal')     # rear sight drum
    box(-0.006, 0.006, 0.320, 0.332, 0.036, 0.058, 'metal')       # front sight


def mp5_slide():
    box(-0.005, 0.005, -0.020, 0.070, 0.036, 0.050, 'metal')      # cocking handle


def mp5_mag():
    box(-0.010, 0.010, 0.042, 0.092, -0.125, -0.006, 'metal')
    box(-0.010, 0.010, 0.060, 0.108, -0.205, -0.116, 'metal')


# --- Assault Rifle (AK-like)
def ak_body():
    box(-0.016, 0.016, -0.160, 0.340, -0.010, 0.036, 'metal')
    grip(0.012, -0.088, -0.004, -0.087, -0.012, 'wood')
    box(-0.015, 0.015, 0.340, 0.600, -0.030, 0.030, 'wood')       # handguard
    box(-0.007, 0.007, 0.600, 0.705, 0.005, 0.019, 'metal')       # barrel
    box(-0.016, 0.016, -0.420, -0.160, -0.045, 0.034, 'wood')     # stock
    box(-0.012, 0.012, 0.300, 0.340, 0.036, 0.054, 'metal')       # rear sight
    box(-0.005, 0.005, 0.640, 0.680, 0.036, 0.068, 'metal')       # front sight
    box(-0.007, 0.007, 0.360, 0.500, 0.030, 0.042, 'metal')       # gas tube
    box(-0.009, 0.009, 0.680, 0.705, 0.004, 0.020, 'metal')       # muzzle brake


def ak_slide():
    box(-0.005, 0.005, 0.000, 0.060, 0.034, 0.052, 'metal')       # charging handle / bolt carrier


def ak_mag():
    box(-0.010, 0.010, 0.045, 0.110, -0.110, -0.008, 'metal')
    box(-0.010, 0.010, 0.060, 0.125, -0.210, -0.104, 'metal')
    box(-0.010, 0.010, 0.080, 0.145, -0.305, -0.204, 'metal')


# --- Assault Rifle (M4-like)
def m4_body():
    box(-0.015, 0.015, -0.160, 0.360, -0.010, 0.036, 'metal')
    grip(0.012, -0.086, -0.004, -0.087, -0.012, 'polymer')
    box(-0.014, 0.014, 0.360, 0.600, -0.030, 0.028, 'polymer')    # handguard
    box(-0.007, 0.007, 0.600, 0.705, 0.005, 0.019, 'metal')       # barrel
    box(-0.015, 0.015, -0.420, -0.160, -0.040, 0.034, 'polymer')  # stock
    box(-0.010, 0.010, 0.040, 0.150, 0.036, 0.056, 'metal')       # carry handle / rear sight
    box(-0.005, 0.005, 0.640, 0.670, 0.036, 0.072, 'metal')       # front sight triangle


def m4_slide():
    box(-0.005, 0.005, 0.010, 0.070, 0.034, 0.052, 'metal')


def m4_mag():
    box(-0.009, 0.009, 0.045, 0.105, -0.130, -0.008, 'metal')
    box(-0.009, 0.009, 0.050, 0.110, -0.225, -0.124, 'metal')


# --- Sniper Rifle
def sniper_body():
    box(-0.015, 0.015, -0.200, 0.400, -0.010, 0.036, 'polymer')
    grip(0.012, -0.088, -0.006, -0.087, -0.012, 'polymer')
    box(-0.013, 0.013, 0.400, 0.820, 0.003, 0.021, 'metal')       # barrel
    box(-0.016, 0.016, -0.470, -0.200, -0.055, 0.034, 'polymer')  # stock
    box(-0.011, 0.011, 0.920, 0.965, 0.004, 0.020, 'metal')       # muzzle brake
    # scope (axis z = 0.080)
    _scope()


def _scope():
    # tube along Y: build as a row of quads in the YZ plane
    r = 0.022
    cy, cz = 0.21, 0.080
    seg = 14
    for i in range(seg):
        a0 = 2 * math.pi * i / seg
        a1 = 2 * math.pi * (i + 1) / seg
        p0 = (r * math.cos(a0), 0.08, cz + r * math.sin(a0))
        p1 = (r * math.cos(a1), 0.08, cz + r * math.sin(a1))
        p2 = (r * math.cos(a1), 0.34, cz + r * math.sin(a1))
        p3 = (r * math.cos(a0), 0.34, cz + r * math.sin(a0))
        n = (math.cos((a0 + a1) / 2), 0, math.sin((a0 + a1) / 2))
        _add_quad(p0, p1, p2, p3, n, ((i / seg, 0), ((i + 1) / seg, 0), ((i + 1) / seg, 1), (i / seg, 1)), 'metal')
    # open tube (no end caps): the sight line looks straight through it
    # mounts
    box(-0.007, 0.007, 0.140, 0.165, 0.036, 0.062, 'metal')
    box(-0.007, 0.007, 0.270, 0.295, 0.036, 0.062, 'metal')


def sniper_slide():
    box(-0.007, 0.007, 0.020, 0.095, 0.034, 0.048, 'metal')       # bolt handle
    box(0.007, 0.045, 0.070, 0.085, 0.036, 0.050, 'metal')        # bolt knob (to the right)


def sniper_mag():
    box(-0.009, 0.009, 0.040, 0.095, -0.120, -0.010, 'metal')


# --- Combat Shotgun
def shotgun_body():
    box(-0.015, 0.015, -0.160, 0.300, -0.010, 0.036, 'metal')
    grip(0.012, -0.086, -0.006, -0.087, -0.012, 'wood')
    box(-0.015, 0.015, -0.440, -0.160, -0.050, 0.034, 'wood')     # stock
    box(-0.008, 0.008, 0.300, 0.665, 0.004, 0.020, 'metal')       # barrel
    box(-0.009, 0.009, 0.280, 0.620, -0.040, -0.022, 'metal')     # magazine tube under the barrel
    box(-0.004, 0.004, 0.630, 0.665, 0.034, 0.050, 'metal')       # bead sight


def shotgun_slide():
    box(-0.013, 0.013, 0.340, 0.445, -0.052, -0.004, 'wood')      # pump / forend


def shotgun_mag():
    box(-0.007, 0.007, 0.005, 0.060, -0.055, -0.012, 'metal')     # loading gate / shell in the tube


WEAPONS = [
    ('deagle', 'Combat Pistol', deagle_body, deagle_slide, deagle_mag,
     {'muzzleY': 0.176, 'muzzleZ': -0.012, 'rearY': -0.060, 'sightZ': 0.048, 'left': (0.0, -0.045, 0.028)}),
    ('micro', 'Micro SMG', micro_body, micro_slide, micro_mag,
     {'muzzleY': 0.285, 'muzzleZ': -0.012, 'rearY': -0.070, 'sightZ': 0.050, 'left': (0.0, 0.060, 0.030)}),
    ('mp5', 'SMG', mp5_body, mp5_slide, mp5_mag,
     {'muzzleY': 0.405, 'muzzleZ': -0.012, 'rearY': -0.020, 'sightZ': 0.050, 'left': (0.0, 0.170, 0.026)}),
    ('ak', 'Assault Rifle (AK)', ak_body, ak_slide, ak_mag,
     {'muzzleY': 0.705, 'muzzleZ': -0.012, 'rearY': -0.020, 'sightZ': 0.048, 'left': (0.0, 0.300, 0.024)}),
    ('m4', 'Assault Rifle (M4)', m4_body, m4_slide, m4_mag,
     {'muzzleY': 0.705, 'muzzleZ': -0.012, 'rearY': -0.020, 'sightZ': 0.050, 'left': (0.0, 0.300, 0.024)}),
    ('sniper', 'Sniper Rifle', sniper_body, sniper_slide, sniper_mag,
     {'muzzleY': 0.965, 'muzzleZ': -0.012, 'rearY': 0.020, 'sightZ': 0.080, 'left': (0.0, 0.340, 0.024)}),
    ('shotgun', 'Combat Shotgun', shotgun_body, shotgun_slide, shotgun_mag,
     {'muzzleY': 0.665, 'muzzleZ': -0.012, 'rearY': -0.020, 'sightZ': 0.050, 'left': (0.0, 0.390, 0.034)}),
]


def part_prim(fn):
    reset()
    fn()
    return {'pos': np.array(VERTS, dtype=np.float64), 'nrm': np.array(NRMS, dtype=np.float64),
            'uv': np.array(UVS, dtype=np.float64), 'tris': list(TRIS)}


def fr_from_vec(a):
    """pistol.json frame: origin xyz then x, y, z axes (3 each)."""
    return np.array(a[:3], dtype=np.float64), np.array(a[3:12], dtype=np.float64).reshape(3, 3)


def build_local(pistol_json_path, only=None):
    """Return {id: {name, meta, parts: {part: {pos, nrm, uv, tris}}}} with each part's vertices in its own
    DARS bone-local frame (game axes: x right, y forward, z down)."""
    pj = json.load(open(pistol_json_path, encoding='utf-8'))
    hold = pj['anims']['hold']['frames'][0]['parts']
    out = {}
    for wid, name, body, slide, magf, meta in WEAPONS:
        if only and wid not in only:
            continue
        prims = {'body': part_prim(body), 'slide': part_prim(slide), 'trigger': part_prim(trigger),
                 'lever': part_prim(lever), 'mag': part_prim(magf)}
        parts = {}
        for pname, pr in prims.items():
            vB, nB = pr['pos'], pr['nrm']
            # Blender frame -> game gun frame: z -> -z (mirror); reverse winding; negate nz
            vG = vB * np.array([1.0, 1.0, -1.0])
            nG = nB * np.array([1.0, 1.0, -1.0])
            tris = [(mat, (t[0], t[2], t[1])) for mat, t in pr['tris']]
            if pname == 'body':
                vL, nL = vG, nG
            else:
                o, R = fr_from_vec(hold[pname])
                vL = (R.T @ (vG - o).T).T
                nL = (R.T @ nG.T).T
                ln = np.linalg.norm(nL, axis=1); ln[ln < 1e-9] = 1.0
                nL = nL / ln[:, None]
            parts[pname] = {'pos': vL, 'nrm': nL, 'uv': pr['uv'], 'tris': tris}
        out[wid] = {'name': name, 'meta': meta, 'parts': parts}
    return out


def export_json(local, path):
    ser = {}
    for wid, w in local.items():
        ser[wid] = {'name': w['name'], 'meta': w['meta'], 'parts': {}}
        for pn, p in w['parts'].items():
            ser[wid]['parts'][pn] = {
                'pos': np.round(p['pos'], 6).tolist(),
                'nrm': np.round(p['nrm'], 6).tolist(),
                'uv': np.round(p['uv'], 6).tolist(),
                'tris': [[m, list(map(int, t))] for m, t in p['tris']],
            }
    with open(path, 'w', encoding='utf-8') as f:
        json.dump(ser, f)
    return path


if __name__ == '__main__':
    out = build_local(r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT\driverArms_data\pistol.json')
    export_json(out, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'weapon_models', 'weapons_local.json'))
    for wid, w in out.items():
        b = w['parts']['body']['pos']
        print('%-8s local body bounds x %.3f..%.3f y %.3f..%.3f z %.3f..%.3f  tris %d' % (
            wid, b[:, 0].min(), b[:, 0].max(), b[:, 1].min(), b[:, 1].max(), b[:, 2].min(), b[:, 2].max(),
            sum(len(t) - 2 for m, t in w['parts']['body']['tris'])))
        for pn in ('slide', 'trigger', 'lever', 'mag'):
            pp = w['parts'][pn]['pos']
            print('    %-8s bounds x %.3f..%.3f y %.3f..%.3f z %.3f..%.3f' % (pn, pp[:, 0].min(), pp[:, 0].max(), pp[:, 1].min(), pp[:, 1].max(), pp[:, 2].min(), pp[:, 2].max()))

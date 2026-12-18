import glob
import os
import re

import numpy as np
import dae_lib as D

M = np.array([[0.01, 0, 0, 0], [0, 0, -0.01, 0], [0, 0.01, 0, 0], [0, 0, 0, 1]])


def jname(s):
    return re.sub(r'^mixamorig\d*[_:]?', '', s)


JOBS = [('Adam', 'adam'), ('Alex', 'alex'), ('Brian', 'brian'), ('Bryce', 'bryce'), ('Chad', 'chad'), ('David', 'david'),
        ('Elizabeth', 'elizabeth'), ('GasMask', 'gasmask'), ('James', 'james'), ('Jody', 'jody'), ('Joe', 'joe'), ('Josh', 'josh'),
        ('Kate', 'kate'), ('Leonard', 'leonard'), ('Lewis', 'lewis'), ('Louise', 'louise'), ('Martha', 'martha'), ('Maynard', 'maynard'),
        ('Megan', 'megan'), ('Pete', 'pete'), ('Roth', 'roth'), ('Shannon', 'shannon'), ('Sophie', 'sophie'), ('Steve', 'steve'),
        ('Suzie', 'suzie'), ('SWAT', 'swat'), ('SwatGuy', 'swatguy'), ('X-Bot', 'xbot'), ('Y-Bot', 'ybot')]

for folder, key in JOBS:
    p = glob.glob(os.path.join(r'R:\TMP\3D\DAE', folder, '*.dae'))[0]
    d = D.Doc(p)
    nw = {jname(n.id): n.world for n in d.all_nodes() if n.type == 'JOINT'}
    # union of bind poses: each controller has its own joint subset/IBMs
    bind = {}
    for sk in d.skins.values():
        for nm, ibm in zip(sk.joint_names, sk.binds):
            j = jname(nm)
            bwp = np.linalg.inv(ibm)[:3, 3]
            bind.setdefault(j, []).append(bwp)
    # use the controller with the most joints
    sk = max(d.skins.values(), key=lambda s: len(s.joint_names))
    diffs = []
    for nm, ibm in zip(sk.joint_names, sk.binds):
        j = jname(nm)
        if j in nw:
            bwp = np.linalg.inv(ibm)[:3, 3]
            diffs.append((np.linalg.norm(bwp - nw[j][:3, 3]) * 0.01, j))
    diffs.sort(reverse=True)
    # mesh hands centroid in DARS space
    hp = []
    for gid, g in d.geometries.items():
        if 'hand' in gid.lower():
            pos = g.sources[g.vertex_pos_source].reshape(-1, 3)
            p2 = (M[:3, :3] @ pos.T).T + M[:3, 3]
            hp.append(p2)
    hc = np.vstack(hp).mean(0) if hp else np.zeros(3)
    rh_bind = np.linalg.inv(sk.binds[sk.joint_names.index([n for n in sk.joint_names if jname(n) == 'RightHand'][0])])[:3, 3] if any(jname(n) == 'RightHand' for n in sk.joint_names) else np.zeros(3)
    rh_bind = (M[:3, :3] @ rh_bind) + M[:3, 3]
    rh_node = (M[:3, :3] @ nw['RightHand'][:3, 3]) + M[:3, 3]
    print('%-10s maxdiff %.2fcm (%s) | RightHand node %s bind %s | handsmesh centroid %s' % (
        key, diffs[0][0], diffs[0][1], np.round(rh_node, 2), np.round(rh_bind, 2), np.round(hc, 2)))

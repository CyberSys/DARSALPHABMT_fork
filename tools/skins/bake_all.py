import glob
import json
import os
import sys
import time

import bake_skin
import add_weapons

SRC = r'R:\TMP\3D\DAE'
OUT = r'R:\TMP\dars-work\out'
MAXTEX = int(os.environ.get('MAXTEX', '1024'))

JOBS = [
    ('Adam', 'adam'), ('Alex', 'alex'), ('Brian', 'brian'), ('Bryce', 'bryce'), ('Chad', 'chad'),
    ('David', 'david'), ('Elizabeth', 'elizabeth'), ('GasMask', 'gasmask'), ('James', 'james'),
    ('Jody', 'jody'), ('Joe', 'joe'), ('Josh', 'josh'), ('Kate', 'kate'), ('Leonard', 'leonard'),
    ('Lewis', 'lewis'), ('Louise', 'louise'), ('Martha', 'martha'), ('Maynard', 'maynard'),
    ('Megan', 'megan'), ('Pete', 'pete'), ('Roth', 'roth'), ('Shannon', 'shannon'), ('Sophie', 'sophie'),
    ('Steve', 'steve'), ('Suzie', 'suzie'), ('SWAT', 'swat'), ('SwatGuy', 'swatguy'),
    ('X-Bot', 'xbot'), ('Y-Bot', 'ybot'),
]

only = sys.argv[1:]
for folder, key in JOBS:
    if only and key not in only:
        continue
    daes = glob.glob(os.path.join(SRC, folder, '*.dae'))
    if not daes:
        print(key, 'NO DAE')
        continue
    out = os.path.join(OUT, key)
    t = time.time()
    try:
        o, mats, tris = bake_skin.build(daes[0], key, out, MAXTEX)
        matsp = os.path.join(out, key + '.materials.json')
        with open(os.path.join(out, key + '.materials.json'), 'w', encoding='utf-8') as f:
            json.dump(mats, f, indent=1)
        add_weapons.inject(o, matsp, '/vehicles/common/driverArms/pistol/', prefix=key + '_')
        meta = {'character': key, 'meshPrefix': key + '_', 'meshes': tris, 'attire': {}, 'helmetBone': 'DarsHelmet',
                'extraBones': {'DarsHelmet': 'Head', 'LeftForeArmTwist': 'LeftForeArm', 'RightForeArmTwist': 'RightForeArm',
                               'DarsGunBody': 'RightHand', 'DarsGunSlide': 'RightHand', 'DarsGunTrigger': 'RightHand',
                               'DarsGunLever': 'RightHand', 'DarsGunMag': 'RightHand'},
                'clothesAlways': [], 'textures': {}, 'facing': [0, -1, 0], 'wristShift': {'walk': 0.0, 'drv': 0.0}}
        with open(os.path.join(out, key + '.json'), 'w', encoding='utf-8') as f:
            json.dump(meta, f, indent=1)
        sz = sum(os.path.getsize(os.path.join(dp, f)) for dp, dn, fn in os.walk(out) for f in fn) / 1e6
        print('%-10s ok  %5.1f MB  %5.1fs  %s' % (key, sz, time.time() - t, tris))
    except Exception as e:
        import traceback
        traceback.print_exc()
        print(key, 'FAIL', e)

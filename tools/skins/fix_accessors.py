import glob
import os
import re

mod = r'R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT\vehicles\common\driverArms'
targets = glob.glob(os.path.join(mod, 'skins', '*', '*.dae')) + glob.glob(os.path.join(mod, 'walker_skin', '*.dae'))
for p in targets:
    s = open(p, encoding='utf-8').read()
    before = s

    def fix(m):
        el = m.group(0)
        if 'param' in el:
            return el
        attrs = m.group(1)
        return '<accessor%s><param name="TRANSFORM" type="float4x4"/></accessor>' % attrs

    s = re.sub(r'<accessor\b([^>]*?\bstride="16"[^>]*?)/>', fix, s)
    s = re.sub(r'<accessor\b([^>]*?\bstride="16"[^>]*)>\s*</accessor>', fix, s)
    if s != before:
        open(p, 'w', encoding='utf-8').write(s)
        print('fixed', os.path.relpath(p, mod))

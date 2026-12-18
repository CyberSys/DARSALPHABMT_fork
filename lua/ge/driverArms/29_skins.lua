-- DARS add-on part 29: THE PLAYER'S OTHER CHARACTERS - the Mixamo models baked into the mod
-- (vehicles/common/driverArms/skins/<id>/<id>.dae, with their textures and <id>.materials.json).
-- Picked in Vehicle Config > Parts on the walker (Character: the driver, the racer, or one of these), worn in the
-- car and on foot. Each id is also the part's name: "driverArms_char_<id>".
-- The bake: tools/skins/bake_skin.py (Mixamo .dae -> the mod's skeleton, one mesh per part, the gun and the
-- helmet copied over).
SKD_SKINS = {
  { id = 'adam',       name = 'Adam (Mixamo)',        code = 'q' },
  { id = 'alex',       name = 'Alex (Mixamo)',        code = 'y' },
  { id = 'brian',      name = 'Brian (Mixamo)',       code = 'u' },
  { id = 'bryce',      name = 'Bryce (Mixamo)',       code = 'i' },
  { id = 'chad',       name = 'Chad (Mixamo)',        code = 'o' },
  { id = 'david',      name = 'David (Mixamo)',       code = 'p' },
  { id = 'elizabeth',  name = 'Elizabeth (Mixamo)',   code = 'a' },
  { id = 'gasmask',    name = 'Gas Mask (Mixamo)',    code = 'g' },
  { id = 'james',      name = 'James (Mixamo)',       code = 'j' },
  { id = 'jody',       name = 'Jody (Mixamo)',        code = 'k' },
  { id = 'joe',        name = 'Joe (Mixamo)',         code = 'l' },
  { id = 'josh',       name = 'Josh (Mixamo)',        code = 'm' },
  { id = 'kate',       name = 'Kate (Mixamo)',        code = 'n' },
  { id = 'leonard',    name = 'Leonard (Mixamo)',     code = 'b' },
  { id = 'lewis',      name = 'Lewis (Mixamo)',       code = 'c' },
  { id = 'louise',     name = 'Louise (Mixamo)',      code = 'd' },
  { id = 'martha',     name = 'Martha (Mixamo)',      code = 'e' },
  { id = 'maynard',    name = 'Maynard (Mixamo)',     code = 'f' },
  { id = 'megan',      name = 'Megan (Mixamo)',       code = 'r' },
  { id = 'pete',       name = 'Pete (Mixamo)',        code = 't' },
  { id = 'roth',       name = 'Roth (Mixamo)',        code = 'v' },
  { id = 'shannon',    name = 'Shannon (Mixamo)',     code = 'w' },
  { id = 'sophie',     name = 'Sophie (Mixamo)',      code = 'x' },
  { id = 'steve',      name = 'Steve (Mixamo)',       code = 'z' },
  { id = 'suzie',      name = 'Suzie (Mixamo)',       code = '0' },
  { id = 'swat',       name = 'SWAT (Mixamo)',        code = '1' },
  { id = 'swatguy',    name = 'SWAT Guy (Mixamo)',    code = '2' },
  { id = 'xbot',       name = 'X Bot (Mixamo)',       code = '3' },
  { id = 'ybot',       name = 'Y Bot (Mixamo)',       code = '4' },
}
SKD_SKIN_DIR = '/vehicles/common/driverArms/skins/'
SKD_SKIN_BY_ID = {}
SKD_SKIN_BY_SRC = {}
for _, s in ipairs(SKD_SKINS) do
  s.dir = SKD_SKIN_DIR .. s.id .. '/'
  s.dae = s.dir .. s.id .. '.dae'
  s.mats = s.dir .. s.id .. '.materials.json'
  s.meta = s.dir .. s.id .. '.json'
  SKD_SKIN_BY_ID[s.id] = s
  SKD_SKIN_BY_SRC[s.dae] = s
end

-- every weapon's meshes in the characters (34_pistol: WEAPONS; the pistol itself is dars_gun)
GUN_MESHES = { 'dars_gun', 'dars_gun_deagle', 'dars_gun_micro', 'dars_gun_mp5', 'dars_gun_ak', 'dars_gun_m4',
               'dars_gun_sniper', 'dars_gun_shotgun' }

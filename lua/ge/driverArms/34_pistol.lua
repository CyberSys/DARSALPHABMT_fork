-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 34: THE PISTOL, ON FOOT. Drawn / put away (next / previous weapon - bindable, on foot only),
-- held two-handed standing, one-handed on the move (the other arm left to the run), aimed (held: closer to the eye,
-- the view narrower), fired (a bullet from the muzzle to what the crosshair's on: a hole where it lands, glass
-- broken / a tyre let down on a car, the traffic near taking off), reloaded (15 a magazine, as many as you like).
-- The gun is the model's own pieces (vehicles/common/driverArms/pistol - tools/pistol) on his right hand, each
-- frame; its motion - held, the shot's kick, the two reloads - from driverArms_data/pistol.json: the gun where
-- the eye sees it, the hands on it, its parts. His arms are put there (13_bot pistolTargets).
local abs, min, max, sin, cos, rad, sqrt, pi = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi
local atan2 = math.atan2 or math.atan

PISTOL_MAG = 15                          -- rounds a magazine
PISTOL_FIRE_GAP = 0.12                   -- (s) a shot at most this often
PISTOL_RANGE = 300                       -- (m) how far a bullet goes
PISTOL_DRAW_CLIP = 'pdraw'               -- (the drawing animation - Drawing_Gun, tools/walker_bot_bake.py: his hand back to the hip, out, up)
PISTOL_DRAW_SPEED = 1.6                  -- (it played this much faster; putting away: it backwards, faster still)
PISTOL_HOLSTER_SPEED = 2.6
PISTOL_GRAB_T = 0.47                     -- (s into it: his hand at the holster - the gun in it from then on)
PISTOL_IK_FROM = 1.15                    -- (s into the clip, its time: the gun up out of the holster - from here the gun's own drawing animation)
PISTOL_GRAB_BLEND = 0.25                 -- (s: his arms over from the clip to the gun's own animation - and back, putting it away)
PISTOL_DRAW_ANIM_SPEED = 0.7             -- the gun's own drawing animation this fast (1 = as made - it's quick)
PISTOL_HOLSTER_ANIM_SPEED = 0.6          -- the gun's own putting-away animation this fast
PISTOL_ANIM_BLEND = 0.22                 -- (s: the draw, the putting away, the reloads eased into / out of the held pose)
PISTOL_BUSY_T = 0.12                     -- (s: off his hands for a roll / a fall, and back after)
PISTOL_AIM_T = 0.16                      -- (s) up to the eye / down again
PISTOL_ADS_DIST = 0.46                   -- (m) aiming: the gun's back sight this far ahead of the eye (his arms out near straight) ...
PISTOL_ADS_DROP = 0.006                  -- ... and this far below it (the sights on the line from the eye to the screen's middle)
PISTOL_BODY_MAX = 30                     -- (deg: the pistol out, his body never further round from where you look than this)
PISTOL_STAND_TURN = 15                   -- (deg: standing, he turns to follow once you look this far round)
PISTOL_ONE_HAND_V = 2.4                  -- (m/s) faster than this: one hand on it, the other arm runs
PISTOL_HOLES_MAX = 40                    -- bullet holes kept at once (the oldest go first)
PISTOL_HOLE_T = 180                      -- (s) a hole stays this long
PISTOL_FLASH_T = 0.05                    -- (s) the muzzle flash
PISTOL_DENT = 12.0                        -- (N s: a bullet's push on the car's nearest node - a small dent)
PISTOL_WINDSCREEN_HITS = 5               -- (a windscreen: cracked by the first, out after this many)
-- FINE TUNING, BY HAND (m, as he looks: right, forward, up - edit, then Ctrl+L): nudges on top of the poses
PISTOL_ADJ_HOLD = { 0, 0, 0 }            -- the gun held (and its animations, all moved with it)
PISTOL_ADJ_AIM = { -0.001, 0, 0 }             -- the gun aimed down the sights
PISTOL_ADJ_AIM_TURN = { -2, 0, -3 }       -- (deg) the aimed gun tipped up (+) / turned right (+) / rolled clockwise (+), about its back sight (muzzle 2 deg down)
PISTOL_ADJ_HOLD_TURN = { 0, 0, 0 }       -- (deg) the same, the gun held
PISTOL_ADJ_LEFT = { 0, 0, 0 }            -- his left hand on the gun, two-handed (not in the reloads)
PISTOL_ADJ_MAG = { 0, 0, 0 }             -- the magazine while it's in his left hand, reloading
-- THE KICK (each shot): the view thrown up and a little aside, settling back - fire quickly and it climbs; the
-- bullets wander off the crosshair, more from the hip, more the faster you fire
PISTOL_RECOIL_UP = 1.8                   -- (deg) the view up, each shot
PISTOL_RECOIL_SIDE = 0.6                 -- (deg) and to one side or the other, at random
PISTOL_RECOIL_BACK = 0.22                -- (s) it settles back
PISTOL_RECOIL_AIM_K = 0.8                -- aimed down the sights: the kick this much of it
PISTOL_SPREAD_AIM = 0.15                 -- (deg) bullets off the crosshair, aimed
PISTOL_SPREAD_HIP = 1.2                  -- (deg) from the hip
PISTOL_BLOOM = 0.7                       -- (deg) more, each shot fired in quick succession ...
PISTOL_BLOOM_MAX = 4.0                   -- ... up to this
PISTOL_BLOOM_BACK = 0.35                 -- (s) and settling back
PISTOL_REACH_K = 0.96                    -- (his arm this much of its full length at most - the gun no further out)
PISTOL_AIM_RMB = true                    -- (the right mouse button - the game's free look - aims too: M.onMouseLocked)
PISTOL_AIM_AS_POSED = false             -- (true: the aimed gun exactly as posed in Blender, off the crosshair as it was; false: its sights on it)
PISTOL_FOV_AIM = 0.78                    -- aiming: the view this much narrower
PISTOL_LOG = false

------------------------------------------------------------------------------- THE WEAPONS (GTA IV's set: WeaponInfo.xml - damage, rounds, rate,
-- range). One model per weapon (vehicles/common/driverArms/pistol: dars_gun_<id>_* meshes in the character, on
-- the same DarsGun bones, so every animation in pistol.json fits them); what differs: rounds, rate of fire, the
-- trigger's way (one shot a click, or held), pellets, range, how far off the crosshair, the kick, the sound, the
-- muzzle, the sights and the view when aiming.
WEAPONS = {
  { id = 'pistol', name = 'Pistol', mesh = 'dars_gun', mag = 15, gap = 0.12, auto = false, pellets = 1,
    range = 300, dmgK = 1.0, spreadAim = 0.15, spreadHip = 1.2, bloom = 0.7, bloomMax = 4.0,
    recoilUp = 1.8, recoilSide = 0.6, ads = 0.46, fov = 0.78, sfx = 'pistol_shot_', sfxN = 3, reloadK = 1.0 },
  { id = 'deagle', name = 'Combat Pistol', mesh = 'dars_gun_deagle', mag = 9, gap = 0.24, auto = false, pellets = 1,
    range = 300, dmgK = 1.6, spreadAim = 0.10, spreadHip = 1.7, bloom = 1.2, bloomMax = 6.0,
    recoilUp = 3.4, recoilSide = 1.0, ads = 0.46, fov = 0.74, sfx = 'pistol_shot_', sfxN = 3, reloadK = 1.15,
    muzzleY = 0.1736, muzzleZ = -0.014, rearY = -0.053, sightZ = 0.038 },
  { id = 'micro', name = 'Micro SMG', mesh = 'dars_gun_micro', mag = 30, gap = 0.075, auto = true, pellets = 1,
    range = 220, dmgK = 0.8, spreadAim = 0.55, spreadHip = 2.4, bloom = 0.5, bloomMax = 6.0,
    recoilUp = 1.3, recoilSide = 0.55, ads = 0.50, fov = 0.80, sfx = 'smg_shot_', sfxN = 3, reloadK = 1.1,
    muzzleY = 0.1278, muzzleZ = -0.0502, rearY = -0.07, sightZ = 0.095 },
  { id = 'mp5', name = 'SMG', mesh = 'dars_gun_mp5', mag = 30, gap = 0.085, auto = true, pellets = 1,
    range = 260, dmgK = 0.9, spreadAim = 0.35, spreadHip = 1.8, bloom = 0.45, bloomMax = 5.0,
    recoilUp = 1.5, recoilSide = 0.55, ads = 0.56, fov = 0.78, sfx = 'smg_shot_', sfxN = 3, reloadK = 1.0,
    muzzleY = 0.2602, muzzleZ = -0.0272, rearY = -0.045, sightZ = 0.067, left = { 0.0, 0.150, 0.020 } },
  { id = 'ak', name = 'Assault Rifle (AK)', mesh = 'dars_gun_ak', mag = 30, gap = 0.10, auto = true, pellets = 1,
    range = 350, dmgK = 1.3, spreadAim = 0.30, spreadHip = 2.2, bloom = 0.6, bloomMax = 6.0,
    recoilUp = 2.5, recoilSide = 0.9, ads = 0.60, fov = 0.72, sfx = 'rifle_shot_', sfxN = 2, reloadK = 1.05,
    muzzleY = 0.545, muzzleZ = -0.038, rearY = 0.20, sightZ = 0.085, left = { 0.0, 0.250, 0.012 } },
  { id = 'm4', name = 'Assault Rifle (M4)', mesh = 'dars_gun_m4', mag = 30, gap = 0.09, auto = true, pellets = 1,
    range = 360, dmgK = 1.2, spreadAim = 0.25, spreadHip = 1.9, bloom = 0.5, bloomMax = 5.0,
    recoilUp = 2.1, recoilSide = 0.7, ads = 0.60, fov = 0.72, sfx = 'rifle_shot_', sfxN = 2, reloadK = 1.0,
    muzzleY = 0.4961, muzzleZ = -0.035, rearY = -0.060, sightZ = 0.080, left = { 0.0, 0.270, 0.012 } },
  { id = 'sniper', name = 'Sniper Rifle', mesh = 'dars_gun_sniper', mag = 5, gap = 0.85, auto = false, pellets = 1,
    range = 1500, dmgK = 3.2, spreadAim = 0.02, spreadHip = 3.2, bloom = 1.0, bloomMax = 6.0,
    recoilUp = 6.5, recoilSide = 1.2, ads = 0.66, fov = 0.30, sfx = 'sniper_shot', sfxN = 1, reloadK = 1.2,
    muzzleY = 0.7283, muzzleZ = -0.041, rearY = 0.330, sightZ = 0.120, left = { 0.0, 0.450, 0.015 } },
  { id = 'shotgun', name = 'Combat Shotgun', mesh = 'dars_gun_shotgun', mag = 8, gap = 0.85, auto = false, pellets = 8,
    range = 60, dmgK = 0.5, spreadAim = 2.2, spreadHip = 4.5, bloom = 1.0, bloomMax = 6.0,
    recoilUp = 5.0, recoilSide = 1.6, ads = 0.60, fov = 0.82, sfx = 'shotgun_shot', sfxN = 1, reloadK = 1.25,
    muzzleY = 0.7185, muzzleZ = -0.0174, rearY = -0.010, sightZ = 0.040, left = { 0.0, 0.470, 0.015 } },
}
WEAPON_BY_ID = {}
for i, w_ in ipairs(WEAPONS) do WEAPON_BY_ID[w_.id] = i end
function wpnDef(G) return WEAPONS[(G and G.wi) or 1] or WEAPONS[1] end
function wpnCount() return #WEAPONS end
-- the barrel's data for this gun (pistol.json's, moved out to the weapon's muzzle)
function wpnBarrel(def, d)
  local b = d.barrel
  if not (def and def.muzzleY) then return b end
  return { dir = b.dir, up = b.up, muzzle = { b.muzzle[1], def.muzzleY, def.muzzleZ or b.muzzle[3] },
           rear = { b.rear[1], def.rearY or b.rear[2], b.rear[3] }, sightZ = def.sightZ or b.sightZ,
           muzzleFwd = def.muzzleY, rearFwd = def.rearY or b.rear[2] }
end
function pistolFovAim(w) local G = w and w.gun; return wpnDef(G).fov or PISTOL_FOV_AIM end
local DIR_ = '/vehicles/common/driverArms/pistol/'

pistol = pistol or { data = nil, objs = nil, holes = {}, flash = nil }
local P = pistol

local function data()
  if P.data == nil then
    local okR, d = pcall(jsonReadFile, DATA_DIR .. 'pistol.json')
    P.data = (okR and type(d) == 'table' and d.anims) and d or false
    if P.data then
      -- (when in each reload its sounds go: the old magazine out, the new one in, the slide let go - the empty
      -- one starts with it locked back)
      local function dist(p, q) return sqrt((p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2) end
      local hp = P.data.anims.hold.frames[1].parts
      for _, k in ipairs({ 'reloadT', 'reloadF' }) do
        local a = P.data.anims[k]
        local ev = {}
        local f1 = a.frames[1].parts
        local back = dist(f1.slide, hp.slide) > 0.02
        local magOut, magIn, slide
        for i, f in ipairs(a.frames) do
          local t = (i - 1) / 30
          local dm = dist(f.parts.mag, f1.mag)
          if not magOut and dm > 0.03 then magOut = t
          elseif magOut and not magIn and dm < 0.006 then magIn = t end
          if back and magIn and not slide and dist(f.parts.slide, hp.slide) < 0.005 then slide = t end
        end
        ev[#ev + 1] = { t = magOut or 0.4, s = 'pistol_reload_1' }
        ev[#ev + 1] = { t = magIn or a.dur * 0.6, s = 'pistol_reload_2' }
        if slide then ev[#ev + 1] = { t = slide, s = 'pistol_reload_3' } end
        a.events = ev
      end
      if PISTOL_LOG then log('I', logTag, 'Pistol: its motion read (' .. tostring(#P.data.anims.reloadT.frames) .. ' / ' .. tostring(#P.data.anims.reloadF.frames) .. ' reload frames)') end
    end
  end
  return P.data or nil
end

---------------------------------------------------------------- frames: origin + three axes
local function frOf(a) return { o = vec3(a[1], a[2], a[3]), x = vec3(a[4], a[5], a[6]), y = vec3(a[7], a[8], a[9]), z = vec3(a[10], a[11], a[12]) } end
local function frMul(A, B)            -- B given in A's frame -> in A's parent
  local function v(p) return A.x * p.x + A.y * p.y + A.z * p.z end
  return { o = A.o + v(B.o), x = v(B.x), y = v(B.y), z = v(B.z) }
end
local function frInv(A)
  local function v(p) return vec3(p:dot(A.x), p:dot(A.y), p:dot(A.z)) end
  return { o = v(A.o) * -1, x = vec3(A.x.x, A.y.x, A.z.x), y = vec3(A.x.y, A.y.y, A.z.y), z = vec3(A.x.z, A.y.z, A.z.z) }
end
local function frLerp(A, B, t)        -- (near enough between two close frames: axes blended, made square again)
  local x = (A.x + (B.x - A.x) * t):normalized()
  local y = A.y + (B.y - A.y) * t
  y = (y - x * y:dot(x)):normalized()
  return { o = A.o + (B.o - A.o) * t, x = x, y = y, z = x:cross(y) }
end
local function animFrame(key, t)
  local d = data()
  local a = d and d.anims[key]
  if not a then return nil end
  local f = t * 30
  local i0 = math.floor(f)
  if i0 >= a.n - 1 then return a.frames[a.n], a.frames[a.n], 0 end
  if i0 < 0 then return a.frames[1], a.frames[1], 0 end
  return a.frames[i0 + 1], a.frames[i0 + 2], f - i0
end
-- (an animation's frame eased toward the held pose's: its first / last moments - the draw's end, the putting away's
-- start, a reload's both - so the held pose and they meet without a jump)
local function packFr(F) return { F.o.x, F.o.y, F.o.z, F.x.x, F.x.y, F.x.z, F.y.x, F.y.y, F.y.z, F.z.x, F.z.y, F.z.z } end
local function mixFingers(A, B, t)
  if not (A and B) then return A or B end
  local o = {}
  for k, segs in pairs(A) do
    local sb = B[k]
    if sb then
      o[k] = {}
      for i, v in ipairs(segs) do
        local w_ = sb[i] or v
        local x, y, z = v[1] + (w_[1] - v[1]) * t, v[2] + (w_[2] - v[2]) * t, v[3] + (w_[3] - v[3]) * t
        local l = sqrt(x * x + y * y + z * z); if l < 1e-9 then l = 1 end
        o[k][i] = { x / l, y / l, z / l }
      end
    else o[k] = segs end
  end
  return o
end
local function mixFrame(A, B, t)
  local function fr(a, b) return packFr(frLerp(frOf(a), frOf(b), t)) end
  local parts = {}
  for k, v in pairs(A.parts or {}) do parts[k] = (B.parts and B.parts[k]) and fr(v, B.parts[k]) or v end
  return { gunView = fr(A.gunView, B.gunView), gunInR = fr(A.gunInR, B.gunInR), lInGun = fr(A.lInGun, B.lInGun), parts = parts,
           fR = t < 0.5 and A.fR or B.fR, fL = t < 0.5 and A.fL or B.fL }
end
local function animFrameB(key, t)
  local fa, fb, ft = animFrame(key, t)
  local d = data()
  if not (fa and d and key ~= 'hold') then return fa, fb, ft end
  local a = d.anims[key]
  local bl = PISTOL_ANIM_BLEND
  local k = 0
  if key == 'draw' then k = clampN((t - (a.dur - bl)) / bl, 0, 1)
  elseif key == 'shot' then k = clampN((t - (a.dur - PISTOL_SHOT_BLEND)) / PISTOL_SHOT_BLEND, 0, 1)
  elseif key == 'holster' then k = 1 - clampN(t / bl, 0, 1)
  else k = max(1 - clampN(t / bl, 0, 1), clampN((t - (a.dur - bl)) / bl, 0, 1)) end
  if k <= 0.001 then return fa, fb, ft end
  k = k * k * (3 - 2 * k)
  local cur = mixFrame(fa, fb, ft)
  cur.fR, cur.fL = ft < 0.5 and fa.fR or fb.fR, ft < 0.5 and fa.fL or fb.fL
  local m = mixFrame(cur, d.anims.hold.frames[1], k)
  if k < 0.5 then m.fR, m.fL = cur.fR, cur.fL end
  return m, m, 0
end
-- (the shot's kick eased out over its last moments - it ended a touch off the held and the gun jumped back)
PISTOL_SHOT_BLEND = 0.18
local ID_FR = { o = vec3(0, 0, 0), x = vec3(1, 0, 0), y = vec3(0, 1, 0), z = vec3(0, 0, 1) }
function shotFade(kick, t, dur)
  local k = clampN((t - ((dur or 0.28) - PISTOL_SHOT_BLEND)) / PISTOL_SHOT_BLEND, 0, 1)
  if k <= 0 then return kick end
  k = k * k * (3 - 2 * k)
  return frLerp(kick, ID_FR, k)
end
-- (a gun's frame in the view turned by the hand-tuned degrees - tip up, turn right, roll clockwise - about a point)
function turnGun(R, at, piv)
  if not at then return R end
  local tp, ty, tr = tonumber(at[1]) or 0, tonumber(at[2]) or 0, tonumber(at[3]) or 0
  if tp == 0 and ty == 0 and tr == 0 then return R end
  local function rot(v, ax, a_) local c, s_ = cos(a_), sin(a_); return v * c + ax:cross(v) * s_ + ax * (ax:dot(v) * (1 - c)) end
  for _, t in ipairs({ { vec3(1, 0, 0), rad(tp) }, { vec3(0, 0, -1), rad(ty) }, { vec3(0, 1, 0), rad(tr) } }) do
    if t[2] ~= 0 then R = { o = piv + rot(R.o - piv, t[1], t[2]), x = rot(R.x, t[1], t[2]), y = rot(R.y, t[1], t[2]), z = rot(R.z, t[1], t[2]) } end
  end
  return R
end
local function lerpFr(fa, fb, t, field, sub)
  local A = sub and fa[field][sub] or fa[field]
  local B = sub and fb[field][sub] or fb[field]
  if not (A and B) then return nil end
  return frLerp(frOf(A), frOf(B), t)
end

---------------------------------------------------------------- the weapon's state, per walker
local function playerWalker(player)
  local p = tonumber(player) or 0
  if darsPlayerIsRider and darsPlayerIsRider(p) then return nil end
  local okV, v = pcall(darsPlayerVeh, p)
  if not (okV and v) then return nil, nil end
  if not (walkerKind and walkerKind(v) == 'driver') then return nil, v end
  return walkers and walkers[v:getId()], v
end
local function gunOf(w)
  local G = w.gun
  if not G then
    G = { want = false, drawT = 0, drawK = 0, busyK = 0, aimK = 0, wi = 1, ammo = WEAPONS[1].mag, am = {}, shotT = 99, lastShot = -9, oneK = 0 }
    w.gun = G
  end
  if not G.wi then G.wi = 1 end
  if not G.ammo then G.ammo = WEAPONS[G.wi].mag end
  return G
end
function pistolDrawn(w) local G = w and w.gun; return G and (G.drawT or 0) > 0.01 and (G.busyK or 0) < 0.5 or false end
function pistolAimK(w) local G = w and w.gun; return (G and G.aimK or 0) * (G and G.drawK or 0) * (1 - (G and G.busyK or 0)) end
-- which of the gun's animations it's in now, and how far in: being put away, being drawn (from his hand at the
-- holster on), a reload, the shot's kick on the held, held
local function gunKey(G)
  local d = data()
  if not d then return 'hold', 0 end
  if G.holT and d.anims.holster then return 'holster', G.holT end
  if d.anims.draw and G.drawT >= PISTOL_GRAB_T and (G.drawT < PISTOL_IK_FROM - 1e-4 or (G.drawA or 0) < d.anims.draw.dur - 1e-3) then return 'draw', G.drawA or 0 end
  if G.reload then return G.reload.key, G.reload.t end
  if G.shotT < (d.anims.shot.dur or 0.28) then return 'shot', G.shotT end
  return 'hold', 0
end

local function sfx(w, name, vol)
  if botWalkerCmd then botWalkerCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.sfx then s.sfx(%q, %.2f, %.3f) end', name, vol or 1, 0.97 + math.random() * 0.06)) end
end

-- THE KEYS (bindable, no defaults): next / previous weapon (drawn: the next gun; put away: the last one out),
-- fire, aim (held), reload. On foot only. Past the last gun the next press puts it away, past the first the
-- previous one does - the old drawn <-> put away toggle, with the guns between.
local function selectWeapon(G, i)
  if i < 1 or i > #WEAPONS then return false end
  G.am = G.am or {}
  G.trigger = false
  G.am[G.wi] = G.ammo
  G.wi = i
  G.ammo = G.am[i] or WEAPONS[i].mag
  G.reload, G.shotT, G.bloom, G.kickP, G.kickY = nil, 99, nil, nil, nil
  if PISTOL_LOG then log('I', logTag, 'Weapon: ' .. WEAPONS[i].name .. ' (' .. tostring(G.ammo) .. '/' .. tostring(WEAPONS[i].mag) .. ')') end
  return true
end
local function toggleGun(dir, player)
  local w = playerWalker(player)
  if not w or not data() then return end
  local G = gunOf(w)
  dir = dir or 1
  if not G.want then
    G.want = true
    G.ammo = G.am[G.wi] or WEAPONS[G.wi].mag
    -- (an emote going: over - the hands are the gun's now)
    if w.emote then w.emote, w.emoteArm, w.fingerCurl, w.handShape, w.pointAim = nil, nil, nil, nil, nil end
    if PISTOL_LOG then log('I', logTag, 'Weapon: drawn - ' .. wpnDef(G).name) end
  elseif not selectWeapon(G, G.wi + dir) then
    G.am = G.am or {}
    G.am[G.wi] = G.ammo
    G.want, G.reload, G.aimHeld, G.trigger = false, nil, false, false
    if PISTOL_LOG then log('I', logTag, 'Weapon: put away') end
  end
end
function M.weaponNext(player) toggleGun(1, player) end
function M.weaponPrev(player) toggleGun(-1, player) end
-- the mouse wheel (an axis: each notch a value, + or -): a notch either way - next / previous weapon; notches close
-- together (one flick of the wheel) count once
function M.weaponScroll(v, player)
  local p = tonumber(player) or 0
  v = tonumber(v) or 0
  if math.abs(v) < 1e-3 then return end
  local now = os.clock()
  P.scrollT = P.scrollT or {}
  if P.scrollT[p] and now - P.scrollT[p] < 0.2 then P.scrollT[p] = now; return end
  P.scrollT[p] = now
  toggleGun(v > 0 and 1 or -1, p)
end
function M.weaponAim(down, player)
  local w = playerWalker(player)
  if PISTOL_LOG then log('I', logTag, 'Pistol: the aim key ' .. tostring(down) .. (w and '' or ' (not on foot)')) end
  if not w then return end
  gunOf(w).aimHeld = down == true or down == 1
end
-- (the right mouse button: the game's own - held, it locks the mouse to turn the view (free look, first person);
-- the game tells every extension when - aiming goes along with it, the gun drawn)
function M.onMouseLocked(locked)
  P.mouseLocked = locked == true
  if PISTOL_LOG then
    local w = playerWalker()
    if w and w.gun and w.gun.want then log('I', logTag, 'Pistol: the view ' .. (P.mouseLocked and 'held (right mouse) - aiming' or 'let go')) end
  end
end
local function startReload(w, G)
  local def = wpnDef(G)
  if G.reload or G.ammo >= def.mag then return end
  local key = (G.ammo > 0) and 'reloadT' or 'reloadF'
  G.reload = { key = key, t = 0, ev = 1, rate = def.reloadK or 1 }
  if PISTOL_LOG then log('I', logTag, 'Weapon: reloading ' .. def.name .. ' (' .. (G.ammo > 0 and (G.ammo .. ' left in it') or 'empty') .. ')') end
end
function M.weaponReload(player)
  local w = playerWalker(player); if not w then return end
  local G = gunOf(w)
  if G.ready and G.busyK < 0.5 then startReload(w, G) end
end
local function tryFire(w, G)
  local wd = wpnDef(G)
  if not (G.ready and G.busyK < 0.5) or G.reload then return end
  local now = os.clock()
  if now - G.lastShot < wd.gap then return end
  if G.ammo <= 0 then
    if not G.drySaid or now - G.drySaid > 0.4 then G.drySaid = now; sfx(w, 'pistol_reload_3', 0.35) end
    startReload(w, G)
    return
  end
  G.lastShot, G.shotT, G.ammo = now, 0, G.ammo - 1
  G.fireNow = true                                                -- (done in pistolFrame, with the gun where it is)
end
function M.weaponFire(down, player)
  local w = playerWalker(player); if not w then return end
  local G = gunOf(w)
  if down == false or down == 0 then G.trigger = false; return end
  G.trigger = true
  if wpnDef(G).auto then return end                              -- (a held trigger: pistolFrame keeps it going)
  tryFire(w, G)
end

---------------------------------------------------------------- where the eye looks: the crosshair's point
local function camRay(player)
  local p = tonumber(player) or 0
  local cp, cq = darsCamPos(p), darsCamQuat(p)
  if not (cp and cq) then
    local okP, cp0 = pcall(core_camera.getPosition)
    local okQ, cq0 = pcall(core_camera.getQuat)
    if not (okP and cp0 and okQ and cq0) then return nil end
    cp, cq = cp0, cq0
  end
  local o = vec3(cp.x, cp.y, cp.z)
  local f = quat(cq) * vec3(0, 1, 0)
  return o, f:normalized()
end
-- the nearest car along a ray (its own mesh - 14_climb vehMeshRay), and how far
local function rayCars(o, d, len, skip)
  local best, bestId, bestN, bestTri
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, vid = pcall(function() return v:getId() end)
    -- (not a walking character's walker - ours, or another player's (his body's hit zones take the bullet - 35_health))
    local okJ, jb = pcall(function() return v:getJBeamFilename() end)
    if okI and vid and vid ~= skip and not (walkers and walkers[vid]) and not (okJ and tostring(jb):lower() == 'unicycle') then
      local okP, vp = pcall(function() return vec3(v:getPositionXYZ()) end)
      if okP and vp then
        -- (only one near the line: within its own size of it)
        local rel = vp - o
        local along = rel:dot(d)
        local okR, rad_ = pcall(function() local bb = v:getSpawnWorldOOBB(); return bb and bb:getHalfExtents():length() end)
        local r = (okR and rad_) or 4
        if along > -r and along < len + r and (rel - d * along):length() < r + 0.5 and vehMeshRay then
          local okH, t = pcall(vehMeshRay, vid, o, d, len)
          if okH and t and (not best or t < best) then best, bestId, bestN, bestTri = t, vid, vehMeshRayN, vehMeshRayTri end
        end
      end
    end
  end
  return best, bestId, bestN, bestTri
end
local function aimPoint(w)
  local o, d = camRay(w and w.player or 0)
  if not o then return nil end
  local range = (w and w.gun and wpnDef(w.gun).range) or PISTOL_RANGE
  -- (from level with him on: nothing between the camera and him - third person, behind him - counts)
  local skip = w.refPos and max(0, (w.refPos - o):dot(d)) or 0
  o = o + d * skip
  local hs = castRayStatic(o, d, range) or range
  local hc = rayCars(o, d, min(hs, range), w.vid)
  local t = hc and min(hc, hs) or hs
  local hb = healthRayNearest and healthRayNearest(o, d, t, w)       -- (someone in the way - 35_health)
  if hb and hb < t then t = hb end
  return o + d * max(t, 0.5)
end

-- the left hand's grip (the gun's frame): the right palm mirrored across the gun's side-to-side (its x), then
-- down, out to the left and a little forward - under and round the right; its fingers mirrored too
PISTOL_GRIP_L_THUMB = { 0.012, -0.022, 0.0 }   -- (m from the right thumb's root - left, up, along the barrel: just under it)
PISTOL_TWO_IN, PISTOL_TWO_OUT = 0.08, 0.05   -- (m: two-handed, the gun this much more to his middle and out from him)
PISTOL_GRIP_L_DOWN = 35                  -- (deg: the left hand's knuckles this far below the barrel's line)
function pistolGripL(fa, fb, ft)
  -- THE SUPPORT HAND, laid on the gun (its barrel's own frame - left, up, along it): its thumb's root just under the
  -- right hand's thumb, along the left of the grip, pointing up the barrel; its palm on the right hand's fingers,
  -- turned to the gun; its knuckles forward and down, round the front of the grip under the trigger guard - the
  -- wrist straight on a forearm coming up to it from below and behind
  local d = data()
  local bm = d.barrel
  local F_ = vec3(bm.dir[1], bm.dir[2], bm.dir[3]):normalized()
  local U_ = vec3(bm.up[1], bm.up[2], bm.up[3]); U_ = (U_ - F_ * U_:dot(F_)):normalized()
  local L_ = U_:cross(F_):normalized()
  local function gb(l, u, f) return L_ * l + U_ * u + F_ * f end
  -- (the right thumb's root, where the right hand has it: its palm, the model's own hand - 4.5 cm out along it,
  -- 4.4 cm to the index side, 1.9 cm off the palm)
  local R = frInv(lerpFr(fa, fb, ft, 'gunInR'))
  local rThumb = R.o + R.x * 0.045 - R.y * 0.044 + R.z * 0.019
  local t = PISTOL_GRIP_L_THUMB
  local thumb = rThumb + gb(t[1], t[2], t[3])
  local dn = rad(PISTOL_GRIP_L_DOWN)
  local a = (F_ * cos(dn) - U_ * sin(dn)):normalized()             -- (wrist -> knuckles: forward, down)
  local b = (U_ * -cos(dn) - F_ * sin(dn)):normalized()             -- (index -> little finger: down, back)
  local c = a:cross(b)                                              -- (= its left: the left palm faces the other way, at the grip)
  -- (its wrist from its thumb's root: the left hand's own shape - out along it, to the index side, off the palm)
  local o = thumb - a * 0.045 + b * 0.044 + c * 0.019
  local f = {}
  for nm, segs in pairs(fa.fR or {}) do
    local s_ = {}
    for j, dd in ipairs(segs) do
      -- (the right hand's grip, mirrored: its x, y kept, its z - out of the palm - turned)
      s_[j] = { dd[1], dd[2], -dd[3] }
    end
    f[nm] = s_
  end
  -- (the thumb straight up the side of the gun, under the right one)
  local function inPalm(v_) return { v_:dot(a), v_:dot(b), v_:dot(c) } end
  local th = (F_ * 0.8 - b * 0.3 - L_ * 0.1):normalized()
  f.Thumb = { inPalm((F_ * 0.4 - b * 0.6):normalized()), inPalm(th), inPalm((F_ + U_ * 0.05):normalized()) }
  return { o = o, x = a, y = b, z = c, f = f }
end

-- THE HELD POSES (posed on the character in Blender - pistol.json pose.two / pose.one, tools: the poses' frames):
-- the gun where the eye sees it, the right palm on it, the left palm on it, the fingers - two-handed standing,
-- one-handed on the move, eased between. The animations' own frames (the reloads, the shot) laid on top as their
-- change from their own held frame
local function poseHold(G)
  local d = data()
  local ps = d and d.pose
  if not (ps and ps.two and ps.one) then return nil end
  local k = clampN(G.oneK or 0, 0, 1)
  local gv = frLerp(frOf(ps.two.gunView), frOf(ps.one.gunView), k)
  local ir = frLerp(frOf(ps.two.gunInR), frOf(ps.one.gunInR), k)
  local fR = k > 0.5 and ps.one.fR or ps.two.fR
  -- (aiming: the right hand's hold as posed for it - pose.aim)
  local ak = clampN(G.aimK or 0, 0, 1)
  if ps.aim and ak > 0.001 then ir = frLerp(ir, frOf(ps.aim.gunInR), ak); if ak > 0.5 then fR = ps.aim.fR end end
  return gv, ir, fR, ps.two
end
-- (the gun in his right palm now: the pose's, with the animation's change from its held frame)
function pistolInR(G, fa, fb, ft)
  local d = data()
  local _, ir = poseHold(G)
  local cur = lerpFr(fa, fb, ft, 'gunInR')
  if not ir then return cur end
  return frMul(ir, frMul(frInv(frOf(d.anims.hold.frames[1].gunInR)), cur))
end

---------------------------------------------------------------- HIS ARMS: where the gun goes and where his hands go on it
-- (called from 13_bot's pose, his bones in the walker's frame - H positions, w.L / w.B / w.U axes from w.refPos)
-- returns { Right = { o, a, b, k, f }, Left = {...} }: each wrist's place, its palm's axes (a: wrist -> middle
-- knuckle, b: index -> pinky knuckle), how much of it, the fingers' segment ways (palm axes)
function pistolTargets(w, B, H, Q, g)
  local G = w.gun
  if not G or G.drawT <= 0 then return nil end
  local kHand = G.drawK * (1 - G.busyK)
  local vis = G.drawT >= PISTOL_GRAB_T and G.busyK < 0.5
  if kHand <= 0.001 and not vis then return nil end
  local d = data()
  if not d or not (w.refPos and w.L and w.B) then return nil end
  local up = w.U or vec3(0, 0, 1)
  local function toLocal(p) local q = p - w.refPos; return vec3(q:dot(w.L), q:dot(w.B), q:dot(up)) end
  local function dirLocal(v) return vec3(v:dot(w.L), v:dot(w.B), v:dot(up)) end
  local iH = B.idx.Head
  if not iH then return nil end
  -- the eye, and the way he looks: at the crosshair's point (third person: from his eye, not the camera)
  local by = g.bodyYaw or 0
  local fwdB = vec3(math.sin(by), -math.cos(by), 0)
  local eye = H[iH] + vec3(0, 0, 0.08) + fwdB * 0.09
  -- (first person: the eye IS the camera - aiming, the sights go where the screen's middle is)
  local fpNow = w.fpCamT and os.clock() - w.fpCamT < 0.3
  local P_ = G.aimP and toLocal(G.aimP) or nil
  local fwd = P_ and (P_ - eye) or fwdB
  -- (first person: the camera's way THIS frame - the game's camera is updated before the mod's pre-render, so it's
  -- already where it'll be drawn from. Before: the way it was read at the end of last frame - turning, the gun was
  -- posed a frame behind the view and slid off the crosshair the faster you turned)
  if fpNow then
    -- (the way you were looking as the camera last ran - before it was put on the gun: 12_walker walkCamApply)
    if w.camWantF and os.clock() - (w.camWantT or -9) < 0.25 then fwd = dirLocal(w.camWantF)
    else
      local okC, _, cf = pcall(camRay)
      if okC and cf then fwd = dirLocal(cf) elseif G.camF then fwd = dirLocal(G.camF) end
    end
  end
  -- (first person: the eye as the first-person camera puts it - on his head as it's drawn THIS frame, not where the
  -- camera was last frame: running, a frame's lag set the sights bobbing off the screen's middle. Aiming, the camera
  -- then goes where the gun's sights put it - pistolAdsEye)
  if fpNow then
    local fh = vec3(fwd.x, fwd.y, 0)
    fh = fh:length() > 1e-4 and fh:normalized() or fwdB
    eye = H[iH] + vec3(0, 0, WALK_FP_UP or 0.08) + fh * (WALK_FP_FWD or 0.10)
  end
  if fwd:length() < 0.3 then fwd = fwdB end
  fwd = fwd:normalized()
  G.poseFwdW = w.L * fwd.x + w.B * fwd.y + (w.U or vec3(0, 0, 1)) * fwd.z
  G.poseT = os.clock()
  -- (never pointed round behind him: at most out past his side)
  local ahead = fwd:dot(fwdB)
  if ahead < -0.2 then fwd = (fwd + fwdB * (-0.2 - ahead)):normalized() end
  local right = fwd:cross(vec3(0, 0, 1))
  if right:length() < 1e-3 then right = fwdB:cross(vec3(0, 0, 1)) end
  right = right:normalized()
  local upv = right:cross(fwd):normalized()
  local view = { o = eye, x = right, y = fwd, z = upv }
  -- the gun in the view: held (or drawn / put away / a reload, as their frames have it - the shot's kick on top of
  -- the held), aiming: at the eye
  local key, t = gunKey(G)
  if key == 'shot' then key, t = 'hold', 0 end
  local fa, fb, ft = animFrameB(key, t)
  if not fa then return nil end
  local oneK = G.oneK or 0
  local hv, _, hfR, two = poseHold(G)
  local gunV = lerpFr(fa, fb, ft, 'gunView')
  if hv then gunV = frMul(hv, frMul(frInv(frOf(d.anims.hold.frames[1].gunView)), gunV)) end
  -- (the hand-tuned turn of the gun held - PISTOL_ADJ_HOLD_TURN: about its own middle)
  gunV = turnGun(gunV, PISTOL_ADJ_HOLD_TURN, gunV.o)
  -- (the shot's kick, on top: its frames against its first - eased out over its last moments, no jump back)
  if key == 'hold' and G.shotT < (d.anims.shot.dur or 0.28) then
    local sa, sb, st = animFrame('shot', G.shotT)
    local s0 = frOf(d.anims.shot.frames[1].gunView)
    local kick = shotFade(frMul(frInv(s0), lerpFr(sa, sb, st, 'gunView')), G.shotT, d.anims.shot.dur)
    gunV = frMul(gunV, kick)
    fa, fb, ft = sa, sb, st
  end
  -- aiming: the barrel along the view, its back sight at the eye
  local def = wpnDef(G)
  local aimK = (key == 'hold') and G.aimK or 0
  if aimK > 0.001 then
    local b = wpnBarrel(def, d)
    local bd, bu = vec3(b.dir[1], b.dir[2], b.dir[3]), vec3(b.up[1], b.up[2], b.up[3])
    local bx = bd:cross(bu):normalized()
    -- (the gun's axes such that its barrel is the view's y, its up the view's z)
    local inG = { x = bx, y = bd, z = bu }                         -- (view axes in gun terms)
    local R = { o = vec3(0, 0, 0), x = vec3(inG.x.x, inG.y.x, inG.z.x), y = vec3(inG.x.y, inG.y.y, inG.z.y), z = vec3(inG.x.z, inG.y.z, inG.z.z) }
    -- (the back sight: on the bore's own line - straight back from the muzzle - at the sights' height above it; the
    -- back corner of the slide sat to one side of the bore and set the gun aside off the middle)
    local mz = vec3(b.muzzle[1], b.muzzle[2], b.muzzle[3])
    local rr = vec3(b.rear[1], b.rear[2], b.rear[3])
    local rear = mz + bd * (rr - mz):dot(bd) + bu * ((b.sightZ or 0) - mz:dot(bu))
    local want = vec3(0, def.ads or PISTOL_ADS_DIST, -PISTOL_ADS_DROP)
    local function rv(p) return R.x * p.x + R.y * p.y + R.z * p.z end
    R.o = want - rv(rear)
    -- (as posed for aiming in its own scene, its camera the eye - pose.aim: as far out as posed, its sights put on
    -- the screen's middle - the pose itself had the gun a little low, left and tipped down, off the crosshair; the
    -- hands keep their hold on it as posed)
    if d.pose and d.pose.aim then
      local pg = frOf(d.pose.aim.gunView)
      local function pv(p) return pg.o + pg.x * p.x + pg.y * p.y + pg.z * p.z end
      local dist = PISTOL_AIM_AS_POSED and nil or pv(rear).y
      if PISTOL_AIM_AS_POSED then R = pg
      else R.o = vec3(0, dist, -PISTOL_ADS_DROP) - rv(rear) end
    end
    if G.shotT < (d.anims.shot.dur or 0.28) then
      local sa, sb, st = animFrame('shot', G.shotT)
      local s0 = frOf(d.anims.shot.frames[1].gunView)
      R = frMul(R, shotFade(frMul(frInv(s0), lerpFr(sa, sb, st, 'gunView')), G.shotT, d.anims.shot.dur))
    end
    -- (the hand-tuned tip / turn of the aimed gun - PISTOL_ADJ_AIM_TURN: about its back sight)
    R = turnGun(R, PISTOL_ADJ_AIM_TURN, R.o + R.x * rear.x + R.y * rear.y + R.z * rear.z)
    gunV = frLerp(gunV, R, aimK)
    G.aimR = R
  end
  -- (the hand-tuned nudges: held, aimed - PISTOL_ADJ_*)
  do
    local function adj(t) return vec3(tonumber(t and t[1]) or 0, tonumber(t and t[2]) or 0, tonumber(t and t[3]) or 0) end
    local o = adj(PISTOL_ADJ_HOLD) * (1 - aimK) + adj(PISTOL_ADJ_AIM) * aimK
    if o:length() > 1e-6 then gunV = { o = gunV.o + o, x = gunV.x, y = gunV.y, z = gunV.z } end
    -- (where the eye is to the gun, aimed - the nudge counted: the camera, following the gun, keeps where the eye
    -- was, so the nudge shows against the crosshair; before, the camera went with it and it showed nothing)
    if aimK > 0.001 and G.aimR then
      local R = G.aimR
      G.eyeInGun = frInv({ o = R.o + adj(PISTOL_ADJ_AIM), x = R.x, y = R.y, z = R.z }).o
    else G.eyeInGun = nil end
  end
  G.viewAx = view
  local gun = frMul(view, gunV)
  local dk = kHand
  -- the hands on it
  local out = {}
  local palmR = frMul(gun, frInv(pistolInR(G, fa, fb, ft)))
  -- (out of his right arm's reach - aiming, arms out: the gun only as far as his hand gets, so the left hand's put
  -- on it there, not on the gun where it was wanted - it sat out ahead of the right)
  local iS, iE, iWr = B.idx.RightArm, B.idx.RightForeArm, B.idx.RightHand
  if iS and iE and iWr and H[iS] and H[iE] and H[iWr] then
    local reach = ((H[iE] - H[iS]):length() + (H[iWr] - H[iE]):length()) * PISTOL_REACH_K
    -- (brought back along the line of sight: the sights stay on the screen's middle)
    for _ = 1, 12 do
      local over = (palmR.o - H[iS]):length() - reach
      if over <= 0 or reach < 0.1 then break end
      local corr = view.y * -min(over + 0.002, 0.05)
      gun = { o = gun.o + corr, x = gun.x, y = gun.y, z = gun.z }
      palmR = { o = palmR.o + corr, x = palmR.x, y = palmR.y, z = palmR.z }
    end
  end
  out.Right = { o = palmR.o, a = palmR.x, b = palmR.y, k = dk, f = (key ~= 'hold' and fa.fR) or hfR or fa.fR, fk = vis and 1 or 0 }
  -- THE LEFT HAND: held, on the grip as posed (standing - on the move it's left to the run); drawn, put away,
  -- reloading: where the animation has it - to his hip for the magazine and back - eased over from the grip
  local twoK = (1 - oneK)
  local gripL
  if two then gripL = frOf(two.lInGun); gripL.f = two.fL else gripL = pistolGripL(fa, fb, ft) end
  -- (aiming: the left hand's hold as posed for it)
  local pa = d.pose and d.pose.aim
  if pa and aimK > 0.001 then
    local fl0 = gripL.f
    gripL = frLerp(gripL, frOf(pa.lInGun), aimK); gripL.f = aimK > 0.5 and pa.fL or fl0
  end
  -- (a rifle / SMG / shotgun: the left hand further out, on its foregrip - the pistol's grip pose, moved there;
  -- the reload and the drawing keep their own animation's hand)
  local lg = def.left
  if lg and (key == 'hold' or (aimK > 0.5)) then
    gripL = { o = vec3(tonumber(lg[1]) or 0, tonumber(lg[2]) or 0, tonumber(lg[3]) or 0), x = gripL.x, y = gripL.y, z = gripL.z, f = gripL.f }
  end
  local dataL = (key ~= 'hold') and lerpFr(fa, fb, ft, 'lInGun') or nil
  G.lAnimK = (G.lAnimK or 0) + clampN((dataL and 1 or 0) - (G.lAnimK or 0), -(G.dtL or 0.016) / 0.15, (G.dtL or 0.016) / 0.15)
  local wData = dataL and G.lAnimK or 0
  local inGun = gripL
  local fL = gripL.f
  if wData > 0.001 then inGun = frLerp(gripL, dataL, wData); if wData > 0.5 then fL = fa.fL end end
  local kL = dk * dk * max(twoK, wData)
  if kL > 0.001 then
    local palmL = frMul(gun, inGun)
    local al = PISTOL_ADJ_LEFT
    if al and (1 - wData) > 0.001 then
      local o = (view.x * (tonumber(al[1]) or 0) + view.y * (tonumber(al[2]) or 0) + view.z * (tonumber(al[3]) or 0)) * (1 - wData)
      palmL = { o = palmL.o + o, x = palmL.x, y = palmL.y, z = palmL.z }
    end
    out.Left = { o = palmL.o, a = palmL.x, b = palmL.y, k = kL, f = fL, fk = kL }
  end
  G.gunLocal = gun
  return out
end

-- THE GUN IN HIS HAND, as his own bones (13_bot, after his frames are made - before the skinned character's posed:
-- the pistol's pieces are meshes of his model, each on a bone of its own - tools/pistol/skin_gun.py): the gun where
-- his right palm has it (the animation's), its moving parts where they are in it now
local GUN_BONES = { body = 'DarsGunBody', slide = 'DarsGunSlide', trigger = 'DarsGunTrigger', lever = 'DarsGunLever', mag = 'DarsGunMag' }
function pistolBones(w, F)
  local G = w and w.gun
  if not (G and F and data()) then return end
  local vis = G.drawT >= PISTOL_GRAB_T and (G.busyK < 0.5 or G.ragHold)   -- (the ragdoll: in his hand still - 13_bot)
  if not vis then G.vis, G.gunF = nil, nil; return end
  local J = F._joints
  local hw, hm, hi, hp = J and J.RightHand, J and J.RightHandMiddle1, J and J.RightHandIndex1, J and J.RightHandPinky1
  if not (hw and hm and hi and hp) then G.vis, G.gunF = nil, nil; return end
  local a = (hm - hw):normalized()
  local b = hp - hi; b = (b - a * b:dot(a)):normalized()
  local palm = { o = hw, x = a, y = b, z = a:cross(b) }
  local key, kt = gunKey(G)
  local fa, fb, ft = animFrameB(key, kt)
  if not fa then G.vis, G.gunF = nil, nil; return end
  local gun = frMul(palm, pistolInR(G, fa, fb, ft))
  local hp = data().anims.hold.frames[1].parts
  local rl = data().anims.reloadF
  local function nan(fr) for _, k in ipairs({ 'o', 'x', 'y', 'z' }) do local u = fr[k]; if u.x ~= u.x or u.y ~= u.y or u.z ~= u.z then return true end end end
  if nan(gun) then G.vis, G.gunF = nil, nil; return end
  F[GUN_BONES.body] = gun
  local v = G.visT or {}
  G.visT = v
  v.mag, v.mag2 = true, false
  v.mesh = wpnDef(G).mesh
  -- (drawn / put away: the magazine and the lever where they sit held - the animation's let them wander; empty and
  -- not reloading: the slide locked back, as the empty reload starts)
  local still = (key == 'draw' or key == 'holster')
  local locked = G.ammo <= 0 and not G.reload and rl
  for p, bn in pairs(GUN_BONES) do
    if p ~= 'body' then
      local pf
      if still and (p == 'mag' or p == 'lever') then pf = frOf(hp[p])
      elseif locked and p == 'slide' then pf = frOf(rl.frames[1].parts.slide)
      else pf = lerpFr(fa, fb, ft, 'parts', p) end
      if pf then
        local wf = frMul(gun, pf)
        if nan(wf) then wf = gun end
        -- (the magazine in his left hand, reloading - near the hand, out of the gun: the hand-tuned nudge)
        local am = PISTOL_ADJ_MAG
        if p == 'mag' and G.reload and am and G.viewAx then
          local lg = lerpFr(fa, fb, ft, 'lInGun')
          local hp_ = frOf(hp.mag)
          if lg then
            local wIn = clampN(((pf.o - hp_.o):length() - 0.02) / 0.03, 0, 1) * clampN((0.2 - (pf.o - lg.o):length()) / 0.05, 0, 1)
            if wIn > 0.001 then
              local v = G.viewAx
              wf = { o = wf.o + (v.x * (tonumber(am[1]) or 0) + v.y * (tonumber(am[2]) or 0) + v.z * (tonumber(am[3]) or 0)) * wIn, x = wf.x, y = wf.y, z = wf.z }
            end
          end
        end
        F[bn] = wf
      end
    end
  end
  G.vis, G.gunF = v, gun
  -- (aiming: once a second, where the gun's wanted against where his hand has it - and whether this view is his eye)
  if PISTOL_LOG and (G.aimK or 0) > 0.9 and G.gunLocal then
    local now = os.clock()
    if not P.aimLogT or now - P.aimLogT > 1 then
      P.aimLogT = now
      local d = gun.o - G.gunLocal.o
      log('I', logTag, string.format('Pistol: aiming - the gun %.3f m off where it should be (%.2f %.2f %.2f), first person %s, aimK %.2f drawK %.2f',
        d:length(), d.x, d.y, d.z, tostring(w.fpCamT and os.clock() - w.fpCamT < 0.3), G.aimK, G.drawK or -1))
    end
  end
end
-- THE DRAW (13_bot's blend, as an emote's): the drawing animation over his upper body - its hand back to the hip,
-- the gun out, up - eased over to his arms holding it where it's aimed (pistolTargets) toward its end; putting it
-- away, the same backwards
-- (the one-handed pose's mask: his upper body without the left arm - it swings with the run)
local function maskOneHand()
  if P.mask1 ~= nil then return P.mask1 or nil end
  P.mask1 = false
  local Bd = botData and botData()
  local m = Bd and botMaskUpper(Bd)
  if not m then return nil end
  local m1 = {}
  for k, v in pairs(m) do m1[k] = v end
  local iL = Bd.idx and Bd.idx.LeftShoulder
  if iL and Bd.desc and Bd.desc[iL] then for _, bi in ipairs(Bd.desc[iL]) do m1[bi] = 0 end; m1[iL] = 0 end
  P.mask1 = m1
  return m1
end
PISTOL_POSE_K = 0.9                       -- (the held poses' share of his upper body - the walk / run under them)
function pistolBlend(w, C, out)
  local G = w and w.gun
  if not (G and G.drawT > 0 and C and botMaskUpper) then return end
  -- THE HELD POSE (his chest, shoulders, head as posed - the arms then put on the gun where it's aimed): two-handed
  -- standing, one-handed (the left arm left to the run) on the move
  local kp = min(PISTOL_POSE_K, G.drawK * (1 - G.busyK))
  if kp > 0.001 and C.p2hold and C.p1hold then
    local W = kp / (1 - kp)
    local o1 = clampN(G.oneK or 0, 0, 1)
    local mU = botMaskUpper(botData and botData() or nil)
    local m1 = maskOneHand()
    if mU and (1 - o1) > 0.001 then out[#out + 1] = { C.p2hold, 0, W * (1 - o1), false, nil, mU } end
    if m1 and o1 > 0.001 then out[#out + 1] = { C.p1hold, 0, W * o1, false, nil, m1 } end
  end
  local clip = C[PISTOL_DRAW_CLIP]
  if not clip then return end
  local T = (clip.n - 1) / clip.fps
  if G.drawT >= T - 1e-3 then return end
  local k = (1 - G.drawK) * min(1, G.drawT / 0.12) * (1 - G.busyK)
  k = min(0.95, k)
  if k <= 0.001 then return end
  local m = botMaskUpper(botData and botData() or nil)
  if not m then return end
  out[#out + 1] = { clip, min(clip.n - 1, G.drawT * clip.fps), k / (1 - k), false, nil, m }
end

---------------------------------------------------------------- THE GUN ITSELF: its pieces, the flash, the holes
local function mkStatic(file, name)
  local obj = createObject('TSStatic')
  obj:setField('shapeName', 0, file)
  obj:setField('collisionType', 0, 'None')
  obj:setField('decalType', 0, 'None')
  obj.canSave = false
  obj:registerObject(Sim.getUniqueName(name))
  if not simObjectExists(obj) then return nil end
  obj.hidden = true
  return obj
end
local function ensureObjs()
  if P.objs and P.objs.ok and P.objs.flashes[1] and simObjectExists(P.objs.flashes[1]) then return P.objs end
  pistolDestroy()
  if loadJsonMaterialsFile then pcall(loadJsonMaterialsFile, DIR_ .. 'main.materials.json') end
  local o = { flashes = {} }
  for i = 1, 4 do o.flashes[i] = mkStatic(DIR_ .. 'dars_muzzle_' .. i .. '.dae', 'darsPistolFlash' .. i) end
  pcall(function()
    local l = createObject('PointLight')
    l:setField('radius', 0, '6')
    l:setField('color', 0, '1 0.75 0.45 1')
    l:setField('brightness', 0, '0')
    l:setField('castShadows', 0, '0')
    l.canSave = false
    l:registerObject(Sim.getUniqueName('darsPistolLight'))
    o.light = l
  end)
  o.ok = o.flashes[1] ~= nil
  P.objs = o
  if PISTOL_LOG then log('I', logTag, 'Pistol: its muzzle flashes made' .. (o.ok and '' or ' - FAILED (the model not found)')) end
  return o
end
function pistolDestroy()
  local o = P.objs
  if o then
    for _, f in ipairs(o.flashes or {}) do if f and simObjectExists(f) then f:delete() end end
    if o.light and simObjectExists(o.light) then o.light:delete() end
  end
  P.objs = nil
end
local function place(obj, F)
  local q = quatFromDir(F.y, F.z)
  obj:setPosRot(F.o.x, F.o.y, F.o.z, q.x, q.y, q.z, q.w)
end
-- a hole where it landed: on whatever it hit, facing out of it, turned any way (PISTOL_HOLES_MAX kept)
local function surfaceNormal(o, d, t)
  -- (three rays a little apart: the surface's tilt from where they land)
  local right = d:cross(vec3(0, 0, 1)); if right:length() < 1e-3 then right = vec3(1, 0, 0) end
  right = right:normalized()
  local upv = right:cross(d):normalized()
  local e = 0.03
  local o1, o2 = o + right * e, o + upv * e
  local t1 = castRayStatic(o1, d, t + 1)
  local t2 = castRayStatic(o2, d, t + 1)
  if not (t1 and t2) or t1 > t + 0.5 or t2 > t + 0.5 then return d * -1 end
  local p0, p1, p2 = o + d * t, o1 + d * t1, o2 + d * t2
  local n = (p1 - p0):cross(p2 - p0)
  if n:length() < 1e-6 then return d * -1 end
  n = n:normalized()
  if n:dot(d) > 0 then n = n * -1 end
  return n
end
-- a hole: on whatever it hit, facing out of it, turned any way (PISTOL_HOLES_MAX kept). On a car: held to the
-- three of its nodes nearest it, moved with them every frame (pistolFx) - it goes where that panel goes
local function holeObj(p, n)
  local k = math.random(1, 8)
  local obj = mkStatic(DIR_ .. 'dars_hole_' .. k .. '.dae', 'darsHole')
  if not obj then return nil end
  local tg = n:cross(vec3(0, 0, 1)); if tg:length() < 1e-3 then tg = n:cross(vec3(1, 0, 0)) end
  tg = rotAround and rotAround(tg:normalized(), n, math.random() * 2 * pi) or tg:normalized()
  local q = quatFromDir(n, tg)
  local s_ = 0.8 + math.random() * 0.5
  pcall(function() obj:setScale(vec3(s_, s_, s_)) end)
  obj:setPosRot(p.x, p.y, p.z, q.x, q.y, q.z, q.w)
  obj.hidden = false
  return obj, tg
end
local function holeKeep(h)
  table.insert(P.holes, h)
  while #P.holes > PISTOL_HOLES_MAX do
    local o_ = table.remove(P.holes, 1)
    if o_.obj and simObjectExists(o_.obj) then o_.obj:delete() end
  end
end
local function addHole(p, n)
  local obj = holeObj(p, n)
  if obj then holeKeep({ obj = obj, t = os.clock() }) end
end
-- (three of a car's nodes round a point: their frame - origin the first, x to the second, z out of their plane)
local function nodeFrame(v, ids)
  local okP, vp = pcall(function() return vec3(v:getPositionXYZ()) end)
  if not okP then return nil end
  local p0 = vp + vec3(v:getNodePositionXYZ(ids[1]))
  local p1 = vp + vec3(v:getNodePositionXYZ(ids[2]))
  local p2 = vp + vec3(v:getNodePositionXYZ(ids[3]))
  local x = p1 - p0
  if x:length() < 1e-4 then return nil end
  x = x:normalized()
  local z = x:cross(p2 - p0)
  if z:length() < 1e-5 then return nil end
  z = z:normalized()
  return { o = p0, x = x, y = z:cross(x), z = z }
end
-- (a hole on a car: the game's own StaticShape - drawn as a moving thing, as his skinned model is: a moved TSStatic
-- trailed and shook as the car went - one of the 8 holes' shapes, their datablocks made once)
PISTOL_CAR_HOLE_OUT = 0.012             -- (m off the panel: its collision faces lie a little under its painted surface)
local function carHoleObj()
  if P.holeDb == nil then
    P.holeDb = false
    pcall(function()
      FS:directoryCreate('/temp/dars_pistol/', true)
      local cs = ''
      for i = 1, 8 do cs = cs .. 'datablock StaticShapeData(darsHoleData' .. i .. ') { shapeFile = "' .. DIR_ .. 'dars_hole_' .. i .. '.dae"; };\n' end
      if writeFile('/temp/dars_pistol/holes.cs', cs) ~= false then TorqueScriptLua.exec('/temp/dars_pistol/holes.cs'); P.holeDb = true end
    end)
    if loadJsonMaterialsFile then pcall(loadJsonMaterialsFile, DIR_ .. 'main.materials.json') end
  end
  if not P.holeDb then return nil end
  local okO, o = pcall(function()
    local e = createObject('StaticShape')
    e:setField('dataBlock', 0, 'darsHoleData' .. math.random(1, 8))
    e.canSave = false
    e:registerObject(Sim.getUniqueName('darsCarHole'))
    return e
  end)
  if okO and o and simObjectExists(o) then return o end
  return nil
end
function carHolePlace(h)
  local v = scenetree.findObjectById(h.vid)
  local Fr = v and nodeFrame(v, h.ids)
  if not (Fr and h.obj and simObjectExists(h.obj)) then return false end
  local function wv(u) return Fr.x * u.x + Fr.y * u.y + Fr.z * u.z end
  local p = Fr.o + wv(h.lp)
  local y = wv(h.ln):normalized()
  local z = wv(h.lt); z = (z - y * z:dot(y)):normalized()
  local x = y:cross(z)
  local M_ = MatrixF(true)
  M_:setColumn(0, x * h.s); M_:setColumn(1, y * h.s); M_:setColumn(2, z * h.s); M_:setColumn(3, p)
  h.obj:setTransform(M_)
  return true
end
local function addCarHole(vid, p, n)
  local v = scenetree.findObjectById(vid)
  if not v then return end
  local okN, cnt = pcall(function() return v:getNodeCount() end)
  if not (okN and cnt and cnt > 3) then return end
  local vp = vec3(v:getPositionXYZ())
  -- (the nearest nodes: the first, one not on top of it, one not in line with those two)
  local best = {}
  -- (one pass, plain numbers - a car has a thousand nodes or more: a table and a closure each made the shot stutter)
  pcall(function()
    local px, py, pz = p.x - vp.x, p.y - vp.y, p.z - vp.z
    for i = 0, cnt - 1 do
      local x, y, z = v:getNodePositionXYZ(i)
      local dx, dy, dz = x - px, y - py, z - pz
      local d2 = dx * dx + dy * dy + dz * dz
      if d2 < 0.64 then best[#best + 1] = { i = i, d = math.sqrt(d2), p = vec3(vp.x + x, vp.y + y, vp.z + z) } end
    end
  end)
  if #best < 3 then if PISTOL_LOG then log('I', logTag, 'Pistol: no hole - too few of the car\'s nodes near the hit (' .. #best .. ')') end; return end
  table.sort(best, function(x, y) return x.d < y.d end)
  local A = best[1]
  local Bn, Cn
  for j = 2, #best do if (best[j].p - A.p):length() > 0.04 then Bn = best[j]; break end end
  if not Bn then return end
  local ab = (Bn.p - A.p):normalized()
  for j = 2, #best do
    local c = best[j]
    if c ~= Bn then
      local r = c.p - A.p
      if r:length() > 0.04 and (r - ab * r:dot(ab)):length() > 0.03 then Cn = c; break end
    end
  end
  if not Cn then return end
  local ids = { A.i, Bn.i, Cn.i }
  local Fr = nodeFrame(v, ids)
  if not Fr then return end
  local tg = n:cross(vec3(0, 0, 1)); if tg:length() < 1e-3 then tg = n:cross(vec3(1, 0, 0)) end
  tg = rotAround and rotAround(tg:normalized(), n, math.random() * 2 * pi) or tg:normalized()
  local obj = carHoleObj()
  if not obj then
    if PISTOL_LOG and not P.holeFailSaid then P.holeFailSaid = true; log('W', logTag, 'Pistol: a hole on the car could not be made (its shape: ' .. tostring(P.holeDb) .. ')') end
    return
  end
  local function loc(u) return vec3(u:dot(Fr.x), u:dot(Fr.y), u:dot(Fr.z)) end
  local h = { obj = obj, t = os.clock(), vid = vid, ids = ids, lp = loc(p + n * PISTOL_CAR_HOLE_OUT - Fr.o), ln = loc(n), lt = loc(tg), s = 0.75 + math.random() * 0.4 }
  holeKeep(h)
  carHolePlace(h)
end

-- DUST off what's hit: a puff that swells and thins (turned to the camera) and a few chips thrown out of it;
-- a pool of the game's own static shapes, moved each frame (pistolFx)
PISTOL_DUST_POOL = 40
PISTOL_DUST_CHIPS = 5
local function dustObj()
  P.dust = P.dust or { free = {}, live = {} }
  local D = P.dust
  local o = table.remove(D.free)
  if o and simObjectExists(o) then return o end
  if (D.n or 0) >= PISTOL_DUST_POOL then return nil end
  D.n = (D.n or 0) + 1
  if loadJsonMaterialsFile and not D.mats then D.mats = true; pcall(loadJsonMaterialsFile, DIR_ .. 'main.materials.json') end
  return mkStatic(DIR_ .. 'dars_dust.dae', 'darsDust')
end
local function addDustOwn(p, n, car)
  P.dust = P.dust or { free = {}, live = {} }
  local D = P.dust
  local function spawn(kind, vel, life, s0, s1)
    local o = dustObj()
    if not o then return end
    o.hidden = false
    D.live[#D.live + 1] = { obj = o, kind = kind, p = vec3(p.x, p.y, p.z), v = vel, t = 0, life = life, s0 = s0, s1 = s1 }
  end
  spawn('puff', n * 0.35 + vec3(0, 0, 0.15), car and 0.45 or 0.8, 1.2, car and 3.5 or 6.5)
  for _ = 1, PISTOL_DUST_CHIPS do
    local r = vec3(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5)
    spawn('chip', (n * (1.2 + math.random() * 1.5) + r * 2.2), 0.35 + math.random() * 0.3, 0.35, 0.15)
  end
end
-- THE GAME'S OWN DUST (as its wheels and crashes throw up): a particle emitter of its own (BNGP_<n> - the game's
-- particle list, lua/common/particles.json) at the spot, pointed out of the surface, let run a moment, then
-- stopped and taken away once its last has settled
PISTOL_DUST_EMITTERS = { 'BNGP_4', 'BNGP_22' }  -- (4: dusty dirt off a road, 22: the grey smoke off a tyre)
-- (each hit picks its own mix: one or two of these, how long they run, how hard they throw)
PISTOL_DUST_SETS = {
  { 'BNGP_4' }, { 'BNGP_4', 'BNGP_22' }, { 'BNGP_10' }, { 'BNGP_10', 'BNGP_22' }, { 'BNGP_11' },
  { 'BNGP_4', 'BNGP_11' }, { 'BNGP_22' }, { 'BNGP_12' }, { 'BNGP_4', 'BNGP_10' },
}
PISTOL_DUST_ON_T = 0.08                  -- (s it runs for)
PISTOL_DUST_OWN = false                  -- (true: the mod's own puff and chips instead)
local function addDust(p, n, car)
  if PISTOL_DUST_OWN then return addDustOwn(p, n, car) end
  if car then return end                                            -- (a car: its own sparks / glass - driverArmsSender)
  P.emit = P.emit or {}
  -- (the emitter's up turned to the surface's normal: axis and angle)
  local z = vec3(0, 0, 1)
  local ax = z:cross(n)
  local ang = math.deg(math.acos(clampN(z:dot(n), -1, 1)))
  if ax:length() < 1e-4 then ax = vec3(1, 0, 0) else ax = ax:normalized() end
  local set = PISTOL_DUST_SETS and PISTOL_DUST_SETS[math.random(1, #PISTOL_DUST_SETS)] or PISTOL_DUST_EMITTERS
  local onT = PISTOL_DUST_ON_T * (0.5 + math.random() * 1.6)
  for _, em in ipairs(set) do
    local okE, o = pcall(function()
      local e = createObject('ParticleEmitterNode')
      e:setPosition(p)
      e.scale = vec3(1, 1, 1)
      e:setField('rotation', 0, string.format('%.4f %.4f %.4f %.3f', ax.x, ax.y, ax.z, ang))
      e:setField('emitter', 0, em)
      e:setField('velocity', 0, string.format('%.2f', 0.5 + math.random() * 1.8))
      e:setField('dataBlock', 0, 'lightExampleEmitterNodeData1')
      e.canSave = false
      e:registerObject(Sim.getUniqueName('darsBulletDust'))
      return e
    end)
    if okE and o then P.emit[#P.emit + 1] = { obj = o, t = 0, on = onT } end
  end
end
-- the impacts' sounds (driverArms/bullet_impact_1..8: a car's metal ring - 4, 5, 8; the ground, walls - the rest,
-- 1 the ricochet now and then)
-- (for now one sound for every impact - driverArms/bullet_impact; the others kept: bullet_impact_1..8)
PISTOL_IMPACT_ONE = nil                  -- (a name: that one sound for every impact)
PISTOL_IMPACT_SET = { 'bullet_impact_v1', 'bullet_impact_v2', 'bullet_impact_v3', 'bullet_impact_v4', 'bullet_impact_v5', 'bullet_impact_v6' }   -- (#5 and its variations: one picked each time, never the last one again)
local IMPACT_CAR = { 4, 5, 8 }
local IMPACT_STATIC = { 2, 3, 6, 7, 2, 3, 6, 7, 1 }
-- (a car's body - metal: the same impacts with the metal hit laid over them)
PISTOL_IMPACT_METAL = { 'bullet_metal_v1', 'bullet_metal_v2', 'bullet_metal_v3', 'bullet_metal_v4', 'bullet_metal_v5', 'bullet_metal_v6' }
local function impactPick(metal)
  if PISTOL_IMPACT_ONE then return PISTOL_IMPACT_ONE end
  local set = (metal and PISTOL_IMPACT_METAL) or PISTOL_IMPACT_SET
  if not (set and #set > 0) then return nil end
  local i = math.random(1, #set)
  if #set > 1 and i == P.lastImpact then i = i % #set + 1 end
  P.lastImpact = i
  return set[i]
end
local function impactSound(w, at, vid)
  if vid then
    local v = scenetree.findObjectById(vid)
    if v and v.queueLuaCommand and senderCmd then
      local nm = impactPick(true) or ('bullet_impact_' .. IMPACT_CAR[math.random(1, #IMPACT_CAR)])
      v:queueLuaCommand(senderCmd(string.format('if s.sfx then s.sfx(%q, %.2f, %.3f) end', nm, 0.85 + math.random() * 0.15, 0.93 + math.random() * 0.14)))
      return
    end
  end
  -- (off the ground / a wall: from him, as loud as the distance lets it be)
  local d = w.refPos and (at - w.refPos):length() or 5
  local vol = clampN(1.2 - d / 60, 0.15, 1)
  sfx(w, impactPick() or ('bullet_impact_' .. IMPACT_STATIC[math.random(1, #IMPACT_STATIC)]), vol * (0.85 + math.random() * 0.15))
end

-- (the car's side, a bullet through its glass - driverArmsSender bulletHit: the holes there go with the glass)
function M.pistolGlassHit(vid, x, y, z)
  local at = vec3(x, y, z)
  if PISTOL_LOG then log('I', logTag, 'Pistol: glass hit on ' .. tostring(vid) .. ' - its holes there go') end
  for i = #P.holes, 1, -1 do
    local h = P.holes[i]
    if h.vid == vid and h.obj and simObjectExists(h.obj) then
      local hp = h.obj:getPosition()
      if hp and (vec3(hp.x, hp.y, hp.z) - at):length() < 0.35 then h.obj:delete(); table.remove(P.holes, i) end
    end
  end
end
-- every frame, gun out or not (09_ui): the dust moved on, holes on cars kept on them, old holes taken away
function pistolFx()
  local now = os.clock()
  local dt = clampN(now - (P.fxT or now), 0, 0.1)
  P.fxT = now
  local D = P.dust
  if D and #D.live > 0 then
    local cp = darsCamPos(0)
    local cam = cp and vec3(cp.x, cp.y, cp.z) or nil
    for i = #D.live, 1, -1 do
      local e = D.live[i]
      e.t = e.t + dt
      local u = e.t / e.life
      if u >= 1 or not simObjectExists(e.obj) then
        if simObjectExists(e.obj) then e.obj.hidden = true; table.insert(D.free, e.obj) end
        table.remove(D.live, i)
      else
        if e.kind == 'chip' then e.v = e.v + vec3(0, 0, -9.8 * dt) else e.v = e.v * math.exp(-dt * 3) end
        e.p = e.p + e.v * dt
        local s_ = e.s0 + (e.s1 - e.s0) * (e.kind == 'puff' and (1 - (1 - u) ^ 2) or u)
        -- (thinning out: smaller as it goes, the last of it)
        if e.kind == 'puff' and u > 0.6 then s_ = s_ * (1 - (u - 0.6) / 0.4 * 0.7) end
        local f = cam and (cam - e.p) or vec3(0, 1, 0)
        if f:length() < 1e-3 then f = vec3(0, 1, 0) end
        local up = f:cross(vec3(0, 0, 1)):cross(f)
        if up:length() < 1e-3 then up = vec3(0, 1, 0) end
        local q = quatFromDir(f:normalized(), up:normalized())
        pcall(function() e.obj:setScale(vec3(s_, s_, s_)) end)
        e.obj:setPosRot(e.p.x, e.p.y, e.p.z, q.x, q.y, q.z, q.w)
      end
    end
  end
  -- (the dust emitters: stopped after their moment, taken away a few seconds later)
  for i = #(P.emit or {}), 1, -1 do
    local e = P.emit[i]
    e.t = e.t + dt
    if not simObjectExists(e.obj) then table.remove(P.emit, i)
    elseif e.t > 4 then e.obj:delete(); table.remove(P.emit, i)
    elseif e.t > (e.on or PISTOL_DUST_ON_T) and not e.off then e.off = true; pcall(function() e.obj:setField('active', 0, '0') end) end
  end
  -- (holes on cars: where those nodes are now; the car gone - the hole too)
  for i = #P.holes, 1, -1 do
    local h = P.holes[i]
    if h.vid then
      local v = scenetree.findObjectById(h.vid)
      if not v then
        if h.obj and simObjectExists(h.obj) then h.obj:delete() end
        table.remove(P.holes, i)
      end
    end
  end
  while P.holes[1] and now - P.holes[1].t > PISTOL_HOLE_T do
    local h = table.remove(P.holes, 1)
    if h.obj and simObjectExists(h.obj) then h.obj:delete() end
  end
end
local function fire(w, G, muzzle, bdir)
  local wd = wpnDef(G)
  local range = wd.range or PISTOL_RANGE
  local o = P.objs
  -- the flash, the light, the sound
  if o then
    local i = math.random(1, #o.flashes)
    G.flashI, G.flashT = i, 0
    if o.light then pcall(function() o.light:setPosition(muzzle); o.light:setField('brightness', 0, '3') end) end
  end
  local sname = wd.sfx or 'pistol_shot_'
  local nsnd = tonumber(wd.sfxN) or 1
  if nsnd > 1 then sname = sname .. tostring(math.random(1, nsnd)) end
  sfx(w, sname, 1)
  -- (the kick: the view thrown, the next shots off it; the bloom grows - once for the shot, not per pellet)
  local ak = clampN(G.aimK or 0, 0, 1)
  local kk = 1 + (PISTOL_RECOIL_AIM_K - 1) * ak
  G.kickP = (G.kickP or 0) + (wd.recoilUp or PISTOL_RECOIL_UP) * kk * (0.85 + 0.3 * math.random())
  G.kickY = (G.kickY or 0) + (wd.recoilSide or PISTOL_RECOIL_SIDE) * kk * (math.random() * 2 - 1)
  G.bloom = min(wd.bloomMax or PISTOL_BLOOM_MAX, (G.bloom or 0) + (wd.bloom or PISTOL_BLOOM))
  -- each pellet (a shotgun's 8): from the muzzle to the crosshair's point, on to what's there
  for p_ = 1, (wd.pellets or 1) do
    local tgt = G.aimP or (muzzle + bdir * range)
    local d = tgt - muzzle
    if d:length() < 0.05 then d = bdir end
    d = d:normalized()
    -- (the spread: off the crosshair at random, within a cone - wider from the hip, wider the faster he fires)
    local cone = rad((wd.spreadHip or PISTOL_SPREAD_HIP) + ((wd.spreadAim or PISTOL_SPREAD_AIM) - (wd.spreadHip or PISTOL_SPREAD_HIP)) * ak + (G.bloom or 0))
    if cone > 1e-6 then
      local a0 = d:cross(vec3(0, 0, 1)); if a0:length() < 1e-3 then a0 = d:cross(vec3(1, 0, 0)) end
      a0 = a0:normalized()
      local b0 = d:cross(a0):normalized()
      local th, r = math.random() * 2 * pi, cone * sqrt(math.random())
      d = (d + (a0 * cos(th) + b0 * sin(th)) * math.tan(r)):normalized()
    end
    local hs = castRayStatic(muzzle, d, range) or range
    local hc, hid, hn, htri = rayCars(muzzle, d, min(hs, range), w.vid)
    -- (through whoever's in the way first - 35_health; on to what it hits as before)
    if healthBullet then pcall(healthBullet, w, muzzle, d, (hc and hc < hs) and hc or hs, wd.dmgK or 1) end
    if hc and hc < hs then
      local p = muzzle + d * hc
      local n = (hn and hn:length() > 0.5) and hn:normalized() or d * -1
      if n:dot(d) > 0 then n = n * -1 end
      pcall(addCarHole, hid, p, n)
      pcall(addDust, p, n, true)
      pcall(impactSound, w, p, hid)
      local v = scenetree.findObjectById(hid)
      if v and v.queueLuaCommand then
        local tri = htri and string.format('{%d, %d, %d}', htri[1], htri[2], htri[3]) or 'nil'
        v:queueLuaCommand(senderCmd(string.format('if s.bulletHit then s.bulletHit(%.4f, %.4f, %.4f, %.4f, %.4f, %.4f, %.2f, %d, %s) end', p.x, p.y, p.z, d.x, d.y, d.z, PISTOL_DENT * (wd.dentK or 1), PISTOL_WINDSCREEN_HITS, tri)))
      end
      if PISTOL_LOG then log('I', logTag, string.format('Weapon: hit a car (%s) %.1f m away', tostring(hid), hc)) end
    else
      if hs < range then
        local p = muzzle + d * hs
        local n = surfaceNormal(muzzle, d, hs)
        addHole(p + n * 0.003, n)
        pcall(addDust, p + n * 0.02, n, false)
        pcall(impactSound, w, p, nil)
      end
    end
  end
end

-- every frame on foot (12_walker, after his bones are set): the keys' state eased, the gun on his hand, the
-- shot / reload moving on, the flash, the holes worn out
function pistolFrame(w, F, ref, L, B, U, dt)
  local G = w.gun
  if not G then return end
  dt = dt or 0.016
  G.dtL = dt
  -- (drawn: his hand to the holster (the drawing clip, his whole upper body), the gun in it - from there the
  -- gun's own draw, his arms on it; put away: the gun's own putting away, then the clip backwards to the holster)
  local d0 = data()
  local an = d0 and d0.anims or {}
  local dDur = an.draw and an.draw.dur or 0.5
  local hDur = an.holster and an.holster.dur or 0.4
  local t0 = G.drawT
  -- (drawn: the clip - his hand to the holster, the gun out and up (in his hand from PISTOL_GRAB_T) - then from
  -- PISTOL_IK_FROM the gun's own draw, his arms eased over to it. Put away: the gun's own putting away, then the
  -- clip backwards from there to the holster, his arms eased back over to it, the gun in his hand till it's in)
  if G.want then
    G.holT = nil
    if G.drawT < PISTOL_IK_FROM then G.drawT = min(PISTOL_IK_FROM, G.drawT + dt * PISTOL_DRAW_SPEED); G.drawA = 0
    else G.drawA = min(dDur, (G.drawA or 0) + dt * PISTOL_DRAW_ANIM_SPEED) end
  elseif G.drawT >= PISTOL_IK_FROM - 1e-4 and ((G.drawA or 0) > 0 or G.holT) and an.holster then
    G.holT = (G.holT or 0) + dt * PISTOL_HOLSTER_ANIM_SPEED
    if G.holT >= hDur then G.holT = nil; G.drawA = 0; G.drawT = PISTOL_IK_FROM - 2e-4 end
  else
    G.holT = nil; G.drawA = 0
    G.drawT = max(0, G.drawT - dt * PISTOL_HOLSTER_SPEED)
  end
  if G.want and t0 < PISTOL_GRAB_T and G.drawT >= PISTOL_GRAB_T then sfx(w, 'pistol_reload_3', 0.25) end
  -- (his arms on the gun while its own animations play - eased over from / back to the clip)
  local ikWant = (G.drawT >= PISTOL_IK_FROM - 1e-4 and ((G.drawA or 0) > 0 or G.holT)) and 1 or 0
  G.drawK = clampN((G.drawK or 0) + clampN(ikWant - (G.drawK or 0), -dt / PISTOL_GRAB_BLEND, dt / PISTOL_GRAB_BLEND), 0, 1)
  G.TD = PISTOL_IK_FROM
  G.ready = G.want and G.drawT >= PISTOL_IK_FROM - 1e-4 and (G.drawA or 0) >= dDur - 1e-3 and not G.holT and G.drawK > 0.95
  -- (rolling, tumbling, knocked over, climbing: off his hands for it, back after - diving he keeps it)
  local busy = (w.rag or w.ko or w.climb or w.car or w.roll or w.landC) and true or false
  G.busy = busy
  G.busyK = clampN(G.busyK + (busy and 1 or -1) * dt / PISTOL_BUSY_T, 0, 1)
  local dk = G.drawK * (1 - G.busyK)
  -- (the right mouse button too: the game takes it for its free look in first person and a key bound to it never
  -- comes - aiming goes along with the free look, M.onMouseLocked)
  local rmb = PISTOL_AIM_RMB and P.mouseLocked == true and w == (playerWalker(0))
  local aimWant = ((G.aimHeld or rmb) and G.ready and dk > 0.9 and not G.reload) and 1 or 0
  if PISTOL_LOG and (G.aimHeld or rmb) and aimWant == 0 then
    local now = os.clock()
    if not P.aimNoT or now - P.aimNoT > 1 then
      P.aimNoT = now
      log('I', logTag, string.format('Pistol: aim held but not aiming - ready %s (drawT %.2f of %.2f, put away %s), hands %.2f, reloading %s',
        tostring(G.ready), G.drawT, G.TD or -1, tostring(G.holT ~= nil), dk, tostring(G.reload ~= nil)))
    end
  end
  G.aimK = G.aimK + clampN(aimWant - G.aimK, -dt / PISTOL_AIM_T, dt / PISTOL_AIM_T)
  if G.trigger and wpnDef(G).auto then tryFire(w, G) end
  local v = w.vWorld or vec3(0, 0, 0)
  local spd = sqrt(v.x * v.x + v.y * v.y)
  local oneWant = (spd > PISTOL_ONE_HAND_V and G.aimK < 0.5) and 1 or 0
  G.oneK = (G.oneK or 0) + clampN(oneWant - (G.oneK or 0), -dt / 0.25, dt / 0.25)
  if G.drawT <= 0 then G.reload, G.vis, G.gunF = nil, nil, nil; return end
  -- (now and then while it's out: what the skinned character's doing - he went missing with the gun out)
  if PISTOL_LOG and skinWalkState then
    P.diagT = (P.diagT or 0) + dt
    local st = skinWalkState(w.player or 0)
    local key = st and string.format('%s/%s/%s', tostring(st.hidden), tostring(st.failed), tostring(st.objHidden)) or 'none'
    if P.diagT > 2 or key ~= P.diagKey then
      P.diagT = 0
      if key ~= P.diagKey then log('I', logTag, 'Pistol: the skinned character - hidden/failed/object hidden: ' .. key .. ', skin on: ' .. tostring(state and state.skinOn)) end
      P.diagKey = key
    end
  end
  ensureObjs()
  local o = P.objs
  if not (o and o.ok) then return end
  -- (where the crosshair's on - each frame, for his arms next frame and the shot)
  local tA = perfT()
  local okA, ap = pcall(aimPoint, w)
  perfAdd('pistol: where the crosshair is (rays)', tA)
  G.aimP = okA and ap or nil
  local cO, cF = camRay(w.player or 0)
  G.camP, G.camF = cO, cF
  -- the shot's kick and the reload move on (the view's kick and the spread settling back)
  G.shotT = G.shotT + dt
  if G.kickP then local k = math.exp(-dt / PISTOL_RECOIL_BACK); G.kickP = G.kickP * k; G.kickY = (G.kickY or 0) * k end
  if G.bloom then G.bloom = G.bloom * math.exp(-dt / PISTOL_BLOOM_BACK) end
  local R_ = G.reload
  if R_ then
    local d = data()
    local a = d.anims[R_.key]
    R_.t = R_.t + dt * (R_.rate or 1)
    while a.events[R_.ev] and R_.t >= a.events[R_.ev].t do sfx(w, a.events[R_.ev].s, 0.9); R_.ev = R_.ev + 1 end
    if R_.t >= a.dur then G.reload = nil; G.ammo = wpnDef(G).mag end
  end
  -- the gun as it's drawn (his bones - pistolBones): in the world, its muzzle and the way it points
  local gl = G.gunF
  if not gl then return end
  local function Wp(p) return ref + L * p.x + B * p.y + U * p.z end
  local function Wd(p) return L * p.x + B * p.y + U * p.z end
  local gun = { o = Wp(gl.o), x = Wd(gl.x), y = Wd(gl.y), z = Wd(gl.z) }
  local d = data()
  local bm = wpnBarrel(wpnDef(G), d)
  local function gv(p) return gun.x * p[1] + gun.y * p[2] + gun.z * p[3] end
  local muzzle = gun.o + gv(bm.muzzle)
  -- (aiming, first person: the eye where the sights are - against his head, as the camera has it - pistolAdsEye)
  if G.eyeInGun and w.fpHead and G.aimK > 0.001 then G.adsOff = gun.o + gv({ G.eyeInGun.x, G.eyeInGun.y, G.eyeInGun.z }) - w.fpHead else G.adsOff = nil end
  local bdir = gv(bm.dir):normalized()
  local bup = gv(bm.up):normalized()
  if G.fireNow then G.fireNow = false; local tF = perfT(); pcall(fire, w, G, muzzle + bdir * 0.01, bdir); perfAdd('pistol: the shot', tF) end
  -- the flash, one or two frames
  if G.flashT then
    G.flashT = G.flashT + dt
    for i, f in ipairs(o.flashes) do
      if f then
        local on = (i == G.flashI) and G.flashT < PISTOL_FLASH_T
        if on then place(f, { o = muzzle, x = bdir:cross(bup), y = bdir, z = bup }) end
        f.hidden = not on
      end
    end
    if G.flashT >= PISTOL_FLASH_T then
      G.flashT = nil
      if o.light then pcall(function() o.light:setField('brightness', 0, '0') end) end
    end
  end
end
-- THE VIEW'S KICK (12_walker's camera): up, aside (radians), as the shots have it now
function pistolViewKick(w)
  local G = w and w.gun
  if not (G and G.kickP) then return 0, 0 end
  return rad(G.kickP), rad(G.kickY or 0)
end
-- AIMED, FIRST PERSON: the camera's eye where the gun's sights put it (12_walker's camera, eased in by how far he's
-- aimed) - the gun and the view one, running and all
-- (AIMED, FIRST PERSON: the way the gun was posed this frame - the view put on it)
function pistolAdsView(w)
  local G = w and w.gun
  if not (G and G.poseFwdW and G.poseT and os.clock() - G.poseT < 0.1) then return nil end
  return G.poseFwdW:normalized()
end
function pistolAdsEye(w, vel, age)
  local G = w and w.gun
  if not (G and G.adsOff and w.fpHead) then return nil end
  local e = w.fpHead + G.adsOff
  if vel and age then e = e + vel * age end
  return e
end
-- (not on foot any more - in a car, the walker gone: the gun put away at once. Multiseat: each player's own
-- walker kept - only walkers no player is walking now put away)
function pistolOff()
  local mine = {}
  for _, p in ipairs(darsPlayers()) do
    local w = playerWalker(p)
    if w then mine[w] = true end
  end
  for _, ww in pairs(walkers or {}) do
    if ww.gun and not mine[ww] then ww.gun.want, ww.gun.drawT, ww.gun.drawK, ww.gun.reload, ww.gun.vis, ww.gun.gunF = false, 0, 0, nil, nil, nil end
  end
end

---------------------------------------------------------------- the crosshair and the rounds left
function pistolDrawHud()
  if not im then return end
  if not (walkCam and walkCam.crosshair ~= false) then return end
  local flags = bit.bor(im.WindowFlags_NoDecoration or 0, im.WindowFlags_NoInputs or 0, im.WindowFlags_NoBackground or 0,
    im.WindowFlags_NoSavedSettings or 0, im.WindowFlags_NoFocusOnAppearing or 0, im.WindowFlags_NoNav or 0)
  for _, p in ipairs(darsPlayers()) do
    local w = playerWalker(p)
    local G = w and w.gun
    if G and G.drawK > 0.9 and G.busyK < 0.5 then
      local vp = darsPlayerViewport(p)
      if vp then
        im.SetNextWindowPos(im.ImVec2(vp.Pos.x, vp.Pos.y))
        im.SetNextWindowSize(im.ImVec2(vp.Size.x, vp.Size.y))
        im.Begin('##darsPistolHud' .. (p == 0 and '' or tostring(p)), nil, flags)
        pcall(function()
          local dl = im.GetWindowDrawList()
          local cx, cy = vp.Pos.x + vp.Size.x * 0.5, vp.Pos.y + vp.Size.y * 0.5
          local function col(r, g_, b_, a_) return im.GetColorU322(im.ImVec4(r, g_, b_, a_)) end
          local gap = 4 + 10 * (1 - (G.aimK or 0)) + 8 * max(0, 1 - G.shotT / 0.15)
          local len = 7
          local c, sh = col(1, 1, 1, 0.9), col(0, 0, 0, 0.55)
          for _, s in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local x0, y0 = cx + s[1] * gap, cy + s[2] * gap
            local x1, y1 = cx + s[1] * (gap + len), cy + s[2] * (gap + len)
            im.ImDrawList_AddLine(dl, im.ImVec2(x0 + 1, y0 + 1), im.ImVec2(x1 + 1, y1 + 1), sh, 2)
            im.ImDrawList_AddLine(dl, im.ImVec2(x0, y0), im.ImVec2(x1, y1), c, 2)
          end
          im.ImDrawList_AddCircleFilled(dl, im.ImVec2(cx, cy), 1.5, c, 8)
          -- (the rounds left, bottom right of it, and the weapon's name)
          local wd = wpnDef(G)
          local txt = G.reload and 'reloading' or string.format('%d / %d', G.ammo, wd.mag)
          im.ImDrawList_AddText1(dl, im.ImVec2(cx + 26 + 1, cy + 18 + 1), sh, txt)
          im.ImDrawList_AddText1(dl, im.ImVec2(cx + 26, cy + 18), (G.ammo == 0 and not G.reload) and col(1, 0.4, 0.3, 0.95) or c, txt)
          im.ImDrawList_AddText1(dl, im.ImVec2(cx + 26 + 1, cy + 34 + 1), sh, wd.name)
          im.ImDrawList_AddText1(dl, im.ImVec2(cx + 26, cy + 34), col(0.85, 0.85, 0.85, 0.85), wd.name)
        end)
        im.End()
      end
    end
  end
end

-- (the mod unloaded / a new map: the gun, its flashes and the holes go)
local function pistolClear()
  pcall(pistolDestroy)
  for _, h in ipairs(P.holes) do if h.obj and simObjectExists(h.obj) then h.obj:delete() end end
  P.holes = {}
  for _, e in ipairs(P.emit or {}) do if simObjectExists(e.obj) then e.obj:delete() end end
  P.emit = {}
  if P.dust then
    for _, e in ipairs(P.dust.live) do if simObjectExists(e.obj) then e.obj:delete() end end
    for _, o in ipairs(P.dust.free) do if simObjectExists(o) then o:delete() end end
    P.dust = nil
  end
end
do
  local prevUnload, prevEnd, prevStart = M.onExtensionUnloaded, M.onClientEndMission, M.onClientStartMission
  M.onExtensionUnloaded = function(...) pcall(pistolClear); if prevUnload then return prevUnload(...) end end
  M.onClientEndMission = function(...) pcall(pistolClear); if prevEnd then return prevEnd(...) end end
  M.onClientStartMission = function(...) pcall(pistolClear); if prevStart then return prevStart(...) end end
end

-- the holes on cars put where their nodes are, just before the frame's drawn (the game's pre-render: the car's
-- nodes as they'll be drawn)
function pistolPreRender()
  for _, h in ipairs(P.holes) do if h.vid then pcall(carHolePlace, h) end end
end
do
  local prevPre = M.onPreRender
  M.onPreRender = function(...)
    local r = prevPre and prevPre(...)
    if #P.holes > 0 then pcall(pistolPreRender) end
    return r
  end
end

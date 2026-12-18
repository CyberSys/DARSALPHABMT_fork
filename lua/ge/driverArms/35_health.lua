-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 35: HEALTH AND BEING SHOT. Every walking character (you - anyone drawn by 12_walker)
-- has health and hit zones built each frame from the bones he's drawn with: head, neck, chest, stomach, hips,
-- shoulders, upper arms, forearms, hands, upper legs, lower legs, feet. A pistol bullet (34_pistol) goes through
-- whoever's in its way - each body part it passes through hurt less than the one before - on to the wall / car it
-- would have hit anyway. Each hit: health off (by the part), a quick kick of that part and the bones near it the
-- way the bullet went (laid over whatever he's doing), a hard one (or several close together) a stagger (an
-- animation - the ragdoll only once he's down); legs hit: a limp. Car hits and hard landings take health too. Health comes back on its own a while
-- after the last hurt. At none: the ragdoll, limp, and he stays down - a reset (R) gets him up.
local abs, min, max, sqrt, exp, sin, cos, rad = math.abs, math.min, math.max, math.sqrt, math.exp, math.sin, math.cos, math.rad

HEALTH_MAX = 100
-- each part's damage from one bullet (the first part it goes into)
HEALTH_DMG = { head = 70, neck = 50, chest = 35, stomach = 30, hips = 25, shoulder = 18, upperarm = 15, forearm = 10,
               hand = 6, upperleg = 20, lowerleg = 14, foot = 8 }
HEALTH_PEN_K = 0.6                       -- through one body part into the next: this much of the damage each time ...
HEALTH_PEN_MAX = 4                       -- ... and this many parts at most (all the people in the way together)
HEALTH_REGEN_DELAY = 6                   -- (s) health starts coming back this long after the last hurt ...
HEALTH_REGEN = 4                         -- ... this much a second
HEALTH_STAGGER_DMG = 30                  -- one hit this hard (head, neck, chest, stomach): the physics body staggers ...
HEALTH_STAGGER_SUM = 45                  -- ... or this much in HEALTH_STAGGER_WIN seconds
HEALTH_STAGGER_WIN = 1.2
HEALTH_STAGGER_HARD = 2                  -- (the stagger's strength: as a hit this hard (m/s - 13_bot botReactPlay); + the damage / 20)
HEALTH_DEATH_PUSH = 2.5                  -- (m/s) down: pushed the way the bullet went
HEALTH_DEAD_MUSC = 0.03                  -- down: the physics body's muscles this strong (limp)
HEALTH_RAG_KICK = 5                      -- (m/s) a bullet into a body that's on the ground / tumbling: the part hit jolted this fast ...
HEALTH_RAG_LIFT = 0.5                    -- ... and this much of it upward (shot from above, it'd only push him into the ground)
HEALTH_IMPACT_DV = 9                     -- (m/s) his speed changed by more than this within ~0.1 s (a hard landing, slammed) ...
HEALTH_IMPACT_K = 6                      -- ... hurts this much for each m/s over it
HEALTH_CAR_V = 3                         -- (m/s) hit by a car faster than this ...
HEALTH_CAR_K = 4                         -- ... hurts this much for each m/s over it
HEALTH_LEG_LIMP = 40                     -- this much leg damage (recent): the worst limp
HIT_REACT_K = 1.0                        -- how big the hit reactions are (1 = as set below)
HIT_RISE = 0.04                          -- (s) a reaction comes on this fast (then held, then easing off - each part its own)
HIT_OVERLAP = 0.06                       -- (m) two parts of one body entered closer than this along the bullet: one hit
HEALTH_LOG = false

-- EACH PART'S REACTION: the bones it turns (# = the side hit), how (deg at full), and how long it's held / eases off.
--   push  - turned about its own joint so the hit point goes the way the bullet went (from the front: back, from
--           the side: round)
--   flex  - bent forward (+) / back (-) whatever way the bullet came: the spine doubling over, a knee giving way
--           (+ bends it), the head down (+) / back (-)
--   side  - the top of it leant toward the side that was hit (+) / away (-)
--   shake - shaken (a hand stung): to and fro hz times a second, dying away over shakeT
-- stagger: the stagger animation too (catch-steps the way he was pushed)
HIT_RECIPES = {
  head     = { hold = 0.12, dec = 0.35, { 'Spine2', 'push', 14 }, { 'Neck', 'push', 28 }, { 'Head', 'push', 45 } },
  neck     = { hold = 0.10, dec = 0.35, { 'Spine2', 'push', 12 }, { 'Neck', 'push', 38 }, { 'Head', 'flex', 18 }, { 'Head', 'side', -15 } },
  chest    = { hold = 0.08, dec = 0.30, stagger = true, { 'Spine1', 'push', 16 }, { 'Spine2', 'push', 24 }, { 'Head', 'flex', 15 },
               { 'LeftArm', 'push', 18 }, { 'RightArm', 'push', 18 } },
  stomach  = { hold = 0.30, dec = 0.45, stagger = true, { 'Spine', 'flex', 22 }, { 'Spine1', 'flex', 22 }, { 'Spine2', 'flex', 12 },
               { 'Head', 'flex', 15 }, { 'LeftArm', 'flex', -25 }, { 'RightArm', 'flex', -25 } },
  hips     = { hold = 0.12, dec = 0.35, stagger = true, { 'Spine', 'push', 18 }, { 'Spine1', 'side', 14 }, { '#UpLeg', 'flex', -12 }, { '#Leg', 'flex', 25 } },
  shoulder = { hold = 0.12, dec = 0.35, { 'Spine1', 'push', 10 }, { 'Spine2', 'push', 22 }, { '#Shoulder', 'push', 40 }, { '#Arm', 'push', 25 },
               { 'Head', 'side', -10 } },
  upperarm = { hold = 0.12, dec = 0.40, { 'Spine2', 'push', 8 }, { '#Shoulder', 'push', 15 }, { '#Arm', 'push', 55 }, { '#ForeArm', 'push', 20 } },
  forearm  = { hold = 0.10, dec = 0.40, { '#Arm', 'push', 22 }, { '#ForeArm', 'push', 60 }, { '#Hand', 'push', 25 } },
  hand     = { hold = 0.05, dec = 0.30, shakeT = 0.9, { '#ForeArm', 'push', 25 }, { '#Hand', 'push', 65 },
               { '#Hand', 'shake', 30, 9 }, { '#ForeArm', 'shake', 12, 9 } },
  upperleg = { hold = 0.20, dec = 0.40, { 'Spine', 'side', 10 }, { 'Spine1', 'flex', 12 }, { '#UpLeg', 'push', 22 }, { '#UpLeg', 'flex', -15 },
               { '#Leg', 'flex', 50 } },
  lowerleg = { hold = 0.15, dec = 0.35, { 'Spine', 'side', 6 }, { '#Leg', 'push', 30 }, { '#Leg', 'flex', 35 }, { '#Foot', 'flex', 20 } },
  foot     = { hold = 0.20, dec = 0.35, { 'Spine', 'side', 6 }, { '#UpLeg', 'flex', -20 }, { '#Leg', 'flex', 55 }, { '#Foot', 'push', 35 } },
}
-- where each part's hit is kept (the bone it moves with)
local ZONE_BONE = { head = 'Head', neck = 'Neck', chest = 'Spine2', stomach = 'Spine1', hips = 'Hips', shoulder = '#Shoulder',
  upperarm = '#Arm', forearm = '#ForeArm', hand = '#Hand', upperleg = '#UpLeg', lowerleg = '#Leg', foot = '#Foot' }
local ZONE_NAME = { head = 'head', neck = 'neck', chest = 'chest', stomach = 'stomach', hips = 'hips', shoulder = 'shoulder',
  upperarm = 'upper arm', forearm = 'forearm', hand = 'hand', upperleg = 'upper leg', lowerleg = 'lower leg', foot = 'foot' }

local function hLog(s) if HEALTH_LOG then log('I', logTag, 'Health: ' .. s) end end
local function pcfg(player)
  local pc = playerCtxs and playerCtxs[player or 0]
  return (pc and pc.cfg) or (playerCtx and playerCtx.cfg) or cfg or {}
end
function healthOn(player) return pcfg(player).health ~= false end
local function nowC() return os.clock() end
local function playerVidNow() local ok, id = pcall(function() return be:getPlayerVehicleID(0) end); return ok and id or nil end
local function whoOf(w) return (w.vid == playerVidNow() and 'you') or (w.remote and tostring(w.name or 'another player')) or ('walker ' .. tostring(w.vid)) end

---------------------------------------------------------------- the hit zones (world, from his drawn bones)
-- (the frame of his bones as drawn this frame - 12_walker, each walking character)
local function zonesOf(w)
  local H = w.hitFr
  if not (H and H.F) then return nil end
  local F, ref, L, B, U = H.F, H.ref, H.L, H.B, H.U
  local function P(nm) local f = F[nm]; local o = f and f.o; return o and (ref + L * o.x + B * o.y + U * o.z) or nil end
  local Z = {}
  local hd, nk = P('Head'), P('Neck')
  if hd and nk then
    local up = hd - nk
    up = up:length() > 1e-4 and up:normalized() or vec3(0, 0, 1)
    Z[#Z + 1] = { kind = 'head', t = 'sphere', c = hd + up * 0.09, r = 0.115 }
    Z[#Z + 1] = { kind = 'neck', t = 'cap', a = nk, b = hd, r = 0.065 }
  end
  -- the trunk: boxes, side to side across the shoulders / hips, up the spine
  local hips, sp, sp1, sp2 = P('Hips'), P('Spine'), P('Spine1'), P('Spine2')
  local lA, rA, lU, rU = P('LeftArm'), P('RightArm'), P('LeftUpLeg'), P('RightUpLeg')
  local function box(kind, a, b, sideV, hw, hd_, pad)
    if not (a and b and sideV) then return end
    local up = b - a
    local len = up:length()
    if len < 1e-3 then return end
    up = up * (1 / len)
    local sd = sideV - up * sideV:dot(up)
    if sd:length() < 1e-4 then return end
    sd = sd:normalized()
    local fw = up:cross(sd)
    Z[#Z + 1] = { kind = kind, t = 'box', c = (a + b) * 0.5, ax = { sd, fw, up }, h = { hw, hd_, len * 0.5 + (pad or 0) } }
  end
  local shSide = (lA and rA) and (lA - rA) or nil
  local hipSide = (lU and rU) and (lU - rU) or shSide
  -- (chest: from the bottom of the ribs (Spine1) to the neck; stomach: down to just above the hips; hips: from
  -- there to the crotch)
  if sp1 and nk then box('chest', sp1, nk, shSide, 0.15, 0.12, 0.02) end
  if hips and sp and sp1 then local mid = hips + (sp - hips) * 0.3; box('stomach', mid, sp1, hipSide or shSide, 0.15, 0.12, 0) end
  if hips and sp then box('hips', hips - (sp - hips) * 1.4, hips + (sp - hips) * 0.3, hipSide, 0.17, 0.12, 0) end
  for _, sd in ipairs({ 'Left', 'Right' }) do
    local sh, arm, fa, hand, mid = P(sd .. 'Shoulder'), P(sd .. 'Arm'), P(sd .. 'ForeArm'), P(sd .. 'Hand'), P(sd .. 'HandMiddle2')
    local ul, lg, ft, toe = P(sd .. 'UpLeg'), P(sd .. 'Leg'), P(sd .. 'Foot'), P(sd .. 'ToeBase')
    local function cap(kind, a, b, r) if a and b then Z[#Z + 1] = { kind = kind, side = sd, t = 'cap', a = a, b = b, r = r } end end
    cap('shoulder', sh, arm, 0.075)
    cap('upperarm', arm, fa, 0.055)
    cap('forearm', fa, hand, 0.045)
    cap('hand', hand, mid, 0.045)
    cap('upperleg', ul, lg, 0.08)
    cap('lowerleg', lg, ft, 0.06)
    cap('foot', ft, toe, 0.05)
  end
  return Z
end

-- (ray o + d t, d of unit length: where it goes into each shape - nil if it misses)
local function sphereHit(o, d, c, r)
  local oc = o - c
  local b = oc:dot(d)
  local cc = oc:dot(oc) - r * r
  local h = b * b - cc
  if h < 0 then return nil end
  h = sqrt(h)
  local t = -b - h
  if t < 0 and -b + h > 0 then t = 0 end
  return t >= 0 and t or nil
end
local function capHit(o, d, a, b, r)
  local ba, oa = b - a, o - a
  local baba, bard, baoa = ba:dot(ba), ba:dot(d), ba:dot(oa)
  local rdoa, oaoa = d:dot(oa), oa:dot(oa)
  local A = baba - bard * bard
  if A > 1e-9 then
    local Bq = baba * rdoa - baoa * bard
    local Cq = baba * oaoa - baoa * baoa - r * r * baba
    local h = Bq * Bq - A * Cq
    if h < 0 then return nil end
    local t = (-Bq - sqrt(h)) / A
    local y = baoa + t * bard
    if y > 0 and y < baba then return t >= 0 and t or nil end
  end
  local t1, t2 = sphereHit(o, d, a, r), sphereHit(o, d, b, r)
  if t1 and t2 then return min(t1, t2) end
  return t1 or t2
end
local function boxHit(o, d, c, ax, h)
  local tmin, tmax = -1e9, 1e9
  local p = o - c
  for i = 1, 3 do
    local e, f = ax[i]:dot(p), ax[i]:dot(d)
    if abs(f) > 1e-9 then
      local t1, t2 = (-e - h[i]) / f, (-e + h[i]) / f
      if t1 > t2 then t1, t2 = t2, t1 end
      if t1 > tmin then tmin = t1 end
      if t2 < tmax then tmax = t2 end
      if tmin > tmax then return nil end
    elseif abs(e) > h[i] then return nil end
  end
  if tmax < 0 then return nil end
  return max(0, tmin)
end
local function zoneHit(z, o, d)
  if z.t == 'sphere' then return sphereHit(o, d, z.c, z.r)
  elseif z.t == 'cap' then return capHit(o, d, z.a, z.b, z.r)
  else return boxHit(o, d, z.c, z.ax, z.h) end
end

-- everyone's parts along a ray (not skip's), nearest first: { w, z, t }
local function rayBodies(o, d, maxT, skip)
  local hits = {}
  local function test(w)
    if w ~= skip and w.hitFr and w.refPos and (w.refPos - o):length() < maxT + 3 then
      local Z = zonesOf(w)
      for _, z in ipairs(Z or {}) do
        local t = zoneHit(z, o, d)
        if t and t <= maxT then hits[#hits + 1] = { w = w, z = z, t = t } end
      end
    end
  end
  for _, w in pairs(walkers or {}) do test(w) end
  -- (multiplayer: the other players' characters as they're shown here - 24_mp)
  if mpHitBodies then for _, e in ipairs(mpHitBodies()) do test(e) end end
  table.sort(hits, function(a, b) return a.t < b.t end)
  return hits
end
-- the nearest body along a ray (the crosshair's point - 34_pistol aimPoint)
function healthRayNearest(o, d, maxT, skip)
  if not healthOn() then return nil end
  local h = rayBodies(o, d, maxT, skip)
  return h[1] and h[1].t or nil
end

---------------------------------------------------------------- health
local function hpInit(w)
  if w.hp == nil then w.hp = HEALTH_MAX end
end
local function revive(w)
  w.hp, w.dead, w.hitKicks, w.hpRecent, w.legDmg, w.hpImp, w.hpVhist = HEALTH_MAX, nil, nil, nil, 0, nil, nil
end

-- a blow into his ragdoll (down, or knocked over and tumbling): at the point hit, the way the bullet went (along the
-- ground) and a little up
local function ragKick(w, p, d, k, what)
  local rg = w.rag
  if not (rg and p and d) then return end
  local dh = vec3(d.x, d.y, 0)
  dh = dh:length() > 1e-3 and dh:normalized() or vec3(0, 0, 0)
  local v = (dh + vec3(0, 0, HEALTH_RAG_LIFT)) * (HEALTH_RAG_KICK * (k or 1))
  if rg.mj then
    -- (the physics body - 20_physrag sends these with its next step, waking it if it's lying asleep)
    rg.mjKicks = rg.mjKicks or {}
    rg.mjKicks[#rg.mjKicks + 1] = { p.x, p.y, p.z, v.x, v.y, v.z }
  elseif rg.pts then
    -- (the mod's own: its points near the hit given the speed - their last places moved back by it)
    local h = 1 / (60 * (RAG_SUBSTEPS or 3))
    for _, P in ipairs(rg.pts) do
      if P.p and P.pp then
        local dd = (P.p - p):length()
        if dd < 0.3 then P.pp = P.pp - v * ((1 - dd / 0.3) * h) end
      end
    end
  end
  if what then hLog(string.format('%s on the ground: shot in the %s - the body knocked (%s)', whoOf(w), what, rg.mj and 'physics' or 'own ragdoll')) end
end

local function die(w, dirW, why, p)
  if w.dead then return end
  w.dead, w.hp = true, 0
  w.hitKicks = nil
  hLog(string.format('%s down (%s)', whoOf(w), why or '?'))
  if not w.rag and ragdollStart then
    local push = vec3(0, 0, 0)
    if dirW then push = vec3(dirW.x, dirW.y, 0); if push:length() > 1e-3 then push = push:normalized() * HEALTH_DEATH_PUSH end end
    local ok, r = pcall(ragdollStart, w, push, 'shot')
    if not (ok and r) then hLog('the ragdoll could not start (On foot > Knocked over: "Physics ragdoll when knocked over" off?) - he stays standing at 0') end
    if p and dirW then ragKick(w, p, dirW, 1) end                     -- (and the bullet's own blow, where it hit)
  end
end

-- damage with no hit of a body part (a car, a hard landing)
function healthDamage(w, dmg, why, dirW)
  if not (w and healthOn(w.player or 0)) or w.dead or (dmg or 0) <= 0 then return end
  hpInit(w)
  w.hp = w.hp - dmg
  w.hpHitT, w.hpShowT = nowC(), nowC()
  hLog(string.format('%s: %s - %.0f off, %.0f left', whoOf(w), why or 'hurt', dmg, max(0, w.hp)))
  if w.hp <= 0 then die(w, dirW, why) end
end

-- a bullet into one of his parts: p (world) where it went in, d (world, unit) its way, dmg, k (how much of a
-- full hit: less through other parts)
local function hit(w, z, p, d, dmg, k)
  hpInit(w)
  if w.rag then ragKick(w, p, d, k, (z.side and (z.side:lower() .. ' ') or '') .. (ZONE_NAME[z.kind] or z.kind)) end                            -- (on the ground / tumbling: the body knocked by it)
  if w.dead then return end
  local now = nowC()
  w.hp = w.hp - dmg
  w.hpHitT, w.hpShowT = now, now
  hLog(string.format('%s shot in the %s%s - %.0f off, %.0f left', whoOf(w), z.side and (z.side:lower() .. ' ') or '', ZONE_NAME[z.kind] or z.kind, dmg, max(0, w.hp)))
  if w.hp <= 0 then die(w, d, 'shot in the ' .. (ZONE_NAME[z.kind] or z.kind), p); return end
  -- the kick (not while the ragdoll has him: its own physics)
  local H = w.hitFr
  if not w.rag and H and H.F then
    local bn = ZONE_BONE[z.kind] or 'Spine2'
    bn = bn:gsub('#', z.side or 'Right')
    local f = H.F[bn]
    local pl = p - H.ref
    pl = vec3(pl:dot(H.L), pl:dot(H.B), pl:dot(H.U))
    local dl = vec3(d:dot(H.L), d:dot(H.B), d:dot(H.U))
    local R = HIT_RECIPES[z.kind] or HIT_RECIPES.chest
    local chain = {}
    for _, c in ipairs(R) do chain[#chain + 1] = { (c[1]:gsub('#', z.side or 'Right')), c[2], c[3], c[4] } end
    w.hitKicks = w.hitKicks or {}
    if #w.hitKicks >= 6 then table.remove(w.hitKicks, 1) end
    local hold, dec = R.hold or 0.1, R.dec or 0.3
    w.hitKicks[#w.hitKicks + 1] = { bone = bn, off = (f and f.o) and (pl - vec3(f.o.x, f.o.y, f.o.z)) or vec3(0, 0, 0), dir = dl,
      chain = chain, amp = clampN(k, 0.4, 1.0), t = 0, hold = hold, dec = dec, shakeT = R.shakeT or 0.8,
      sideK = (z.side == 'Left') and 1 or ((z.side == 'Right') and -1 or 0), life = HIT_RISE + hold + dec * 4,
      kind = z.kind }
  end
  -- a hard hit, or several close together: the physics body staggers
  w.hpRecent = w.hpRecent or {}
  w.hpRecent[#w.hpRecent + 1] = { t = now, d = dmg }
  local sum = 0
  for i = #w.hpRecent, 1, -1 do
    local e = w.hpRecent[i]
    if now - e.t > HEALTH_STAGGER_WIN then table.remove(w.hpRecent, i) else sum = sum + e.d end
  end
  -- (an animation - the stagger clip, catch-steps - never the ragdoll: that's only for when he's down)
  local Rs = HIT_RECIPES[z.kind]
  if ((Rs and Rs.stagger and dmg >= HEALTH_STAGGER_DMG * 0.8) or sum >= HEALTH_STAGGER_SUM) and not (w.rag or w.climb or w.car or w.ko or w.react) and botReactPlay and w.L and w.B then
    w.hpRecent = {}
    pcall(botReactPlay, w, botClips and botClips(), botPushLocal(w, d), 'stagger', HEALTH_STAGGER_HARD + dmg / 20)
  end
  -- a leg: a limp, worse with each hit (13_bot botLimpUpdate)
  if z.kind == 'upperleg' or z.kind == 'lowerleg' or z.kind == 'foot' then
    if now - (w.legDmgT or -99) > 20 then w.legDmg = 0 end
    w.legDmg, w.legDmgT = (w.legDmg or 0) + dmg, now
    w.limpPending = { k = clampN(w.legDmg / HEALTH_LEG_LIMP, 0.2, 1), side = (z.side == 'Left') and 'l' or 'r' }
  end
end

-- (a hit from another player's bullet, sent here - 24_mp: on our own character, as if our game had shot it)
function healthHitFrom(w, kind, side, p, d, dmg, k)
  if not (w and healthOn() and HEALTH_DMG[kind]) then return end
  local z = { kind = kind, side = (side == 'Left' or side == 'Right') and side or nil }
  local H = w.hitFr
  -- (where it went in: on our body as it is here (his game showed us a moment ago) - kept within reach of the part)
  if H and H.F then
    local bn = (ZONE_BONE[kind] or 'Spine2'):gsub('#', z.side or 'Right')
    local f = H.F[bn]
    if f and f.o then
      local c = H.ref + H.L * f.o.x + H.B * f.o.y + H.U * f.o.z
      local off = p - c
      if off:length() > 0.3 then p = c + off:normalized() * 0.3 end
    end
  end
  hit(w, z, p, d:normalized(), math.min(dmg, 200), clampN(k, 0, 1))
end

-- A BULLET (34_pistol fire): through everyone in its way, from the muzzle o along d (unit) to tStop (the wall /
-- car it hits)
function healthBullet(shooter, o, d, tStop, mul)
  if not healthOn((shooter and shooter.player) or 0) then return end
  local hits = rayBodies(o, d, tStop, shooter)
  -- (one body's parts overlap - the neck runs into the head, the shoulder into the chest: a part whose way in is
  -- still inside the last part hit of that body is the same wound - unless it's a worse part (out of the arm into
  -- the chest))
  local last, n = {}, 0
  for _, h in ipairs(hits) do
    local lt = last[h.w]
    local dmg0 = HEALTH_DMG[h.z.kind] or 10
    if not (lt and h.t < lt.exit + HIT_OVERLAP and dmg0 <= lt.dmg) then
      local T = h.t + 3
      local te = zoneHit(h.z, o + d * T, d * -1)
      last[h.w] = { exit = te and (T - te) or h.t, dmg = dmg0 }
      n = n + 1
      if n > HEALTH_PEN_MAX then break end
      local k = HEALTH_PEN_K ^ (n - 1)
      local dmg = (HEALTH_DMG[h.z.kind] or 10) * k * (tonumber(mul) or 1)
      if h.w.remote then
        -- (another player: his own game takes the hit - health, the reaction, going down - sent him through the
        -- server; here his character's shown as his game has it)
        if mpSendHit then pcall(mpSendHit, h.w, h.z.kind, h.z.side, o + d * h.t, d, dmg, k) end
      else
        hit(h.w, h.z, o + d * h.t, d, dmg, k)
      end
    end
  end
end

---------------------------------------------------------------- each frame, each walking character (12_walker)
function healthTick(w, vid, dt, pose, ref, L, B, U)
  if not w then return end
  hpInit(w)
  w.hitFr = w.hitFr or {}
  local H = w.hitFr
  H.F, H.ref, H.L, H.B, H.U = pose and pose.bot, ref, L, B, U
  if not healthOn(w.player or 0) then w.hp = HEALTH_MAX; return end
  local now = nowC()
  -- coming back on its own
  if not w.dead and w.hp < HEALTH_MAX and now - (w.hpHitT or -99) > HEALTH_REGEN_DELAY then
    w.hp = min(HEALTH_MAX, w.hp + HEALTH_REGEN * dt)
  end
  if w.dead then return end
  -- hit by a car: once a ragdoll, by its speed
  local rg = w.rag
  if rg and rg.carId and not rg.hpCar then
    rg.hpCar = true
    local v = rg.carV or 0
    if v > HEALTH_CAR_V then healthDamage(w, (v - HEALTH_CAR_V) * HEALTH_CAR_K, string.format('hit by a car at %.0f km/h', v * 3.6)) end
    if w.dead then return end
  end
  -- a hard landing / slammed into something: his speed changed a lot in a moment
  local skip = w.resetSafe or w.climb or w.car or (w.clock or 0) - (w.resetT or -9) < 1.0 or (rg and rg.carId and (rg.t or 0) < 0.6)
  local v = (rg and rg.comV) or w.vWorld
  if v and not skip then
    v = vec3(v.x, v.y, v.z)
    local hist = w.hpVhist or {}
    w.hpVhist = hist
    hist[#hist + 1] = { t = now, v = v }
    while #hist > 2 and now - hist[1].t > 0.1 do table.remove(hist, 1) end
    local dv = (v - hist[1].v):length()
    if dv > 40 then dv = 0; w.hpVhist = nil end                     -- (a teleport, a reset: not a hit)
    local imp = w.hpImp
    if imp then
      imp.peak, imp.t = max(imp.peak, dv), imp.t + dt
      if imp.t > 0.15 then
        w.hpImp = nil
        w.hpImpCool = now + 0.4
        healthDamage(w, (imp.peak - HEALTH_IMPACT_DV) * HEALTH_IMPACT_K, string.format('a hard impact (%.1f m/s)', imp.peak))
      end
    elseif dv > HEALTH_IMPACT_DV and now > (w.hpImpCool or 0) then
      w.hpImp = { peak = dv, t = 0 }
    end
  else
    w.hpVhist, w.hpImp = nil, nil
  end
end

-- the hit kicks laid on his pose (13_bot botPose, after the arms and feet are placed): each turns its bones about
-- their own joints so the hit point goes the way the bullet did, coming on fast and dying away
local function qm(a, b)
  return { a[1] * b[1] - a[2] * b[2] - a[3] * b[3] - a[4] * b[4], a[1] * b[2] + a[2] * b[1] + a[3] * b[4] - a[4] * b[3],
           a[1] * b[3] - a[2] * b[4] + a[3] * b[1] + a[4] * b[2], a[1] * b[4] + a[2] * b[3] - a[3] * b[2] + a[4] * b[1] }
end
local function turn(B, Q, H, fk, bi, ax, a)
  if abs(a) < 1e-4 or ax:length() < 1e-6 then return end
  ax = ax:normalized()
  local hs = sin(a * 0.5)
  local r = { cos(a * 0.5), ax.x * hs, ax.y * hs, ax.z * hs }
  local list = B.desc[bi]
  for _, j in ipairs(list) do Q[j] = qm(r, Q[j]) end
  for ji = 2, #list do fk(list[ji]) end
end
function healthKickPose(w, B, Q, H, fk, dt)
  local K = w.hitKicks
  if not K or #K == 0 or w.rag then return end
  for i = #K, 1, -1 do K[i].t = K[i].t + (dt or 0.016); if K[i].t > K[i].life then table.remove(K, i) end end
  -- his body's own axes as drawn now (his frame: x his left, up z): left from the hips, forward from that
  local iL, iR = B.idx.LeftUpLeg, B.idx.RightUpLeg
  local left = (iL and iR and H[iL] and H[iR]) and (H[iL] - H[iR]) or vec3(1, 0, 0)
  left = vec3(left.x, left.y, 0)
  if left:length() < 1e-4 then left = vec3(1, 0, 0) end
  left = left:normalized()
  local up = vec3(0, 0, 1)
  local fwd = left:cross(up):normalized()
  for _, k in ipairs(K) do
    -- on fast, held, easing off
    local t = k.t
    local e
    if t < HIT_RISE then local x = t / HIT_RISE; e = x * x * (3 - 2 * x)
    elseif t < HIT_RISE + k.hold then e = 1
    else e = exp(-(t - HIT_RISE - k.hold) / k.dec) end
    e = e * k.amp * HIT_REACT_K
    local hb = B.idx[k.bone]
    if hb and H[hb] then
      local hp = H[hb] + k.off
      for _, c in ipairs(k.chain) do
        local bi = B.idx[c[1]]
        if bi and H[bi] then
          local mode, deg = c[2], c[3]
          if mode == 'push' then
            if e > 1e-3 then
              local ax = (hp - H[bi]):cross(k.dir)
              if ax:length() < 1e-4 then ax = up:cross(k.dir) end
              turn(B, Q, H, fk, bi, ax, rad(deg) * e)
            end
          elseif mode == 'flex' then
            -- (about his left: + takes what's above the joint forward - the spine over, the head down; a knee: its
            -- shin back, bending it)
            if e > 1e-3 then turn(B, Q, H, fk, bi, left, rad(deg) * e) end
          elseif mode == 'side' then
            -- (about his forward: + leans its top toward the side hit)
            if e > 1e-3 and k.sideK ~= 0 then turn(B, Q, H, fk, bi, fwd, -rad(deg) * e * k.sideK) end
          elseif mode == 'shake' then
            local hz = c[4] or 8
            local s_ = sin(t * hz * 2 * math.pi) * exp(-t / max(0.05, k.shakeT * 0.4)) * k.amp * HIT_REACT_K
            if abs(s_) > 1e-3 then
              local ax = (hp - H[bi]):cross(k.dir)
              if ax:length() < 1e-4 then ax = up:cross(k.dir) end
              turn(B, Q, H, fk, bi, ax, rad(deg) * s_)
            end
          end
        end
      end
    end
  end
end

-- a reset (13_bot botOnReset): full health, up again
function healthReset(w)
  if not w then return end
  local wasDead = w.dead
  revive(w)
  if wasDead then hLog(whoOf(w) .. ' up again (reset)') end
end

-- (down: no getting up - 15_ragdoll; his muscles limp - 20_physrag)
function healthDown(w) return w and w.dead == true or false end

---------------------------------------------------------------- the bars
local function viewNow(vp, player)
  if not (core_camera and core_camera.getPosition) then return nil end
  local p = tonumber(player) or 0
  local V = {}
  V.pos, V.f, V.r, V.u = darsCamPos(p), darsCamFwd(p), darsCamRight(p), darsCamUp(p)
  if not (V.pos and V.f and V.r and V.u) then return nil end
  V.pos, V.f, V.r, V.u = vec3(V.pos.x, V.pos.y, V.pos.z), vec3(V.f.x, V.f.y, V.f.z), vec3(V.r.x, V.r.y, V.r.z), vec3(V.u.x, V.u.y, V.u.z)
  local fov = darsCamFov(p) or 60
  V.fpx = (vp.Size.y * 0.5) / math.tan(rad(fov) * 0.5)
  V.cx, V.cy = vp.Pos.x + vp.Size.x * 0.5, vp.Pos.y + vp.Size.y * 0.5
  return V
end
local function proj(V, p)
  local d = p - V.pos
  local z = d:dot(V.f)
  if z < 0.1 then return nil end
  return V.cx + V.fpx * d:dot(V.r) / z, V.cy - V.fpx * d:dot(V.u) / z, z
end
local function barCol(k)
  if k > 0.5 then return 0.25 + (1 - k) * 1.3, 0.85, 0.3 end
  return 0.95, 0.25 + k * 1.2, 0.2
end
function healthDrawHud()
  if not im then return end
  -- (multiseat: each player's own viewport - his own bar at its bottom, the others' bars over their heads)
  for _, p in ipairs(darsPlayers()) do
    if healthOn(p) and pcfg(p).healthBars ~= false then
      local vp = darsPlayerViewport(p)
      if vp then
        local pid = darsPlayerVid(p)
        local me = pid and walkers and walkers[pid]
        local onFoot = me and darsPlayerOnFoot(p)
        -- (anyone else on foot - another character drawn by 12_walker: a bar over his head)
        local anyF = false
        for vid, ww in pairs(walkers or {}) do if vid ~= pid and ww.hitFr then anyF = true end end
        local others = mpHitBodies and mpHitBodies() or {}
        if #others > 0 then anyF = true end
        if onFoot or anyF then
          local flags = bit.bor(im.WindowFlags_NoDecoration or 0, im.WindowFlags_NoInputs or 0, im.WindowFlags_NoBackground or 0,
            im.WindowFlags_NoSavedSettings or 0, im.WindowFlags_NoFocusOnAppearing or 0, im.WindowFlags_NoNav or 0)
          im.SetNextWindowPos(im.ImVec2(vp.Pos.x, vp.Pos.y))
          im.SetNextWindowSize(im.ImVec2(vp.Size.x, vp.Size.y))
          im.Begin('##darsHealthHud' .. (p == 0 and '' or tostring(p)), nil, flags)
          pcall(function()
            local dl = im.GetWindowDrawList()
            local function col(r, g_, b_, a_) return im.GetColorU322(im.ImVec4(r, g_, b_, a_)) end
            local function bar(x, y, wd, ht, k, a)
              im.ImDrawList_AddRectFilled(dl, im.ImVec2(x - 1, y - 1), im.ImVec2(x + wd + 1, y + ht + 1), col(0, 0, 0, 0.55 * a), 2)
              local r, g_, b_ = barCol(k)
              if k > 0 then im.ImDrawList_AddRectFilled(dl, im.ImVec2(x, y), im.ImVec2(x + wd * k, y + ht), col(r, g_, b_, 0.9 * a), 2) end
            end
            -- yours: bottom middle
            if onFoot and me then
              local k = clampN((me.hp or HEALTH_MAX) / HEALTH_MAX, 0, 1)
              local wd, ht = 260, 12
              local x, y = vp.Pos.x + vp.Size.x * 0.5 - wd * 0.5, vp.Pos.y + vp.Size.y - 64
              bar(x, y, wd, ht, k, 1)
              local txt = me.dead and 'DOWN - reset (R) to get up' or string.format('%d', math.floor((me.hp or HEALTH_MAX) + 0.5))
              im.ImDrawList_AddText1(dl, im.ImVec2(x + 1, y - 17 + 1), col(0, 0, 0, 0.6), txt)
              im.ImDrawList_AddText1(dl, im.ImVec2(x, y - 17), me.dead and col(1, 0.4, 0.3, 1) or col(1, 1, 1, 0.9), txt)
            end
            -- anyone else's: over his head - shown while hurt, and a few seconds after a hit
            local V = anyF and viewNow(vp, p)
            if V then
              local list = {}
              for fid, fw in pairs(walkers or {}) do if fid ~= pid then list[#list + 1] = fw end end
              for _, e in ipairs(others) do list[#list + 1] = e end
              for _, fw in ipairs(list) do
                local Hf = fw and fw.hitFr
                local f = Hf and Hf.F and Hf.F.Head
                if f and f.o then
                  local k = clampN((fw.hp or HEALTH_MAX) / HEALTH_MAX, 0, 1)
                  local since = nowC() - (fw.hpShowT or -99)
                  local a = (k < 0.999 or fw.dead) and 1 or clampN(1 - (since - 3) / 1, 0, 1)
                  if a > 0.01 then
                    local hw = Hf.ref + Hf.L * f.o.x + Hf.B * f.o.y + Hf.U * f.o.z + vec3(0, 0, 0.32)
                    local sx, sy, z = proj(V, hw)
                    if sx and z < 80 then
                      local wd = clampN(500 / z, 40, 110)
                      local ht = clampN(60 / z, 4, 8)
                      bar(sx - wd * 0.5, sy - ht, wd, ht, k, a)
                      if fw.dead then
                        im.ImDrawList_AddText1(dl, im.ImVec2(sx - 18, sy - ht - 16), col(1, 0.4, 0.3, a), 'DOWN')
                      end
                    end
                  end
                end
              end
            end
          end)
          im.End()
        end
      end
    end
  end
end

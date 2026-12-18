-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms: SOUNDS ON FOOT - footsteps (the moment each foot is put down, by what he's standing on and how
-- fast he's going), into the water and out, going under and coming up, swimming. The sounds are the mod's
-- own files (art/sound/driverArms/), played by the walker itself at his feet (driverArmsSender.sfx).
-- What he's standing on: the game's surface type under the walker's ball (driverArmsSender -> onWalkerGround).

SFX_ON = true
SFX_VOL = 0.45                           -- everything this loud (x)
SFX_SURF_VOL = { grass = 0.7 }           -- a surface's steps this loud (x, on top)
SFX_STEP_RUN_V = 2.6                     -- faster than this: the running steps (m/s)
SFX_STEP_GAP = 0.14                      -- the same foot not again sooner than this (s)
SFX_STEP_VOL = { walk = { 0.45, 0.7 }, run = { 0.75, 1.0 } }   -- quietest - loudest, by speed
SFX_CROUCH_K = 0.5                       -- crouched: this loud
SFX_SHUFFLE_K = 0.35                     -- a step on the spot (turning, standing): this loud
SFX_LAND_K = 1.3                         -- a landing: this loud (x)
SFX_PITCH = 0.05                         -- pitch varied by up to this (+-)
-- the sets: how many of each (art/sound/driverArms/<set>_<n>.ogg)
SFX_SETS = { concrete_walk = 8, concrete_run = 8, metal_walk = 6, metal_run = 10, dirt_walk = 8, dirt_run = 8,
             grass_walk = 8, grass_run = 8 }
-- the game's surface types -> our sets (lua/common/particles.json's ids)
SFX_SURFACE = { [2] = 'metal', [3] = 'metal', [5] = 'metal', [6] = 'concrete', [7] = 'grass', [10] = 'concrete', [11] = 'concrete',
                [12] = 'concrete', [13] = 'concrete', [14] = 'dirt', [15] = 'dirt', [16] = 'dirt', [17] = 'dirt', [18] = 'dirt',
                [19] = 'dirt', [20] = 'grass', [21] = 'concrete', [22] = 'dirt', [29] = 'concrete', [30] = 'concrete', [31] = 'grass' }
SFX_DEFAULT = 'concrete'
-- landings (from the air on to his feet): light / heavy by how fast he comes down
SFX_LAND_HEAVY_V = 4.5                   -- coming down at least this fast: the heavy landing (m/s)
SFX_LAND_MIN_V = 1.5                     -- ... slower than this: just his steps (m/s)
SFX_LAND_VOL = { 0.6, 1.0 }              -- quietest (light, barely) - loudest (heavy, hard)
SFX_LAND_N = 3                           -- variations of each
-- the wind rushing past: in the air fast - flung by a car, falling (the game's own wind sound, looped)
SFX_WIND_FILE = 'art/sound/wind.ogg'
SFX_WIND_V = { 7, 28 }                   -- from this fast - full at this fast (m/s)
SFX_WIND_VOL = 0.9                       -- at its loudest
-- the water
SFX_SPLASH_V = 2.0                       -- into the water coming down at least this fast: the splash (m/s)
SFX_SWIM_VOL = { 0.25, 0.8 }             -- the swimming sound: treading - swimming fast
SFX_UNDER_VOL = 0.55                     -- under the water: its bubbling this loud
-- the body and the voice (the user's recordings, levelled to the steps)
SFX_SETS.effort, SFX_SETS.effort_soft, SFX_SETS.pain, SFX_SETS.rag_impact, SFX_SETS.rag_roll, SFX_SETS.groan, SFX_SETS.huge_impact = 3, 2, 7, 2, 2, 3, 2
SFX_VOICE_VOL = 0.85                     -- the grunts, breaths and pain this loud (x)
SFX_JUMP_STAND_P = 0.5                   -- a standing jump: a grunt this often (running jumps, climbs, vaults: always)
SFX_JUMP_RUN_V = 2.0                     -- faster than this (m/s): a running jump
SFX_PAIN_V = { 4, 12 }                   -- hit by a car at least this fast (m/s): pain - this fast: the big yell
SFX_PAIN_GAP = 2.0                       -- pain at most once in this long (s)
SFX_HURT_T = { 1.5, 4.5 }                -- lying hurt after a hard hit: a groan this long after he's still (s), another later
SFX_RAG_IMPACT_V = { 2.0, 9.0 }          -- a part of him hitting the ground this fast (m/s): the thud - its loudest at
SFX_RAG_IMPACT_GAP = 0.25                -- thuds at most this often (s)
SFX_RAG_ROLL_V = 1.6                     -- along the ground faster than this (m/s): the tumbling / rolling
SFX_RAG_PARTS = { 'Hips', 'Spine2', 'Head' }
SFX_WALLUP_STEP = 0.26                   -- the wall run-up's steps this far apart (s)
SFX_SLIDE_VOL = 0.63                     -- the slide's loop at its loudest
SFX_SLIDE_AT = 11                        -- the slide heard from this frame of going into it (15 fps: his body down on the ground)
SFX_SPRINT_V = 4.6                       -- faster than this (m/s): sprinting
SFX_BREATH_T = { 3, 5 }                  -- sprinting this long (s): the heavy breathing starts - full by
SFX_BREATH_REST = 0.6                    -- stopped: it eases off this much a second (of sprint time)
SFX_BREATH_VOL = 0.25                   -- (a steady loop: much quieter than the steps to sound as loud)
SFX_SCREAM_T = 0.25                      -- falling this long (s) ...
SFX_SCREAM_H = 6.0                       -- ... with this far to fall still (m), or already falling SFX_SCREAM_V: he screams (till
SFX_SCREAM_V = 11.0                      -- he lands) - only a fall from a great height, not flung by a car (that's pain)
SFX_HUGE_V = 11.0                        -- hitting the ground this fast (m/s) from a fall: the big body impact and the worst pain
SFX_TUMBLE_PAIN_GAP = 0.5                -- tumbling: a pain grunt with each hard re-impact, at most this often (s)
SFX_SCREAM_LEN = { 6.0, 5.4 }            -- (each scream's length: not looped round)
SFX_GROAN_GAP = 1.1                      -- limping: a light groan on the hurt foot's step at most this often (s)

-- (the walker's own script: a command to it - 13_bot's walkerCmd is local to it)
local function walkerCmd(w, cmd)
  local v = w and w.vid and scenetree and scenetree.findObjectById and scenetree.findObjectById(w.vid)
  if v and v.queueLuaCommand then v:queueLuaCommand(cmd) end
end

walkerGround = walkerGround or {}        -- vid -> the game's surface type under him
local sfxLast = {}                       -- set -> the variation played last (not twice running)
local sfxLogged = {}

function M.onWalkerGround(vid, id, m1, m2, own)
  walkerGround[vid] = tonumber(id)
  if not sfxLogged['g' .. tostring(vid)] then
    sfxLogged['g' .. tostring(vid)] = true
    log('I', logTag, string.format('Sounds: standing on surface %d (%s) - the collision reported %s / %s, the ball\'s own %s',
      tonumber(id) or -1, SFX_SURFACE[tonumber(id) or -1] or SFX_DEFAULT .. ' (not known: the default)', tostring(m1), tostring(m2), tostring(own)))
  end
end

-- (diving - the camera dive, the jump's dive, its roll, or just after them: his landing is meant, not a hit -
-- the screen's hit effect left off for it; a ragdoll from the dive too, unless it's a huge fall)
CAMFX_DIVE_AFTER = 1.5
function sfxDiving(w)
  if not w then return false end
  local now = w.clock or os.clock()
  if w.sdive or (w.jump and w.jump.dive) then return true end
  if w.sdEndT and now - w.sdEndT < CAMFX_DIVE_AFTER then return true end
  if w.diveRollT and now - w.diveRollT < CAMFX_DIVE_AFTER then return true end
  if w.rag and w.rag.why == 'dive fall' then return true end
  return false
end

-- (finding what plays after a reset: his voice - pain, screams, groans, efforts - and any sound in the first
-- 3 s after one, logged with what he was doing)
SFX_LOG_VOICE = false
local function sfxWhy(w, name, loop)
  if not SFX_LOG_VOICE then return end
  local voiceLike = name:find('pain') or name:find('scream') or name:find('groan') or name:find('huge') or name:find('effort')
  local sinceReset = (w.clock or 0) - (w.resetT or -99)
  if not (voiceLike or sinceReset < 3) then return end
  log('I', logTag, string.format('Sounds: %s%s - %.1f s after a reset | ragdoll %s, in the air %s, climbing %s, knocked over %s, jump %s, dive %s, limping %s, state %s',
    name, loop and ' (loop)' or '', sinceReset, tostring(w.rag ~= nil), tostring(w.inAir == true), tostring(w.climb and w.climb.phase or false),
    tostring(w.ko and (w.ko.phase or true) or false), tostring(w.jump ~= nil), tostring(w.sdive ~= nil), tostring(w.limp ~= nil), tostring(w.sig)))
end
local function sfxSend(w, name, vol, pitch)
  if not (SFX_ON and w and w.vid) then return end
  if cfg and cfg.walkSounds == false then return end
  vol = (vol or 1) * SFX_VOL
  if vol < 0.01 then return end
  pcall(sfxWhy, w, name, false)
  walkerCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.sfx then s.sfx(%q, %.3f, %.3f) end', name, vol, pitch or 1))
end
local function sfxLoopSend(w, name, vol, pitch)
  if not (w and w.vid) then return end
  local key = name
  w.sfxLoops = w.sfxLoops or {}
  local was = w.sfxLoops[key] or 0
  vol = (SFX_ON and not (cfg and cfg.walkSounds == false)) and (vol or 0) * SFX_VOL or 0
  -- (sent when it changes enough - not every frame)
  if math.abs(vol - was) < 0.03 and not (vol == 0 and was > 0) then return end
  w.sfxLoops[key] = vol
  if was <= 0 and vol > 0 then pcall(sfxWhy, w, name, true) end
  walkerCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.sfxLoop then s.sfxLoop(%q, %.3f, %.3f) end', name, vol, pitch or 1))
end

-- one of a set, not the one played last
local function sfxPick(set)
  local n = SFX_SETS[set] or 1
  local last = sfxLast[set]
  local k = math.random(n)
  if n > 1 and k == last then k = (k % n) + 1 end
  sfxLast[set] = k
  return string.format('%s_%d', set, k)
end

function sfxSurfaceOf(w)
  local id = walkerGround[w.vid]
  return (id and SFX_SURFACE[id]) or SFX_DEFAULT
end

-- a foot put down (13_bot's feet: the moment it's planted). kind: nil - walking / running, 'shuffle' - a step
-- on the spot, 'car' - stepping out of / into a car (19_car)
function sfxFoot(w, side, kind)
  if not (SFX_ON and w) or w.rag then return end
  if (w.climb or (w.car and w.car.phase == 'clip')) and kind ~= 'car' then return end   -- (getting in / out of a car: its own steps - 19_car; walking up to it: his own)
  local now = w.clock or os.clock()
  w.sfxFootT = w.sfxFootT or {}
  if now - (w.sfxFootT[side] or -9) < SFX_STEP_GAP then return end
  -- (both feet down at once - starting off, a landing: one sound, not two on top of each other)
  if now - (w.sfxAnyT or -9) < 0.07 then return end
  w.sfxFootT[side], w.sfxAnyT = now, now
  -- (deep in water: no steps - the water's own sounds)
  local s = walkerWater and walkerWater[w.vid]
  if s and s.surf and w.refPos and s.surf - (w.refPos.z + (w.ballStand or -0.66)) > 0.5 then return end
  local v = w.vWorld and math.sqrt(w.vWorld.x * w.vWorld.x + w.vWorld.y * w.vWorld.y) or 0
  if kind == 'car' then v = 1.0 end                                 -- (stepping in / out: a walking step)
  -- (just landed: the landing's own sound has it - not steps on top)
  if now - (w.sfxLandT or -9) < 0.3 then return end
  local landing = false
  local gait = (v > SFX_STEP_RUN_V) and 'run' or 'walk'
  local rng = SFX_STEP_VOL[gait]
  local k = (gait == 'run') and clampN((v - SFX_STEP_RUN_V) / 3.5, 0, 1) or clampN(v / SFX_STEP_RUN_V, 0, 1)
  local vol = rng[1] + (rng[2] - rng[1]) * k
  if w.crouch then vol = vol * SFX_CROUCH_K end
  if kind == 'shuffle' then vol = vol * SFX_SHUFFLE_K end
  if landing then vol = vol * SFX_LAND_K end
  local sfc = sfxSurfaceOf(w)
  vol = vol * (SFX_SURF_VOL[sfc] or 1)
  local set = sfc .. '_' .. gait
  if not SFX_SETS[set] then set = SFX_DEFAULT .. '_' .. gait end
  sfxSend(w, sfxPick(set), vol, 1 + (math.random() * 2 - 1) * SFX_PITCH)
  -- (limping: a light groan now and then as the hurt leg takes his weight - fewer as it wears off)
  local L = w.limp
  if L and kind ~= 'car' and side == ((L.side == 'l') and 1 or 2) and now - (w.sfxGroanT or -9) > SFX_GROAN_GAP
     and math.random() < 0.35 + 0.6 * (L.k or 0) then
    w.sfxGroanT = now
    sfxSend(w, sfxPick('groan'), SFX_VOICE_VOL * (0.6 + 0.4 * (L.k or 0)), 1 + (math.random() * 2 - 1) * 0.04)
  end
end

-- a clip's own steps: each foot put down (its toe back at its lowest, slowing), found once from the clip
function sfxClipSteps(clip)
  if clip._sfxSteps then return clip._sfxSteps end
  local B = botData and botData()
  local ev = {}
  if B and botClipFK and clip.frames then
    local hs, ps = { {}, {} }, { {}, {} }
    for f = 0, clip.n - 1 do
      local okF, H = pcall(botClipFK, B, clip, f, false)
      local hz = clip.frames[f + 1] and clip.frames[f + 1][3] or 0
      for si, sd in ipairs({ 'Left', 'Right' }) do
        local t = okF and H and H[B.idx[sd .. 'ToeBase']]
        hs[si][f] = t and (t.z + hz) or 9
        ps[si][f] = t
      end
    end
    for si = 1, 2 do
      local lo = 9
      for f = 0, clip.n - 1 do lo = math.min(lo, hs[si][f]) end
      -- (a step: the toe comes back down to a low point - near its lowest in the clip - after it was lifted)
      local up, base = false, lo
      for f = 1, clip.n - 2 do
        local h = hs[si][f]
        if h > base + 0.08 then up = true end
        if up and h < lo + 0.08 and h <= hs[si][f + 1] and h <= hs[si][f - 1] then
          up, base = false, h
          ev[#ev + 1] = { f = f, side = si }
        end
      end
    end
  end
  clip._sfxSteps = ev
  return ev
end
-- getting up out of a slide: its own steps (the locomotion's feet don't see them under it)
function sfxSlideOutSteps(w)
  local so = w.slideOut
  -- (out of a landing roll to a stop: its steps too)
  if not so and w.landC and w.landC.steps then so = w.landC end
  if not so then w.sfxSo = nil; return end
  if w.sfxSo ~= so then w.sfxSo, w.sfxSoF = so, (so.f or 0) - 0.001 end   -- (from where it starts - a clip taken up part way in)
  local f0, f1 = w.sfxSoF, so.f
  w.sfxSoF = f1
  for _, e in ipairs(sfxClipSteps(so.clip)) do
    if e.f > f0 and e.f <= f1 then
      w.sfxFootT = w.sfxFootT or {}; w.sfxFootT[e.side] = -9; w.sfxAnyT = -9   -- (not held back by a step just before)
      sfxFoot(w, e.side)
    end
  end
end
-- a long sprint: heavy breathing, on while he keeps it up and for a while after he stops
function sfxBreath(w, dt)
  local hv = w.vWorld and math.sqrt(w.vWorld.x ^ 2 + w.vWorld.y ^ 2) or 0
  local run = hv > SFX_SPRINT_V and not w.inAir and not w.rag and not w.climb
  if run then w.sfxExert = math.min(SFX_BREATH_T[2] + 4, (w.sfxExert or 0) + dt)
  elseif not w.inAir then w.sfxExert = math.max(0, (w.sfxExert or 0) - dt * SFX_BREATH_REST) end
  local k = clampN(((w.sfxExert or 0) - SFX_BREATH_T[1]) / (SFX_BREATH_T[2] - SFX_BREATH_T[1]), 0, 1)
  if w.rag or (w.climb and w.climb.phase == 'swim') then k = 0 end
  w.sfxBreathK = (w.sfxBreathK or 0) + (k - (w.sfxBreathK or 0)) * math.min(1, dt / 0.5)
  sfxLoopSend(w, 'breath_loop', w.sfxBreathK > 0.03 and SFX_BREATH_VOL * SFX_VOICE_VOL * w.sfxBreathK or 0, 0.97 + 0.06 * w.sfxBreathK)
end
-- a long fall / flung a long way: a scream, cut off as he lands
function sfxScream(w, dt)
  local rg = w.rag
  local inAir = (rg and rg.flying) or (w.inAir and not w.climb and not rg)
  local vz = (rg and rg.comV and rg.comV.z) or (w.vWorld and w.vWorld.z) or 0
  -- (flung by a car: his pain, not this)
  local carry = rg and rg.carId
  local falling = rg and inAir and not carry and vz < -3                    -- (only as a ragdoll: not a jump, a dive, a drop he lands)
  w.sfxFallT = falling and (w.sfxFallT or 0) + dt or 0
  -- (how far down the ground is - looked at now and then while he falls)
  if falling then
    w.sfxDropChk = (w.sfxDropChk or 0) - dt
    if w.sfxDropChk <= 0 then
      w.sfxDropChk = 0.1
      local p = (rg and rg.pts and rg.idx and rg.pts[rg.idx.Hips].p) or w.refPos
      local okR, t = pcall(castRayStatic, p, vec3(0, 0, -1), 60)
      w.sfxDropH = (okR and type(t) == 'number') and t or 0
    end
  else w.sfxDropH = nil end
  local sc = w.sfxScr
  if not sc and falling and w.sfxFallT > SFX_SCREAM_T and ((w.sfxDropH or 0) > SFX_SCREAM_H or -vz > SFX_SCREAM_V)
     and not (rg and rg.waterSurf) and not w.sfxScreamed then
    local k = math.random(2)
    sc = { name = 'scream_' .. k, t = 0, len = SFX_SCREAM_LEN[k] }
    w.sfxScr, w.sfxScreamed = sc, true
  end
  if not inAir then w.sfxScreamed = nil end                          -- (one per fall)
  if sc then
    sc.t = sc.t + dt
    local on = inAir and sc.t < sc.len
    sfxLoopSend(w, sc.name, on and SFX_VOICE_VOL or 0, 1.0)
    if not on then w.sfxScr = nil end
  end
end

-- one of a set (or a named one), as loud as the steps x vol, pitch varied a little
local function sfxOne(w, set, vol, pv)
  local name = SFX_SETS[set] and sfxPick(set) or set
  sfxSend(w, name, vol, 1 + (math.random() * 2 - 1) * (pv or SFX_PITCH))
end
local function voice(w, set, vol) sfxOne(w, set, (vol or 1) * SFX_VOICE_VOL, 0.04) end
local function pain(w, big, vol)
  local now = w.clock or os.clock()
  if now - (w.sfxPainT or -9) < SFX_PAIN_GAP then return end
  w.sfxPainT = now
  voice(w, big and 'pain_8' or 'pain', vol)
end

-- what he's started / stopped doing since last frame: the grunts, the grab, the pain, the get-up
local function sfxEvents(w, dt)
  local now = w.clock or os.clock()
  local cl = w.climb
  local ph = cl and cl.phase or nil
  local was, wasCl = w.sfxPh, w.sfxCl
  local newCl = cl ~= wasCl
  -- jumps: a running one always grunts, a standing one now and then
  local j = w.jump
  if j and not w.sfxJump and (j.phase == 'push' or j.phase == 'charge') and not cl and not w.rag then
    local hv = w.vWorld and math.sqrt(w.vWorld.x ^ 2 + w.vWorld.y ^ 2) or 0
    if hv > SFX_JUMP_RUN_V or math.random() < SFX_JUMP_STAND_P then voice(w, 'effort') end
  end
  w.sfxJump = j
  -- climbing / hanging / over things
  if ph ~= was or newCl then
    if ph == 'up' then
      if w.sfxWasAir and newCl then sfxOne(w, 'grab', 1.0) end         -- (caught it in the air)
      voice(w, 'effort')                                              -- (pulling himself up)
    elseif ph == 'hang' and (was == 'hop' or was == 'drop' or was == 'wjump' or was == 'corner' or was == 'wallup' or was == 'wallup2') then
      sfxOne(w, 'grab', 1.0)
      if was == 'wallup' or was == 'wallup2' then voice(w, 'effort') end
    elseif ph == 'vault' or ph == 'trav' then voice(w, 'effort')
    elseif ph == 'wallup2' then voice(w, 'effort')                    -- (the second push)
    end
    -- (over it and down: his feet on the ground again)
    if not ph and (was == 'vault' or was == 'trav' or was == 'jdown') and not w.inAir and not w.rag then
      local sfc = sfxSurfaceOf(w)
      local hard = was == 'jdown' and math.sqrt(2 * 9.81 * (w.sfxJdD or 0)) > SFX_LAND_HEAVY_V
      local set = string.format('land_%s_%s', sfc, hard and 'heavy' or 'light')
      SFX_SETS[set] = SFX_SETS[set] or SFX_LAND_N
      sfxOne(w, set, SFX_LAND_VOL[2] * (hard and 0.9 or 0.65) * (SFX_SURF_VOL[sfc] or 1), SFX_PITCH * 0.6)
      w.sfxLandT = now
    end
    cl = w.climb
  end
  -- (the grab: the hands meeting the edge, jumping up to hang - as the reach ends)
  if ph == 'grab' and cl and cl.wEnd and (cl.f or 0) >= cl.wEnd and not cl.sfxGrab then
    cl.sfxGrab = true
    sfxOne(w, 'grab', 1.0)
  end
  -- (the wall run-up: his feet on the wall - your running steps, quick; at the top, holding: a grunt)
  if (ph == 'wallup' or ph == 'wallup2') and cl then
    cl.sfxStepT = (cl.sfxStepT or SFX_WALLUP_STEP * 0.5) + dt
    if not cl.hold and cl.sfxStepT >= SFX_WALLUP_STEP and (cl.sfxSteps or 0) < 5 then
      cl.sfxStepT, cl.sfxSteps = 0, (cl.sfxSteps or 0) + 1
      sfxOne(w, 'concrete_run', 0.85)
    end
    if cl.hold and not cl.sfxHold then cl.sfxHold = true; voice(w, 'effort') end
  end
  if ph == 'jdown' and cl then w.sfxJdD = cl.D end
  w.sfxPh, w.sfxCl = ph, w.climb
  -- the ragdoll: hit by a car (pain), getting up (a breath), lying hurt (a groan or two)
  local rg = w.rag
  if rg and rg ~= w.sfxRag then
    w.sfxRag = rg
    local v = rg.carV or 0
    if v >= SFX_PAIN_V[1] then
      rg.sfxHard = true
      pcall(camFxHit, clampN((v - SFX_PAIN_V[1]) / 12, 0, 1), v >= 22)
      pain(w, v >= SFX_PAIN_V[2], 0.8 + 0.2 * clampN((v - SFX_PAIN_V[1]) / (SFX_PAIN_V[2] - SFX_PAIN_V[1]), 0, 1))
    end
  elseif not rg and w.sfxRag then
    w.sfxRag = nil
    if not (walkerWater and walkerWater[w.vid] and w.climb and w.climb.phase == 'swim') then voice(w, 'effort_soft', 0.8) end
  end
  if rg and rg.sfxHard and rg.pts then
    local still = rg.comV and rg.comV:length() < 0.3
    rg.sfxStillT = still and (rg.sfxStillT or 0) + dt or 0
    local n = rg.sfxGroans or 0
    if n < 2 and rg.sfxStillT > SFX_HURT_T[n + 1] then
      rg.sfxGroans = n + 1
      w.sfxPainT = -9                                                 -- (a groan isn't held back by the hit's pain)
      pain(w, false, 0.45)
    end
  end
end

-- the ragdoll against the ground: a thud as a part of him comes down on it hard, the tumbling after
local function sfxRagdoll(w, dt)
  local rg = w.rag
  if not (rg and rg.pts and rg.idx and dt > 0) then w.sfxRagV = nil; return end
  local now = w.clock or os.clock()
  w.sfxRagV = w.sfxRagV or {}
  local best = 0
  for _, nm in ipairs(SFX_RAG_PARTS) do
    local q = rg.pts[rg.idx[nm] or -1]
    if q and q.p then
      local prev = w.sfxRagV[nm]
      local vz = prev and (q.p.z - prev.z) / dt or 0
      local near = q.floor and q.floor > -1e8 and (q.p.z - q.floor - (q.r or 0.1)) < 0.12
      if prev and prev.vz and near and prev.vz < -SFX_RAG_IMPACT_V[1] and (vz - prev.vz) > 1.5 then best = math.max(best, -prev.vz) end
      w.sfxRagV[nm] = { z = q.p.z, vz = vz }
    end
  end
  -- (and the whole of him coming down out of the air - feet or arms first as often as not)
  local vzc = rg.comV and rg.comV.z or 0
  if w.sfxRagFly and not rg.flying and (w.sfxRagVz or 0) < -SFX_RAG_IMPACT_V[1] then best = math.max(best, -(w.sfxRagVz or 0)) end
  w.sfxRagFly, w.sfxRagVz = rg.flying, vzc
  local hv = rg.comV and math.sqrt(rg.comV.x ^ 2 + rg.comV.y ^ 2) or 0
  if best > 0 and now - (w.sfxImpT or -9) > SFX_RAG_IMPACT_GAP then
    w.sfxImpT = now
    local k = clampN((best - SFX_RAG_IMPACT_V[1]) / (SFX_RAG_IMPACT_V[2] - SFX_RAG_IMPACT_V[1]), 0, 1)
    local sfc = sfxSurfaceOf(w)
    local huge = best >= SFX_HUGE_V and not rg.carId and not rg.sfxHuge
    if huge then
      -- (a huge fall: the body hitting the ground, and the worst of his pain)
      rg.sfxHuge = true
      pcall(camFxHit, 1.0, true)
      sfxOne(w, 'huge_impact', 1.0, 0.04)
      w.sfxPainT = -9
      pain(w, true, 1.0)
    else
      sfxOne(w, 'rag_impact', (0.45 + 0.55 * k) * (SFX_SURF_VOL[sfc] or 1), 0.06)
      if best >= CAMFX_RAG_V and not sfxDiving(w) then pcall(camFxHit, clampN((best - CAMFX_RAG_V) / 7, 0, 1), best >= (SFX_HUGE_V or 11) + 2) end
      -- (each hard re-impact as he tumbles: a pain grunt)
      if best > SFX_RAG_IMPACT_V[1] + 1 and now - (w.sfxTumbleT or -9) > SFX_TUMBLE_PAIN_GAP and now - (w.sfxPainT or -9) > 0.4 then
        w.sfxTumbleT = now
        voice(w, 'pain_' .. math.random(5), 0.5 + 0.4 * k)
      end
    end
    -- (and him tumbling on from it)
    if hv > SFX_RAG_ROLL_V * 0.7 then w.sfxRollAt = now + 0.12; w.sfxRollK = clampN(hv / 6, 0.4, 1) end
    -- (a hard fall: hurt on the ground after)
    if best > 6 then rg.sfxHard = true end
  end
  -- (tumbling / rolling along the ground: one roll after another while it lasts)
  local onGround = not rg.flying
  if onGround and hv > SFX_RAG_ROLL_V and now >= (w.sfxRollNext or 0) and not w.sfxRollAt then
    w.sfxRollAt, w.sfxRollK = now, clampN(hv / 6, 0.35, 1)
  end
  if w.sfxRollAt and now >= w.sfxRollAt then
    w.sfxRollAt = nil
    if now >= (w.sfxRollNext or 0) then
      w.sfxRollNext = now + 0.7
      sfxOne(w, 'rag_roll', 0.75 * (w.sfxRollK or 0.6) * (SFX_SURF_VOL[sfxSurfaceOf(w)] or 1), 0.05)
    end
  end
end


-- every loop of his silenced (into a car - 19_car - and while you drive)
function sfxSilence(w)
  if not w then return end
  for name, v in pairs(w.sfxLoops or {}) do if v > 0 then sfxLoopSend(w, name, 0, 1) end end
  w.sfxWindK, w.sfxSlideK, w.sfxWrunK, w.sfxBreathK = 0, 0, 0, 0
end

-- every frame on foot: the water's sounds - in with a splash, under and up again, swimming
function sfxTick(w, dt)
  if not (SFX_ON and w and w.refPos) then return end
  -- (not on foot - you're in a car: the walker's put away, riding along with it - every loop of his silenced, and
  -- nothing new started: the wind loop took the car's speed for his own, flying, and roared while you drove)
  -- (multiseat: each walker's own player - the one he belongs to; a walker no player walks is put away)
  local wp = w.player or darsWalkerPlayer(w.vid)
  local okP, pv = pcall(function() return be:getPlayerVehicleID(wp or 0) end)
  if wp == nil or (okP and pv and pv ~= w.vid) then
    sfxSilence(w)
    return
  end
  pcall(sfxEvents, w, dt)
  -- (hurt: lying hurt after a hard hit, then limping - the vignette held, wearing off with the limp)
  local hk = 0
  if w.rag and w.rag.sfxHard then hk = 0.8 end
  if w.limp then hk = math.max(hk, (w.limp.k or 0) * clampN((w.limp.t or 0) / 0.6, 0, 1)) end
  if camFx then camFx.hurt = (camFx.hurt or 0) + (hk - (camFx.hurt or 0)) * math.min(1, dt / 0.5) end
  pcall(sfxRagdoll, w, dt)
  -- the loops: the slide (its start, then the loop while it lasts), the wall run along a wall
  -- (the slide heard once his body's down on the ground - not through the running strides into it)
  local sl = w.slide
  local down = sl and (not sl.g or sl.ph ~= 'in' or (sl.f or 0) >= SFX_SLIDE_AT)
  if down and w.sfxSlide ~= sl then w.sfxSlide = sl; sfxOne(w, 'slide_start', SFX_SLIDE_VOL, 0.04) end
  if not sl then w.sfxSlide = nil end
  local slV = 0
  if down then
    local hv = w.vWorld and math.sqrt(w.vWorld.x ^ 2 + w.vWorld.y ^ 2) or 0
    slV = SFX_SLIDE_VOL * clampN(hv / 4, 0.3, 1) * (SFX_SURF_VOL[sfxSurfaceOf(w)] or 1)
  end
  w.sfxSlideK = (w.sfxSlideK or 0) + (slV - (w.sfxSlideK or 0)) * math.min(1, dt / (slV > (w.sfxSlideK or 0) and 0.25 or 0.12))
  sfxLoopSend(w, 'slide_loop', w.sfxSlideK > 0.02 and w.sfxSlideK or 0, 1.0)
  local wr = w.climb and w.climb.phase == 'wrun'
  w.sfxWrunK = (w.sfxWrunK or 0) + ((wr and 0.8 or 0) - (w.sfxWrunK or 0)) * math.min(1, dt / 0.08)
  sfxLoopSend(w, 'wallrun_loop', w.sfxWrunK > 0.02 and w.sfxWrunK or 0, 1.0)
  pcall(sfxSlideOutSteps, w)
  pcall(sfxBreath, w, dt)
  pcall(sfxScream, w, dt)
  -- landing on his feet: from the air (not a ragdoll, not into a climb / the water), light or heavy
  local inAir = w.inAir and not w.rag and not w.climb
  local vzNow = (w.vWorld and w.vWorld.z) or 0
  if inAir then w.sfxFallV = math.max(w.sfxFallV or 0, -vzNow)
  elseif w.sfxWasAir and not w.rag and not w.climb and not w.ko and (w.clock or 0) - (w.resetT or -9) > 2.0 then   -- (not the reset's own drop)
    local vd = w.sfxFallV or 0
    if w.sfxLandV and (w.clock or os.clock()) - (w.sfxLandVT or -9) < 0.5 then vd = math.max(vd, w.sfxLandV) end
    if vd >= SFX_LAND_MIN_V then
      local heavy = vd >= SFX_LAND_HEAVY_V
      local k = heavy and clampN((vd - SFX_LAND_HEAVY_V) / 6, 0, 1) or clampN((vd - SFX_LAND_MIN_V) / (SFX_LAND_HEAVY_V - SFX_LAND_MIN_V), 0, 1)
      local vol = heavy and (0.8 + 0.2 * k) or (SFX_LAND_VOL[1] + (0.8 - SFX_LAND_VOL[1]) * k)
      local sfc = sfxSurfaceOf(w)
      vol = vol * SFX_LAND_VOL[2] * (SFX_SURF_VOL[sfc] or 1)
      local set = string.format('land_%s_%s', sfc, heavy and 'heavy' or 'light')
      SFX_SETS[set] = SFX_SETS[set] or SFX_LAND_N
      w.sfxLandT = w.clock or os.clock()
      sfxSend(w, sfxPick(set), vol, 1 + (math.random() * 2 - 1) * SFX_PITCH * 0.6)
      if heavy then voice(w, 'effort_soft', 0.7); if not sfxDiving(w) then pcall(camFxHit, 0.15 * k, false) end end   -- (the breath knocked out of him; the edges a touch)
    end
    w.sfxFallV = 0
  else w.sfxFallV = 0 end
  w.sfxWasAir = inAir
  -- the wind: in the air fast - flung, falling, a ragdoll or not
  local rgw = w.rag
  local flying = (rgw and rgw.flying) or (w.inAir and not w.climb)
  local sp = 0
  if rgw and rgw.comV then sp = rgw.comV:length() elseif w.vWorld then sp = w.vWorld:length() end
  local kw = flying and clampN((sp - SFX_WIND_V[1]) / (SFX_WIND_V[2] - SFX_WIND_V[1]), 0, 1) or 0
  if (w.clock or 0) - (w.resetT or -9) < 1.5 or sp > 80 then kw = 0 end      -- (just reset / a jump in place: not wind)
  w.sfxWindK = (w.sfxWindK or 0) + (kw - (w.sfxWindK or 0)) * math.min(1, dt / (kw > (w.sfxWindK or 0) and 0.25 or 0.4))
  sfxLoopSend(w, SFX_WIND_FILE, w.sfxWindK > 0.02 and SFX_WIND_VOL * w.sfxWindK or 0, 0.85 + 0.4 * w.sfxWindK)
  local s = walkerWater and walkerWater[w.vid]
  local surf = swimSurface and swimSurface(w, true)
  -- (his head: the ragdoll's, else the pose's)
  local headZ
  local rg = w.rag
  if rg and rg.pts and rg.idx and rg.idx.Head then headZ = rg.pts[rg.idx.Head].p.z
  elseif w.poseH then
    local B = botData and botData()
    local h = B and B.idx.Head and w.poseH[B.idx.Head]
    if h then headZ = w.refPos.z + h.z end
  end
  local hipsZ = rg and rg.pts and rg.idx and rg.idx.Hips and rg.pts[rg.idx.Hips].p.z or (w.refPos.z + 0.35)
  local vz = (rg and rg.comV and rg.comV.z) or (w.vWorld and w.vWorld.z) or 0
  local wat = w.sfxWater or {}
  w.sfxWater = wat
  local inW = surf and hipsZ < surf + 0.1
  -- into the water: a splash, as hard as he comes down
  if inW and not wat.inW then
    if -vz > SFX_SPLASH_V or (w.vWorld and w.vWorld:length() > 4) then
      local k = clampN((-vz - SFX_SPLASH_V) / 8, 0, 1)
      sfxSend(w, 'water_splash', 0.5 + 0.5 * k, 1.05 - 0.12 * k)
      log('I', logTag, string.format('Sounds: into the water (%.1f m/s down)', -vz))
    end
  end
  wat.inW = inW
  -- his head under / up again
  local under = surf and headZ and headZ < surf - 0.05
  if under and not wat.under then
    sfxSend(w, 'water_under', 0.8, 1.0)
    wat.underT = 0
  elseif not under and wat.under and surf then
    sfxSend(w, 'water_up', 0.8, 1.0)
  end
  wat.under = under and true or false
  if under then wat.underT = (wat.underT or 0) + dt end
  -- (the bubbling under water: after the going-under splash has had its moment)
  sfxLoopSend(w, 'water_bubbles', (under and (wat.underT or 0) > 1.2) and SFX_UNDER_VOL or 0, 1.0)
  -- swimming / treading water: the loop, louder the faster he swims
  local cl = w.climb
  local swimming = cl and cl.phase == 'swim' and not under
  local sv = 0
  if swimming and cl.v then sv = cl.v:length() end
  local swimVol = swimming and (SFX_SWIM_VOL[1] + (SFX_SWIM_VOL[2] - SFX_SWIM_VOL[1]) * clampN(sv / (SWIM_V_FAST or 1.9), 0, 1)) or 0
  sfxLoopSend(w, 'swim_loop', swimVol, 0.92 + 0.16 * clampN(sv / (SWIM_V_FAST or 1.9), 0, 1))
end


-- THE CAMERA ON A HARD IMPACT: the screen's edges darkened a moment (subtle - by how hard), faintly red on the
-- hardest; drawn over the game's picture (its own see-through window - the game has no vignette of its own
-- to drive). cfg.walkCamFx off: none
CAMFX_VIG_MAX = 0.85                     -- the edges at their darkest (0..1, the hardest hit)
CAMFX_VIG_MIN = 0.55                     -- ... the lightest hit that shows it
CAMFX_IN, CAMFX_OUT = 0.07, 1.5          -- in this fast, out over this long (s)
CAMFX_INNER = 0.38                       -- clear inside this much of the way out (0 the middle, 1 the corners)
CAMFX_RAG_V = 4.0                        -- a ragdoll thud this hard (m/s) or more: the vignette
CAMFX_HURT = 0.6                         -- hurt (lying hurt, then limping): the edges held this dark, wearing off with it
camFx = camFx or { k = 0, t = 99, red = false }
local fxCol = nil
function camFxHit(k, red)
  if cfg and cfg.walkCamFx == false then return end
  k = clampN(k or 0, 0, 1)
  -- (a harder hit while one's fading: the harder one; else left be)
  local cur = camFx.k * (1 - clampN((camFx.t - CAMFX_IN) / CAMFX_OUT, 0, 1))
  if k < cur then return end
  camFx.k, camFx.t, camFx.red = k, 0, red and true or false
end
function camFxDraw()
  if not (im and camFx) then return end
  local dt = 1 / 60
  pcall(function() dt = math.max(0.001, math.min(0.1, im.GetIO().DeltaTime)) end)
  camFx.t = camFx.t + dt
  if cfg and cfg.walkCamFx == false then return end
  local t = camFx.t
  local env = math.min(1, t / CAMFX_IN) * (1 - smooth01s(clampN((t - CAMFX_IN) / CAMFX_OUT, 0, 1)))
  local a = camFx.k > 0 and (CAMFX_VIG_MIN + (CAMFX_VIG_MAX - CAMFX_VIG_MIN) * camFx.k) * env or 0
  local red = camFx.red and a > 0.02
  -- (hurt: held a while - the harder of the two)
  local ah = CAMFX_HURT * (camFx.hurt or 0)
  if ah > a then a = ah; red = false end
  if a < 0.004 then return end
  local okV, vp = pcall(im.GetMainViewport)
  if not (okV and vp) then return end
  local flags = bit.bor(im.WindowFlags_NoDecoration or 0, im.WindowFlags_NoInputs or 0, im.WindowFlags_NoBackground or 0,
    im.WindowFlags_NoSavedSettings or 0, im.WindowFlags_NoFocusOnAppearing or 0, im.WindowFlags_NoNav or 0)
  im.SetNextWindowPos(im.ImVec2(vp.Pos.x, vp.Pos.y))
  im.SetNextWindowSize(im.ImVec2(vp.Size.x, vp.Size.y))
  im.Begin('##driverArmsCamFx', nil, flags)
  local okI, drawn = pcall(camFxImage, vp, a, red)
  if not (okI and drawn) then pcall(camFxRings, vp, a, red) end
  im.End()
end
-- the vignette as one picture (art/driverArms/camfx_vignette.png: white, see-through in the middle, its edges
-- solid) stretched over the screen and tinted - black, or dark red on the hardest: one quad a frame, not the
-- ~480 the rings below drew (they stay as the fallback if the picture can't be had)
CAMFX_TEX = '/art/driverArms/camfx_vignette.png'
local fxTex = nil                        -- { id = texture id } / false: couldn't be had
function camFxImage(vp, a, red)
  if fxTex == false then return false end
  if not fxTex then
    fxTex = false
    local okT, tex = pcall(im.ImTextureHandler, CAMFX_TEX)
    if not (okT and tex) then log('W', logTag, 'Camera vignette: its picture not loaded - the drawn rings instead'); return false end
    local okD, id = pcall(function() return tex:getID() end)
    if not (okD and id) then return false end
    fxTex = { tex = tex, id = id, p0 = im.ImVec2(0, 0), p1 = im.ImVec2(0, 0), uv0 = im.ImVec2(0, 0), uv1 = im.ImVec2(1, 1) }
  end
  fxCol = fxCol or im.ImVec4(0, 0, 0, 0)
  if red then fxCol.x, fxCol.y, fxCol.z = 0.38, 0, 0 else fxCol.x, fxCol.y, fxCol.z = 0, 0, 0 end
  fxCol.w = a
  local t = fxTex
  t.p0.x, t.p0.y = vp.Pos.x, vp.Pos.y
  t.p1.x, t.p1.y = vp.Pos.x + vp.Size.x, vp.Pos.y + vp.Size.y
  im.ImDrawList_AddImage(im.GetWindowDrawList(), t.id, t.p0, t.p1, t.uv0, t.uv1, im.GetColorU322(fxCol))
  return true
end
-- the rings' corners: worked out once for the screen's size (not ~4000 new points every frame it shows - that
-- was 2 ms a frame and 300+ KB of garbage, a 15-20 ms stutter every half second while it was up: every hard
-- landing, every ragdoll, all the while he limped), and one colour per ring
CAMFX_RINGS, CAMFX_SEG = 14, 32
local fxGeo = nil
function camFxRings(vp, a, red)
  local dl = im.GetWindowDrawList()
  local W, H, X, Y = vp.Size.x, vp.Size.y, vp.Pos.x, vp.Pos.y
  if not fxGeo or fxGeo.W ~= W or fxGeo.H ~= H or fxGeo.X ~= X or fxGeo.Y ~= Y then
    fxGeo = { W = W, H = H, X = X, Y = Y, rings = {} }
    local cx, cy = X + W * 0.5, Y + H * 0.5
    local rx, ry = W * 0.5 * 1.45, H * 0.5 * 1.45           -- (an oval out past the corners)
    -- radii: the inner edge, CAMFX_RINGS bands out to the oval, and the last band on past the corners
    local rad = {}
    for i = 0, CAMFX_RINGS do rad[i + 1] = CAMFX_INNER + (1 - CAMFX_INNER) * (i / CAMFX_RINGS) end
    rad[#rad + 1] = 1.6
    for k, r in ipairs(rad) do
      local pts = {}
      for j = 0, CAMFX_SEG - 1 do
        local an = (j / CAMFX_SEG) * 2 * math.pi
        pts[j + 1] = im.ImVec2(cx + math.cos(an) * rx * r, cy + math.sin(an) * ry * r)
      end
      fxGeo.rings[k] = pts
    end
  end
  fxCol = fxCol or im.ImVec4(0, 0, 0, 0)
  local cr, cg, cb = 0, 0, 0
  if red then cr, cg, cb = 0.38, 0.0, 0.0 end
  fxCol.x, fxCol.y, fxCol.z = cr, cg, cb
  local R = fxGeo.rings
  local nB = #R - 1
  for i = 1, nB do
    local inner, outer = R[i], R[i + 1]
    local al
    if i == nB then al = a                                   -- (the band past the corners: full)
    else local u = (i - 0.5) / (nB - 1); al = a * (u * u * (3 - 2 * u)) ^ 0.85 end
    fxCol.w = al
    local col = im.GetColorU322(fxCol)
    for j = 1, CAMFX_SEG do
      local j2 = (j % CAMFX_SEG) + 1
      im.ImDrawList_AddQuadFilled(dl, inner[j], outer[j], outer[j2], inner[j2], col)
    end
  end
end
function smooth01s(x) return x * x * (3 - 2 * x) end

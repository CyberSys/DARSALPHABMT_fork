-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms: SWIMMING - in deep water he treads water (still) and swims (moving), at the surface.
-- Where the water is: the walker's own nodes, wet or not (the game's test, driverArmsSender -> onWalkerWater:
-- the surface between the highest wet one and the lowest dry one) - whatever the map's water is.
-- In the water he's like a climb (w.climb, phase 'swim'): the walker held at the surface and moved along by
-- this, the body drawn from where it puts him. Out again: into water shallow enough to stand in (walking
-- on), or jump at a ledge in reach (caught - hanging, climbing up as ever).

SWIM_ON = true
SWIM_DEPTH = 1.35                        -- water this deep (surface to the bottom) or more: swimming (m)
SWIM_OUT_DEPTH = 1.15                    -- ... shallower than this under him: standing again, walking on
SWIM_HIPS_TREAD = 0.5                    -- treading water: his hips this far under the surface (m)
SWIM_HIPS_SWIM = 0.12                    -- swimming: ... this far (lying along it)
SWIM_V = 1.15                            -- swimming speed (m/s) ...
SWIM_V_FAST = 2.2                        -- ... with the run key held
SWIM_STROKE_K = 0.6                      -- the strokes' pace: this share of what his speed alone would play them at
                                         -- (1: both speeds hit the 2.5x cap - the run key's swimming looked no faster)
SWIM_ACC = 2.2                           -- speeding up / slowing down (m/s2)
SWIM_TURN = 3.0                          -- turning toward the way he swims (rad/s)
SWIM_BOB = 0.035                         -- bobbing on the water treading it (m)
SWIM_HOLD_T = 3.0                        -- a ragdoll in it: the water's surface kept this long after the last word of it (s)
SWIM_STALE = 0.6                         -- no word from the walker's nodes this long: out of the water (s)

walkerWater = walkerWater or {}          -- vid -> { t, wet, n, surf }

function M.onWalkerWater(vid, wet, n, wetTop, dryBot)
  local s = walkerWater[vid] or {}
  s.t = os.clock()
  s.wet, s.n = tonumber(wet) or 0, tonumber(n) or 0
  s.reports = (s.reports or 0) + 1
  if s.wet <= 0 then s.surf = nil; s.dry = (s.dry or 0) + 1
  elseif s.wet >= s.n or (tonumber(dryBot) or 1e9) > 1e8 then
    s.surf = math.max(s.surf or -1e9, (tonumber(wetTop) or 0) + 0.05)    -- (all under: at least above its top)
    s.deep = true
  else
    local wt, db = tonumber(wetTop), tonumber(dryBot)
    s.surf = db > wt and (wt + db) * 0.5 or wt
    s.deep = false
  end
  if s.surf then s.last, s.lastT = s.surf, s.t end
  walkerWater[vid] = s
end

-- the water's surface where he is (nil: not in water)
-- (hold: the last surface it knew kept a while - a ragdoll bobbing about in it, the walker's nodes in and
-- out of the water: the water's still there)
function swimSurface(w, hold)
  local s = walkerWater[w.vid]
  if not s then return nil end
  if s.surf and os.clock() - (s.t or 0) <= SWIM_STALE then return s.surf end
  if hold and s.last and os.clock() - (s.lastT or 0) <= SWIM_HOLD_T then return s.last end
  return nil
end

local function floorUnder(p, top)
  local o = vec3(p.x, p.y, top + 0.3)
  local okR, t = pcall(castRayStatic, o, vec3(0, 0, -1), 40)
  if okR and type(t) == 'number' and t < 40 then return o.z - t end
  return top - 40
end

local function hipsW(w)
  local hl = w.hipsLocal
  if not (hl and w.refPos and w.L and w.B) then return w.refPos end
  local up = w.U or vec3(0, 0, 1)
  return w.refPos + w.L * hl.x + w.B * hl.y + up * hl.z
end

-- every frame on foot: into the water?
function swimTick(w, C, dt)
  if not (SWIM_ON and C.tread and C.swim) then return end
  if cfg and cfg.walkSwim == false then return end
  if w.climb or w.rag or w.ko or w.car then return end
  local surf = swimSurface(w)
  if not surf then return end
  local hp = hipsW(w)
  if not hp then return end
  local fl = floorUnder(hp, surf)
  if surf - fl < SWIM_DEPTH then return end
  -- (in it up to his chest - or under: falling in, sinking)
  if hp.z > surf - 0.15 then return end
  swimStart(w, C, surf, fl)
end

function swimStart(w, C, surf, fl)
  local hp = hipsW(w) or w.refPos
  local F = w.camFwd and vec3(w.camFwd.x, w.camFwd.y, 0) or vec3(0, 1, 0)
  if w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0):length() > 0.5 then F = vec3(w.vWorld.x, w.vWorld.y, 0) end
  F = F:length() > 1e-3 and F:normalized() or vec3(0, 1, 0)
  local v0 = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0) * 0.5 or vec3(0, 0, 0)
  local cl = { phase = 'swim', t = 0, P = vec3(hp.x, hp.y, hp.z), F = F, v = v0, surf = surf, floor = fl,
               ft = 0, fs = 0, k = 0, direct = true, fast = 14.0,
               L = { E = vec3(hp.x, hp.y, surf), F = F, top = surf, h = surf - fl, floor = fl } }
  local bOff = walkerBall and walkerBall(w)
  cl.gOff = climbBallOff and climbBallOff(w, bOff) or -0.66
  w.climb = cl
  w.jump, w.tc, w.landC, w.stopC, w.slide = nil, nil, nil, nil, nil
  w.unfreezeAt = nil
  botFreeze(w, true)
  log('I', logTag, string.format('Swimming: in water %.1f m deep', surf - fl))
end

local function swimEnd(w, why, vel)
  w.climb, w.climbWant, w.climbRoot = nil, nil, nil
  botFreeze(w, false)
  if vel and climbSafeVel then
    local v = climbSafeVel(vel)
    if v then pcall(function()
      local veh = scenetree.findObjectById(w.vid)
      walkerVelocity(w, veh, 0, v.x, v.y, v.z)
    end) end
  end
  log('I', logTag, 'Swimming: ' .. why)
end

-- in the water (from climbUpdate): the body's place and clips
function swimUpdate(C, w, cl, dt, jumpKey)
  local up = vec3(0, 0, 1)
  -- (the surface: as the walker's nodes say, eased - waves, the walker bobbing)
  local s = swimSurface(w)
  if s then cl.surf = cl.surf + (s - cl.surf) * math.min(1, dt / 0.25); cl.lost = 0
  else cl.lost = (cl.lost or 0) + dt end
  if cl.lost > SWIM_STALE then swimEnd(w, 'out of the water'); return { { C.tread, cl.ft, 1 } }, 0 end
  -- (the keys: as on foot - the camera's way)
  local inp = walkerInput[w.vid] or { x = 0, y = 0 }
  local cf = w.camFwd and vec3(w.camFwd.x, w.camFwd.y, 0) or cl.F
  cf = cf:length() > 1e-3 and cf:normalized() or cl.F
  local right = cf:cross(up)
  local mv = cf * (inp.y or 0) + right * (inp.x or 0)
  local ml = mv:length()
  local fast = (walkerTier and walkerTier[w.vid] or 1) >= 2
  if fast ~= cl.fastWas and ml > 0.2 then
    cl.fastWas = fast
    log('I', logTag, string.format('Swimming: %s (the speed key\'s tier %s)', fast and 'fast - the run key held' or 'at his normal pace', tostring(walkerTier and walkerTier[w.vid])))
  end
  local want = ml > 0.2 and mv * ((fast and SWIM_V_FAST or SWIM_V) / math.max(1, ml)) or vec3(0, 0, 0)
  local dv = want - cl.v
  local dl = dv:length()
  local step = SWIM_ACC * dt
  if dl > step then dv = dv * (step / dl) end
  cl.v = cl.v + dv
  -- (a wall in the way: not into it)
  local sp = cl.v:length()
  if sp > 0.05 then
    local dir = cl.v * (1 / sp)
    local o = vec3(cl.P.x, cl.P.y, cl.surf - 0.1)
    local okR, t = pcall(castRayStatic, o, dir, 0.7)
    if okR and type(t) == 'number' and t < 0.6 then cl.v = cl.v - dir * cl.v:dot(dir); sp = cl.v:length() end
  end
  cl.P = cl.P + cl.v * dt
  -- (facing the way he swims)
  if sp > 0.25 then
    local tgt = cl.v * (1 / sp)
    local a0 = math.atan2(cl.F.y, cl.F.x)
    local a1 = math.atan2(tgt.y, tgt.x)
    local da = a1 - a0
    while da > math.pi do da = da - 2 * math.pi end
    while da < -math.pi do da = da + 2 * math.pi end
    local m = SWIM_TURN * dt
    da = math.max(-m, math.min(m, da))
    cl.F = vec3(math.cos(a0 + da), math.sin(a0 + da), 0)
  end
  -- (treading - swimming: by how fast)
  local k = math.max(0, math.min(1, (sp - 0.15) / 0.5))
  cl.k = cl.k + (k - cl.k) * math.min(1, dt / 0.3)
  local Ct, Cs = C.tread, C.swim
  cl.ft = (cl.ft + dt * Ct.fps) % Ct.n
  local rate = math.max(0.6, math.min(3.0, SWIM_STROKE_K * sp / math.max(0.2, Cs.speed or 0.46)))
  cl.fs = (cl.fs + dt * Cs.fps * (cl.k > 0.05 and rate or 1)) % Cs.n
  -- (the depth: treading, upright - his head out; swimming, along the surface; bobbing)
  local depth = SWIM_HIPS_TREAD + (SWIM_HIPS_SWIM - SWIM_HIPS_TREAD) * cl.k
  local bob = SWIM_BOB * math.sin(cl.t * 2 * math.pi * 0.6) * (1 - cl.k)
  local zt = cl.surf - depth + bob
  cl.P.z = cl.P.z + (zt - cl.P.z) * math.min(1, dt / 0.35)
  cl.L.E, cl.L.F, cl.L.top = vec3(cl.P.x, cl.P.y, cl.surf), cl.F, cl.surf
  -- (shallow enough to stand: out, walking on)
  local fl = floorUnder(cl.P, cl.surf)
  cl.floor = fl
  if cl.surf - fl < SWIM_OUT_DEPTH then
    swimEnd(w, 'standing again', cl.v)
    return { { Ct, cl.ft, 1 - cl.k }, { Cs, cl.fs, cl.k } }, 0
  end
  -- (jump: a ledge in reach caught - else nothing)
  if jumpKey and climbTry then
    local P0 = cl.P
    w.climb = nil
    local okC, caught = pcall(climbTry, w, C, true)
    if okC and caught and w.climb then log('I', logTag, 'Swimming: caught a ledge'); return climbUpdate(C, w, 0) end
    w.climb = cl
    cl.P = P0
  end
  local by = 0
  if w.L and w.B then by = math.atan2(cl.F:dot(w.L), -cl.F:dot(w.B)) end
  w.climbRoot = cl.P
  -- (the walker under him, held up there - the water would have it sink)
  local gOff = cl.gOff or -0.66
  local wz = cl.P + up * (-(C.standH or 0.95) - gOff)
  if wz.z + gOff < fl + 0.05 then wz.z = fl + 0.05 - gOff end
  w.climbWant = wz
  return { { Ct, cl.ft, 1 - cl.k }, { Cs, cl.fs, cl.k } }, by
end

-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part 13: the walking character's body - a Mixamo character (driverArms_data/walker)
-- Loaded by lua/ge/extensions/driverArms.lua; all parts share one environment, so a name
-- defined at the top level of one part is visible in all the others.
local abs, min, max, sin, cos, rad, sqrt, pi, floor = math.abs, math.min, math.max, math.sin, math.cos, math.rad, math.sqrt, math.pi, math.floor
local atan2 = math.atan2 or math.atan
local pairs, ipairs, type, tostring, pcall = pairs, ipairs, type, tostring, pcall

-------------------------------------------------------------------------------
-- On foot you are this character, not the driver (the AC driver stays in the cars). It's baked
-- by tools/walker_bot_bake.py: the skinned character cut into rigid pieces (one per bone, plus
-- blend bands where the skin bends), injected as props of the walker only, and its clips stored
-- per bone (each bone's turn from the T-pose, the hips' height). Here: clips are blended by speed
-- and walking direction (forward / sideways, walking / running), turns, crouch and jump laid on
-- top, the skeleton is posed bone by bone from the hips out (forward kinematics), and the feet
-- are held on the ground while they're down (the legs bent to keep them there).
-------------------------------------------------------------------------------
local BOT_DIR = DATA_DIR .. 'walker/'
-- sliding (the sample's ToSlide / FromSlide): in at over 3.8 m/s crouching, out at 2 m/s or the crouch let go
BOT_SLIDE_IN_V, BOT_SLIDE_OUT_V = 3.8, 2.0
WALK_CROUCH_TAP_T = 0.2                  -- the crouch key let go within this (s): a tap (crouch on / off); held longer: crouched / sliding while held
BOT_SLIDE_KEY_V = 3.0                    -- (the mod's crouch key pressed going faster than this: a held slide)
BOT_SLIDE_IN_F = 22                      -- the into-slide clip this far (frames, 15 fps), then the slide loop
BOT_SLIDE_OUT_F = 20                     -- an out-of-slide clip this far on top, then what it hands over to
BOT_SLIDE_X_F = 5                        -- (crossfades between them, frames)
BOT_SLIDE_BLEND = 0.2                    -- into the slide from the locomotion (s)
BOT_SLIDE_FACE_T = 0.15                  -- the body turns to face the way he slides (smoothing, s)
local botCache, botClipsCache

-- skeleton + pieces; also the "anim" the prop code uses for the walker's pieces
function botData()
  if botCache ~= nil then return botCache or nil end
  botCache = false
  local okR, d = pcall(jsonReadFile, BOT_DIR .. 'bot.json')
  if not (okR and type(d) == 'table' and d.bones and d.pieces) then return nil end
  local B = { names = {}, idx = {}, parent = {}, rest = {}, off = {}, leg = d.leg or 0.83, n = #d.bones }
  -- (the bones the clips move come first; the ones posed only in code - the fingers - after them, nAnim on)
  B.nAnim = B.n
  for i, b in ipairs(d.bones) do
    B.names[i] = b.name; B.idx[b.name] = i
    B.rest[i] = vec3(b.head[1], b.head[2], b.head[3])
    if b.proc and B.nAnim == B.n then B.nAnim = i - 1 end
  end
  for i, b in ipairs(d.bones) do
    local p = b.parent and B.idx[b.parent] or 0
    B.parent[i] = p
    B.off[i] = p > 0 and (B.rest[i] - B.rest[p]) or vec3(0, 0, 0)
  end
  -- each bone and everything hanging off it
  B.desc = {}
  for i = 1, B.n do
    local list, stack = {}, { i }
    while #stack > 0 do
      local b = table.remove(stack)
      list[#list + 1] = b
      for j = 1, B.n do if B.parent[j] == b then stack[#stack + 1] = j end end
    end
    B.desc[i] = list
  end
  -- left <-> right partner of each bone (mirroring)
  B.mirror = {}
  for i, nm in ipairs(B.names) do
    local o = nm:gsub('^Left', '#'):gsub('^Right', 'Left'):gsub('^#', 'Right')
    B.mirror[i] = B.idx[o] or i
  end
  local chunks = {}
  for _, pc in ipairs(d.pieces) do
    chunks[#chunks + 1] = { file = pc.file, mesh = pc.mesh, frame = pc.frame, a = pc.a, b = pc.b, t = pc.t, o = pc.o, head = pc.head == true }
  end
  B.anim = { source = d.source or 'walkerbot', mesh = { chunks = {}, botChunks = chunks, materials = d.materials }, bot = true }
  -- (the bulky pieces' outermost corners - tools/bot_probes.py: the ragdoll's drawn body kept out of the ground)
  B.probes = {}
  for nm, list in pairs(d.probes or {}) do
    local bi = B.idx[nm]
    if bi then
      local o = {}
      for _, v in ipairs(list) do o[#o + 1] = vec3(v[1], v[2], v[3]) end
      B.probes[#B.probes + 1] = { bi = bi, name = nm, pts = o }
    end
  end
  local function lenOf(a, b) return (B.rest[B.idx[b]] - B.rest[B.idx[a]]):length() end
  B.thigh = { L = lenOf('LeftUpLeg', 'LeftLeg'), R = lenOf('RightUpLeg', 'RightLeg') }
  B.shin = { L = lenOf('LeftLeg', 'LeftFoot'), R = lenOf('RightLeg', 'RightFoot') }
  botCache = B
  return B
end

-- the clips files (tools/clips_pack.py): format 4 - each bone's turn as x, y, z (w positive, worked out here)
-- - in groups: the core read at once, the ragdoll's (rag_*) and the traversals' (trav_*) the first time one
-- of theirs is asked for. The bake scripts' own clips.json (format 3) still read if the packed ones are missing
local function clipsAdd(B, d, C, yieldy)
  local fmt = d.format or 3
  local per = fmt >= 4 and 3 or 4
  local map, has = {}, {}
  for i, nm in ipairs(d.bones or {}) do map[i] = B.idx[nm]; if B.idx[nm] then has[B.idx[nm]] = true end end
  for name, c in pairs(d.clips) do
    local fr = {}
    for i, f in ipairs(c.frames or {}) do
      local a = { f[1], f[2], f[3] }
      for bi = 1, B.nAnim do a[3 + bi * 4 - 3], a[3 + bi * 4 - 2], a[3 + bi * 4 - 1], a[3 + bi * 4] = 1, 0, 0, 0 end
      for ci, bi in pairs(map) do
        local o = 3 + (ci - 1) * per
        local t = 3 + (bi - 1) * 4
        if per == 3 then
          local x, y, z = f[o + 1], f[o + 2], f[o + 3]
          a[t + 1], a[t + 2], a[t + 3], a[t + 4] = sqrt(max(0, 1 - x * x - y * y - z * z)), x, y, z
        else
          a[t + 1], a[t + 2], a[t + 3], a[t + 4] = f[o + 1], f[o + 2], f[o + 3], f[o + 4]
        end
      end
      -- (a bone the clips don't have - the fingers: held as in the rest pose against its parent)
      for bi = 1, B.nAnim do
        local p = B.parent[bi]
        if not has[bi] and p > 0 then
          local s_, t = 3 + (p - 1) * 4, 3 + (bi - 1) * 4
          a[t + 1], a[t + 2], a[t + 3], a[t + 4] = a[s_ + 1], a[s_ + 2], a[s_ + 3], a[s_ + 4]
        end
      end
      fr[i] = a
    end
    local fps = c.fps or 30
    local e = { name = name, n = #fr, fps = fps, loop = c.loop, frames = fr, speed = c.speed, strikeL = c.strikeL or 0,
                stride = c.speed and (c.speed * #fr / fps), yaw = c.yaw, takeoff = c.takeoff, land = c.land, apex = c.apex,
                settled = c.settled, down = c.down, up = c.up, start = c.start,
                root = c.root, grip = c.grip, top = c.top, release = c.release, hs = c.hs, side = c.side, wallX = c.wallX, floor = c.floor, dx = c.dx, backY = c.backY, seatZ = c.seatZ, sitBack = c.sitBack, rootV = c.rootV }
    -- (anything else the bake says about it - an Unreal clip's reach, hit, push ... - kept as it is)
    for k, v in pairs(c) do if k ~= 'frames' and e[k] == nil then e[k] = v end end
    rawset(C, name, e)
    -- (read ahead in the background: a few ms a frame)
    if yieldy and os.clock() - (botGroupSliceT or 0) > BOT_GROUP_SLICE then coroutine.yield() end
  end
end
local function clipsGroupFixups(C)
  -- (Unreal's get-ups: as long as their montages - the rest of the take cut - at their own speed)
  for nm, len in pairs({ rag_getup_stand_f = 3.0, rag_getup_stand_b = 3.0, rag_getup_roll_l = 2.5, rag_getup_roll_r = 2.5 }) do
    local c = rawget(C, nm)
    if c and not c.trimmed then c.n = min(c.n, floor(len * c.fps) + 1); c.upRate = 1; c.trimmed = true end
  end
end
BOT_GROUP_SLICE = 0.003                  -- reading the ragdoll's / traversals' clips ahead: this long a frame (s)
BOT_GROUP_AHEAD_T = 0.5                  -- ... starting this long after he's on foot (s; the traversals' first - checked as soon as he moves)
botGroupSliceT = 0
-- one group of clips read: all at once (asked for now), or a slice a frame (yieldy, in a coroutine)
function botGroupLoad(g, yieldy)
  local G = botGroups
  if not G then return end
  local st = G.state[g]
  if st == 'done' then return end
  if not yieldy and type(st) == 'thread' then
    -- (being read ahead: finished now)
    while coroutine.status(st) ~= 'dead' do
      local ok, e = coroutine.resume(st)
      if not ok then log('W', logTag, 'Walking character clips (' .. g .. '): ' .. tostring(e)); break end
    end
    G.state[g] = 'done'
    return
  end
  if not yieldy then G.state[g] = 'done' end                     -- (read ahead: its thread is its state till it's done)
  local t0 = os.clock()
  local okG, dg = pcall(jsonReadFile, BOT_DIR .. 'clips_' .. g .. '.json')
  if okG and type(dg) == 'table' and dg.clips then
    if yieldy then coroutine.yield() end
    clipsAdd(G.B, dg, G.C, yieldy)
    clipsGroupFixups(G.C)
    log('I', logTag, string.format('Walking character clips: the %s group read (%s%.0f ms)', g, yieldy and 'ahead, over a few frames - ' or '', (os.clock() - t0) * 1000))
  end
end
-- each frame: once he's been on foot a moment, the groups read ahead - a slice a frame - then the
-- traversals' pose search built the same way (so the first climb / ragdoll doesn't wait on them)
local groupOrder = { 'trav', 'travDB', 'rag' }
function botGroupsPrewarm(onFootT)
  local G = botGroups
  if not G or (onFootT or 0) < BOT_GROUP_AHEAD_T then return end
  if mmCo then return end                                          -- (the motion matching's own first)
  if G.allDone then return end
  botGroupSliceT = os.clock()
  for _, g in ipairs(groupOrder) do
    if g == 'travDB' then
      -- (the traversals' pose search: built a slice a frame once their clips are in)
      if not G.travDBDone then
        if travPoseDBPrewarm then
          local okP, done = pcall(travPoseDBPrewarm)
          if not okP or done then G.travDBDone = true end
        else G.travDBDone = true end
        return
      end
    else
      local st = G.state[g]
      if st ~= 'done' then
        if st == nil then
          st = coroutine.create(function() botGroupLoad(g, true) end)
          G.state[g] = st
        end
        local ok, e = coroutine.resume(st)
        if not ok then log('W', logTag, 'Walking character clips (' .. g .. ', ahead): ' .. tostring(e)); G.state[g] = 'done'
        elseif coroutine.status(st) == 'dead' then G.state[g] = 'done' end
        return
      end
    end
  end
  G.allDone = true
end
function botClips()
  if botClipsCache ~= nil then return botClipsCache or nil end
  botClipsCache = false
  local B = botData()
  if not B then return nil end
  local tL = os.clock()
  local C = {}
  local okR, d = pcall(jsonReadFile, BOT_DIR .. 'clips_core.json')
  local packed = okR and type(d) == 'table' and d.clips
  if not packed then okR, d = pcall(jsonReadFile, BOT_DIR .. 'clips.json') end
  if not (okR and type(d) == 'table' and d.clips) then return nil end
  clipsAdd(B, d, C)
  d = nil
  log('I', logTag, string.format('Walking character clips read (%.0f ms%s)', (os.clock() - tL) * 1000, packed and ', packed - the ragdoll\'s and traversals\' when first needed' or ''))
  if packed then
    -- (the rest of the groups: read when one of their clips is first asked for - or ahead of that, a
    -- little each frame, once he's been on foot a moment: botGroupsPrewarm)
    botGroups = { C = C, B = B, state = {} }
    setmetatable(C, { __index = function(t, k)
      if type(k) ~= 'string' then return nil end
      local g = (k:sub(1, 4) == 'rag_' and 'rag') or (k:sub(1, 5) == 'trav_' and 'trav') or nil
      if not g then return nil end
      local st = botGroups.state[g]
      if st == 'done' then return nil end
      botGroupLoad(g, false)
      return rawget(t, k)
    end })
  end
  if not (rawget(C, 'idle') and rawget(C, 'walk')) then return nil end
  clipsGroupFixups(C)
  -- standing hip height (in the air the hips stay at this height under the walker)
  local hz = 0
  for _, f in ipairs(C.idle.frames) do hz = hz + f[3] end
  C.standH = hz / C.idle.n
  botClipsCache = C
  return C
end
function botReset() botCache, botClipsCache, botGroups = nil, nil, nil end
function botClipsLoaded() return botClipsCache and true or false end

---------------------------------------------------------------- quaternions (w, x, y, z)
local function qmul(aw, ax, ay, az, bw, bx, by, bz)
  return aw * bw - ax * bx - ay * by - az * bz, aw * bx + ax * bw + ay * bz - az * by,
         aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw
end
-- (the product as a new table, filled field by field: '{ qmul(...) }' - a table built from a call's
-- several results - isn't compiled by the game's Lua JIT; every such line fell back to the slow path,
-- ~0.5 MB of garbage and stutters a frame on foot)
local function qmulT(aw, ax, ay, az, bw, bx, by, bz)
  local w_, x, y, z = qmul(aw, ax, ay, az, bw, bx, by, bz)
  return { w_, x, y, z }
end
-- (a turn put on in front of q, into q itself - the pose's own tables, made fresh each frame: not a new one per bone
-- per turn - a spine turn touched every bone above it, 250 new tables a frame for looking, leaning and the warp)
local function qmulIn(q, aw, ax, ay, az)
  q[1], q[2], q[3], q[4] = qmul(aw, ax, ay, az, q[1], q[2], q[3], q[4])
end
local function qrot(w, x, y, z, v)                    -- rotate vector v
  local vx, vy, vz = v.x, v.y, v.z
  local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
  return vec3(vx + w * tx + (y * tz - z * ty), vy + w * ty + (z * tx - x * tz), vz + w * tz + (x * ty - y * tx))
end
local function qcols(w, x, y, z)                      -- rotation matrix columns
  return vec3(1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)),
         vec3(2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)),
         vec3(2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y))
end
local function qbetween(a, b)                          -- shortest turn taking direction a to b
  a = a:normalized(); b = b:normalized()
  local c = a:cross(b)
  local w = 1 + a:dot(b)
  if w < 1e-6 then return 1, 0, 0, 0 end
  local l = sqrt(w * w + c.x * c.x + c.y * c.y + c.z * c.z)
  return w / l, c.x / l, c.y / l, c.z / l
end

---------------------------------------------------------------- sampling and blending
-- adds weight w of clip at frame f (mirrored / turned by yaw about the vertical) into acc
local function botAdd(B, acc, clip, f, w, mir, yaw, mask)
  if not clip or w <= 1e-4 then return end
  -- (mask: this clip only for some bones - mask[bone index] = 0..1, mask.h for the hips' place)
  local n = clip.n
  local i0 = floor(f); local t = f - i0
  local a, b
  if clip.loop then
    i0 = i0 % n
    a, b = clip.frames[i0 + 1], clip.frames[(i0 + 1) % n + 1]
  else
    if i0 >= n - 1 then i0, t = n - 1, 0 elseif i0 < 0 then i0, t = 0, 0 end
    a, b = clip.frames[i0 + 1], clip.frames[min(i0 + 2, n)]
  end
  local hx, hy, hz = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
  if mir then hx = -hx end
  local cy, sy, qzw, qzz = 1, 0, 1, 0
  if yaw and yaw ~= 0 then
    cy, sy = cos(yaw), sin(yaw)
    hx, hy = hx * cy - hy * sy, hx * sy + hy * cy
    qzw, qzz = cos(yaw * 0.5), sin(yaw * 0.5)
  end
  local w0 = w
  local wh = mask and w * (mask.h or 0) or w
  acc.h[1], acc.h[2], acc.h[3] = acc.h[1] + hx * wh, acc.h[2] + hy * wh, acc.h[3] + hz * wh
  for bi = 1, B.nAnim do
    w = mask and w0 * (mask[bi] or 0) or w0
    local src = mir and B.mirror[bi] or bi
    local o = 3 + (src - 1) * 4
    local w1, x1, y1, z1 = a[o + 1], a[o + 2], a[o + 3], a[o + 4]
    local w2, x2, y2, z2 = b[o + 1], b[o + 2], b[o + 3], b[o + 4]
    if w1 * w2 + x1 * x2 + y1 * y2 + z1 * z2 < 0 then w2, x2, y2, z2 = -w2, -x2, -y2, -z2 end
    local qw, qx, qy, qz = w1 + (w2 - w1) * t, x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, z1 + (z2 - z1) * t
    if mir then qy, qz = -qy, -qz end
    if qzz ~= 0 then qw, qx, qy, qz = qmul(qzw, 0, 0, qzz, qw, qx, qy, qz) end
    local d = 4 * (bi - 1)
    local q = acc.q
    if q[d + 1] * qw + q[d + 2] * qx + q[d + 3] * qy + q[d + 4] * qz < 0 then qw, qx, qy, qz = -qw, -qx, -qy, -qz end
    q[d + 1], q[d + 2], q[d + 3], q[d + 4] = q[d + 1] + qw * w, q[d + 2] + qx * w, q[d + 3] + qy * w, q[d + 4] + qz * w
  end
  acc.w = acc.w + wh
end
-- bone masks: the legs (hips down, not the hips themselves) / the rest
function botMask(B, legs)
  B.masks = B.masks or {}
  local key = legs and 'legs' or 'upper'
  if B.masks[key] then return B.masks[key] end
  local m = { h = legs and 0 or 1 }
  for bi, nm in ipairs(B.names) do
    local isLeg = nm:find('UpLeg') or nm:find('Leg$') or nm:find('Foot') or nm:find('Toe')
    m[bi] = ((isLeg and true or false) == (legs and true or false)) and 1 or 0
  end
  B.masks[key] = m
  return m
end

-- the upper body only: the spine up (not the hips - their turn moves the legs - nor the hips' place)
function botMaskUpper(B)
  if not B then return nil end
  B.masks = B.masks or {}
  if B.masks.upperOnly then return B.masks.upperOnly end
  local m = { h = 0 }
  for bi, nm in ipairs(B.names) do
    local isLeg = nm:find('UpLeg') or nm:find('Leg$') or nm:find('Foot') or nm:find('Toe')
    m[bi] = (not isLeg and nm ~= 'Hips') and 1 or 0
  end
  B.masks.upperOnly = m
  return m
end

local function wrapPi(a)
  if a > pi then return a - 2 * pi elseif a < -pi then return a + 2 * pi end
  return a
end

-- one clip frame posed on its own (hips at the origin): is the chest facing up, and which way
-- does the head point (rad) - to start a get-up the way he's actually lying
function botLieInfo(B, clip, f, mir)
  local H, Q = botClipFK(B, clip, f, mir)
  local iC, iH, iR = B.idx.Spine2, B.idx.Head, B.idx.Hips
  local q = Q[iC]
  local fwd = qrot(q[1], q[2], q[3], q[4], vec3(0, -1, 0))
  local hd = H[iH] - H[iR]
  return fwd.z > 0, atan2(hd.y, hd.x)
end
-- one clip frame posed on its own (hips at the origin): the bones' heads and global turns
function botClipFK(B, clip, f, mir)
  local acc = { h = { 0, 0, 0 }, q = {}, w = 0 }
  for k = 1, 4 * B.n do acc.q[k] = 0 end
  for bi = 1, B.n do acc.q[4 * bi - 3] = 1e-6 end
  botAdd(B, acc, clip, f, 1, mir)
  local Q, H = {}, {}
  for bi = 1, B.n do
    local d = 4 * (bi - 1)
    local qw, qx, qy, qz = acc.q[d + 1], acc.q[d + 2], acc.q[d + 3], acc.q[d + 4]
    local l = sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
    Q[bi] = { qw / l, qx / l, qy / l, qz / l }
    local p = B.parent[bi]
    if bi > B.nAnim and p > 0 then local q = Q[p]; Q[bi] = { q[1], q[2], q[3], q[4] } end   -- (the fingers: straight, as their parent)
    if p == 0 then H[bi] = vec3(0, 0, 0) else local q = Q[p]; H[bi] = H[p] + qrot(q[1], q[2], q[3], q[4], B.off[bi]) end
  end
  return H, Q
end

-- getting up from the ragdoll: which get-up clip, from which frame, mirrored or not, best matches
-- how he's actually lying (a small pose search: hands, feet, knees, elbows, head, chest about the
-- pelvis, in a frame along his body - head direction, up). The frames searched: the first part of
-- each clip, while it's still down. Pts: the ragdoll's points (walker frame, by bone name).
local GU_FEAT = { 'Head', 'Spine2', 'LeftHand', 'RightHand', 'LeftForeArm', 'RightForeArm', 'LeftFoot', 'RightFoot', 'LeftLeg', 'RightLeg' }
local GU_WT = { Head = 1.5, Spine2 = 1.5, LeftHand = 0.6, RightHand = 0.6, LeftForeArm = 0.6, RightForeArm = 0.6, LeftFoot = 1, RightFoot = 1, LeftLeg = 1, RightLeg = 1 }
BOT_GETUP_SEARCH = 0.45                  -- the share of each get-up clip searched (from its start)
GU_POOR = 1.0                            -- a get-up's start this unlike how he's lying (pose match cost): blended in over longer
GU_POOR_MAX = 0.8                        -- ... by up to this much more (s)
GU_HURT_K = 0.5                          -- hurt this badly (0..1): the slow, hurt get-up
BOT_GETUP_EARLY = 0.62                   -- a walking key held: the get-up cut short into walking from this far through
local function guFeatures(get)
  local hips, head = get('Hips'), get('Head')
  local hd = vec3(head.x - hips.x, head.y - hips.y, 0)
  local hl = hd:length()
  if hl < 0.05 then hd = vec3(1, 0, 0) else hd = hd * (1 / hl) end
  local side = vec3(-hd.y, hd.x, 0)
  local out = {}
  for i, nm in ipairs(GU_FEAT) do
    local r = get(nm) - hips
    out[i] = vec3(r:dot(hd), r:dot(side), r.z)
  end
  -- (and how his body's rolled / tilted: his hips' left-right line, along his body / across / up)
  local hl_ = get('LeftUpLeg') - get('RightUpLeg')
  local ll = hl_:length()
  if ll > 1e-4 then hl_ = hl_ * (0.5 / ll) end
  out[#GU_FEAT + 1] = vec3(hl_:dot(hd), hl_:dot(side), hl_.z)
  return out, atan2(hd.y, hd.x)
end
local function guClipFeatures(B, clip, f, mir)
  clip.guF = clip.guF or {}
  local key = (mir and -1 or 1) * (f + 1)
  local e = clip.guF[key]
  if not e then
    local H = botClipFK(B, clip, f, mir)
    local feat, ang = guFeatures(function(nm) return H[B.idx[nm]] end)
    e = { feat, ang }
    clip.guF[key] = e
  end
  return e[1], e[2]
end
-- the get-ups by what he's doing as he gets up (the sample's CHT_GetUpMontages rows): standing up, into a
-- crouch, walking off, running off - each from his front, back, left or right side; hurt: slowly
local GU_SETS = {
  stand = { 'rag_getup_stand_f', 'rag_getup_stand_b', 'rag_getup_stand_l', 'rag_getup_stand_r', 'sideUp' },
  crouch = { 'rag_getup_crouch_f', 'rag_getup_crouch_b', 'rag_getup_crouch_l', 'rag_getup_crouch_r' },
  walk = { 'rag_getup_walk_f', 'rag_getup_walk_b', 'rag_getup_walk_l', 'rag_getup_walk_r' },
  run = { 'rag_getup_run_f', 'rag_getup_run_b', 'rag_getup_run_l', 'rag_getup_run_r' },
  hurt = { 'rag_self_revive_f_r', 'rag_getup_stand_b', 'rag_getup_stand_l', 'rag_getup_stand_r', 'sideUp' },
}
GU_MIRROR = { sideUp = true }            -- (these searched either way round - the Mixamo side one is one side only)
GU_MIRROR_ALL = true                     -- ... and all the others too: twice the starts to match how he's lying, either side
GU_ROOT_ALIGN = true                     -- getting up: the clip turned / moved as a whole on to how he lies, eased off as he rises
GU_POOR_MATCH = 1.2                      -- a get-up's best start this unlike how he lies: only the lying-down frames searched ...
GU_LYING_SEARCH = 0.08                   -- ... this share of each get-up from its start - and he's settled whole (rolled flat) first
GU_FAR_BLEND_T = 1.8                     -- ... blended over this long (s)
GU_ROOT_MAX = 60                         -- the get-up turned on to how he lies by at most this (deg); more: no turn, a slow even blend instead
GU_LIMB_BLEND_T = 1.2                    -- getting up from the ragdoll: his arms and legs blended over to the get-up this long (s)
GU_ROOT_FADE = 0.55                      -- ... over this share of the rest of the get-up
GU_ROLL_WT = 2.0                         -- matching: how much his body's roll / tilt (his hips' left-right line) counts
function botGetUpMatch(B, C, Pts, rolling, kind, searchFrac, only)
  if not (Pts and Pts.Hips and Pts.Head) then return nil end
  for _, nm in ipairs(GU_FEAT) do if not Pts[nm] or not B.idx[nm] then return nil end end
  if not (Pts.LeftUpLeg and Pts.RightUpLeg and B.idx.LeftUpLeg and B.idx.RightUpLeg) then return nil end
  local rag, ragA = guFeatures(function(nm) return Pts[nm] end)
  local best
  -- (Unreal's: the sample's get-ups - CHT_GetUpMontages, on his back / front / side, pose-searched, not
  -- mirrored; else the older pair, either way round)
  local ue = C.rag_getup_stand_f and C.rag_getup_stand_b
  local set = ue and { C.rag_getup_stand_f, C.rag_getup_stand_b } or { C.upB, C.upF }
  local names = ue and GU_SETS[kind or 'stand']
  if names then
    local s2 = {}
    for _, nm in ipairs(names) do if C[nm] then s2[#s2 + 1] = C[nm] end end
    if #s2 > 0 then set = s2 end
  end
  -- (still moving fast: the rolling get-ups - the chooser's RollingGetup rows)
  if rolling and C.rag_getup_roll_l and C.rag_getup_roll_r then set = { C.rag_getup_roll_l, C.rag_getup_roll_r } end
  -- (only: one get-up, one way round - the one he was settled toward)
  if only and only.clip then set = { only.clip } end
  for _, up in ipairs(set) do
    if up then
      local fEnd = max(1, floor(up.n * (searchFrac or BOT_GETUP_SEARCH)))
      local mirs = (ue and not GU_MIRROR_ALL and not GU_MIRROR[up.name or '']) and { false } or { false, true }
      if only and only.clip then mirs = { only.mir and true or false } end
      for _, mir in ipairs(mirs) do
        for f = 0, fEnd, 2 do
          local feat, ang = guClipFeatures(B, up, f, mir)
          local cost = 0
          for i, nm in ipairs(GU_FEAT) do
            local d = feat[i] - rag[i]
            cost = cost + d:dot(d) * GU_WT[nm]
          end
          local dR = feat[#GU_FEAT + 1] - rag[#GU_FEAT + 1]
          cost = cost + dR:dot(dR) * GU_ROLL_WT
          if not best or cost < best.cost then best = { up = up, f = f, mir = mir, cost = cost, yaw = wrapPi(ragA - ang) } end
        end
      end
    end
  end
  return best
end


-- speed bands of the gaits: the walker's real speeds (its ball only spins so fast: walking
-- ~1.35 m/s, jog step ~2.6, run ~3.9; faster only downhill / pushed). The clips are played at
-- whatever rate keeps the feet still.
-- the stride (m a full step cycle) at a pace: from the walk / jog / run clips, between them by speed
local STRIDE_ANCHORS = { { 'walk', 1.35 }, { 'jog', 2.6 }, { 'run', 3.9 } }
function botStrideAt(C, spd)
  local prev
  for _, e in ipairs(STRIDE_ANCHORS) do
    local c = C[e[1]]
    if c and c.stride then
      if spd <= e[2] then
        if not prev then return c.stride end
        local t = (spd - prev[2]) / (e[2] - prev[2])
        return prev[1] + (c.stride - prev[1]) * t
      end
      prev = { c.stride, e[2] }
    end
  end
  return prev and prev[1] or 1.4
end

-- which landing for a drop (jw: the jump/fall so far): over ~2.5 m the roll forward and back up
-- (a long one, over ~8 m: mostly the roll too, now and then the hard landing - never after a
-- running jump: that always rolls); over ~1.3 m the landing from a fall (deep knees); smaller:
-- the jump's own landing (nil)
BOT_HARD_LAND_CHANCE = 0.2
BOT_HANG_LEAN = 14                       -- hanging, reaching out to a side: the chest leans out that way this much (deg)
BOT_LEG_BLEND_T = 0.18                   -- a new animation: the legs and hips blended over to it this quick (s); the rest smoothly
BOT_FOOT_ALIGN = true                    -- the sample's FootPlacement: each planted foot turned flat on the ground's slope under it
BOT_FOOT_ALIGN_MAX = 35                  -- ... up to this steep (deg)
function botLandClip(C, jw, vimp, w)
  local h = jw.drop or jw.peakH or 0
  vimp = max(vimp or 0, -(jw.vzMin or 0))
  -- (the sample's landings: for its own jumps always, for the others' a real drop)
  if w and jmpPickLand and jmpOn and jmpOn() and (jw.gasp or h > 0.6 or vimp > 3.5) then
    local lc = jmpPickLand(w, jw, vimp)
    if lc then return lc end
  end
  if (h > 8 or vimp > 12.5) and C.hland then
    -- (decided once per fall: the early start of the landing and the touch-down agree)
    if jw.hard == nil then
      local running = (C.rjump and jw.J == C.rjump) or (jw.hsMax or 0) > 2.4
      jw.hard = (not running) and math.random() < BOT_HARD_LAND_CHANCE
    end
    if jw.hard or not C.roll then return C.hland end
    return C.roll
  end
  if (h > 2.5 or vimp > 7.0) and C.roll then return C.roll end
  if (h > 1.3 or vimp > 5.0) and C.fland then return C.fland end
  return nil
end

-- Clip timing (w: walker state) -> the blend {clip, frame, weight, mirror}, whether he's in the
-- air, whether his feet should hold still (turning round), the body's turn against the walker
-- (lagging behind a camera turn / turn clips), and whether the feet may step on their own.
function botBlend(C, w, dt, air, vz)
  local spd = w.v:length()
  w.spdPeak = min(10, max((w.spdPeak or 0) - dt * 2.0, spd))
  if w.spdPeak ~= w.spdPeak then w.spdPeak = 0 end
  -- walking direction against where his BODY faces: forwards, sideways, backwards, in between
  if spd > 0.2 then
    local a = wrapPi(atan2(w.v.x, -w.v.y) - (w.lagYaw or 0))     -- 0 = forwards, + = to the left
    w.dirA = wrapPi((w.dirA or a) + wrapPi(a - (w.dirA or a)) * min(1, dt * 10))
  end
  -- (the step cycle - 0: the left foot down - kept going at his speed for what picks a foot by it:
  -- the stride the walk / jog / run clips take at that pace; the locomotion itself is motion matching's)
  local stride = botStrideAt(C, spd)
  if stride > 1e-3 and not air and dt > 0 and spd > 0.05 then
    w.phase = (w.phase + min(spd / stride, 3.2) * dt) % 1
  end
  w.idleT = ((w.idleT or 0) + dt) % (C.idle.n / C.idle.fps)
  local out = { { C.idle, w.idleT * C.idle.fps, 1 } }
  -- motion matching (16_mmatch): the locomotion picked from the clips' frames by where he's going
  -- and how his feet are - turns, stops, starts come from it (the old turn / stop rules stand down)
  local mmTurnHold = false
  w.mmOn = false
  -- (not while climbing / hanging / traversing: its clip switches - the keys asking for a start or a
  -- strafe - each laid a fresh pose offset over the hang, freezing the legs and bobbing the body)
  if (w.climb or w.ko or w.rag or w.sdive) and w.mm and mmReset then mmReset(w) end
  if mmStep and not (w.climb or w.ko or w.rag or w.sdive) then
    local tP = perfT()
    local okM, mo, th = pcall(mmStep, C, w, dt, air, spd)
    perfAdd('motion matching', tP)
    if okM and mo then out = mo; w.mmOn = true; mmTurnHold = th and true or false; w.tc, w.stopC = nil, nil
    elseif not okM and (w.mmErrT or -9) < (w.clock or 0) - 5 then w.mmErrT = w.clock or 0; log('W', logTag, 'Motion matching: ' .. tostring(mo)) end
  end
  local function over(clip, f, wt, mir, yaw)
    if not clip or wt <= 1e-4 then return end
    for _, e in ipairs(out) do e[3] = e[3] * (1 - wt) end
    out[#out + 1] = { clip, f, wt, mir, yaw }
  end
  local hold, sig = false, ''
  w.lagYaw = wrapPi((w.lagYaw or 0) + (w.dyaw or 0))
  if (w.dampSent or 1) < 1 and not (w.tc and w.tc.full) and not (w.mm and w.mm.shaping) then botWalkDamp(w, 1) end   -- (never left slowed)

  -- the walker's movement (16_mmatch): steered like a game character - speeds of the animations,
  -- a turning circle that grows with speed
  if moveUpdate then pcall(moveUpdate, w, dt, air) end
  -- a moving vehicle against his body: hit (the jolt alone can miss a car rolling his ball along)
  do local tP = perfT(); if botProxHit then pcall(botProxHit, w, C) end; perfAdd('cars near him', tP) end
  -- (the physics body's reactions on foot: hands out on to a car ahead, limping after a hard hit)
  if botBraceCheck then pcall(botBraceCheck, w) end
  if botLimpUpdate then pcall(botLimpUpdate, w, dt) end
  -- the sounds that aren't footsteps (23_sfx): into the water, under it, swimming
  if sfxTick then pcall(sfxTick, w, dt) end
  -- knocked over, ragdoll (15_ragdoll): the physics has the body till he's come to rest
  if w.rag then
    local tP = perfT()
    local okR, err = pcall(ragdollStep, w, dt)
    perfAdd('ragdoll', tP)
    if not okR then
      log('W', logTag, 'Ragdoll stopped: ' .. tostring(err))
      w.rag = nil
      botFreeze(w, false)
    end
    if w.rag then
      w.sig = 'ragdoll'
      w.twistTarget = 0
      return { { C.idle, 0, 1 } }, false, false, w.lagYaw, false
    end
  end
  -- (just down from a dive / just up from it: no burst of speed out of the ground - 25_sdive)
  if sdiveGuard and (w.sdive or w.sdEndT) then pcall(sdiveGuard, w, dt) end
  -- the camera dive (25_sdive): in the air / lying down - its own body, nothing else meanwhile
  if w.sdive and sdiveBlend then
    local okS, o1, o2, o3, o4, o5 = pcall(sdiveBlend, C, w, dt, air, vz)
    if okS and o1 then return o1, o2, o3, o4, o5 end
    if not okS then log('W', logTag, 'Camera dive stopped: ' .. tostring(o1)); if sdiveEnd then sdiveEnd(w) else w.sdive = nil end end
  end
  -- knocked over: fall (the way he was pushed), lie a moment, get up; nothing else meanwhile
  local ko = w.ko
  if ko then
    ko.t = (ko.t or 0) + dt
    if ko.phase == 'fall' then
      ko.f = ko.f + dt * ko.clip.fps
      local lieF = min(ko.clip.n - 1, (ko.clip.down or (ko.clip.n - 21)) + 20)   -- (the clips lie on a long while: cut short)
      if ko.f >= lieF then ko.f = lieF; ko.phase = 'lie'; ko.lieT = 0 end
      over(ko.clip, ko.f, 1, ko.mir)
    elseif ko.phase == 'lie' then
      ko.lieT = ko.lieT + dt
      over(ko.clip, ko.f, 1, ko.mir)
      if ko.lieT > 1.0 then
        -- on his back or his belly, and which way his head points - as he's actually lying
        local B = botData()
        local faceUp, headA = botLieInfo(B, ko.clip, ko.f, ko.mir)
        local up = faceUp and (C.upB or C.upF) or (C.upF or C.upB)
        if up then
          local f0 = (up == C.upF) and 40 or 4
          local _, upA = botLieInfo(B, up, f0, false)
          ko.phase, ko.up, ko.f, ko.upYaw, ko.mir = 'up', up, f0, wrapPi(headA - upA), false
        else ko.phase = 'done' end
      end
    elseif ko.phase == 'up' then
      local up = ko.up
      local f0_ = ko.f
      ko.f = ko.f + dt * up.fps * (up.upRate or (up == C.upF and 1.6 or 1.25))
      -- (a rolling get-up: the walker carried along its root motion, the way he was rolling)
      if ko.rollDir and up.rootV and ko.f < up.n - 1 then
        local rv = up.rootV[min(up.n, floor(f0_) + 1)]
        local adv = rv and math.sqrt(rv[1] * rv[1] + rv[2] * rv[2]) * dt or 0
        if adv > 1e-4 then pcall(function()
          local veh = scenetree.findObjectById(w.vid)
          ko.rollP = (ko.rollP or w.refPos) + ko.rollDir * adv
          veh:setClusterPosRelRot(veh:getRefNodeId(), ko.rollP.x, ko.rollP.y, w.refPos.z, 0, 0, 0, 1)
          w.modMoveT = w.clock or 0                        -- (moved by the mod: not a reset - botOnReset)
          veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 0, 0, 0, 0)
        end) end
      end
      -- (wanting to go - a walking key held - once he's mostly up: straight off into it)
      local inp = walkerInput[w.vid] or {}
      if not ko.fadeAt and ko.f > up.n * BOT_GETUP_EARLY and ko.f < up.n - 12 and abs(inp.x or 0) + abs(inp.y or 0) > 0.2 then
        ko.fadeAt, ko.fadeLen = ko.f, 9
        if not ko.unfrozen then ko.unfrozen = true; botFreeze(w, false) end
      end
      local fadeAt, fadeLen = ko.fadeAt or (up.n - 12), ko.fadeLen or 11
      if ko.f >= min(up.n - 1, fadeAt + fadeLen) then ko.phase = 'done'
      else over(up, ko.f, 1 - smooth(clampN((ko.f - fadeAt) / fadeLen, 0, 1)), ko.mir, ko.upYaw) end
      if not ko.unfrozen and ko.f > up.n * 0.8 then ko.unfrozen = true; botFreeze(w, false) end
    end
    if ko.phase == 'done' then
      if not ko.unfrozen then botFreeze(w, false) end
      w.lagYaw = wrapPi((w.lagYaw or 0) + (ko.upYaw or 0))           -- (stood up facing that way: turns back after the camera)
      w.ko = nil
    end
    sig = 'ko' .. tostring(ko.phase)
    w.sig = w.sig or sig
    if w.sig ~= sig then
      -- lying -> getting up: the poses are far apart: a slower, longer blend
      if ko.phase == 'up' then w.xfade, w.xfadeTau = ko.blend or 0.7, ko.blend and ko.blend * 0.3 or 0.2 else w.xfade, w.xfadeTau = 0.3, nil end
      w.xfadeTotal = w.xfade; w.xfadeNew = true
      w.sig = sig
    end
    w.twistTarget = 0
    return out, false, false, w.lagYaw, false                      -- (body keeps its own facing while down)
  end

  -- (never left passing through vehicles after a climb / vault: cars would go straight through
  -- him - no hit, no reaction)
  if w.ghost and not w.climb and not w.rag and climbGhost then
    w.ghostOffT = (w.ghostOffT or 0) + dt
    if w.ghostOffT > 0.3 then climbGhost(w, false); log('I', logTag, 'Walker: solid to vehicles again (left passing through after a climb)') end
  else w.ghostOffT = 0 end
  -- a long fall (off a roof, a big jump): limp in the air - the ragdoll takes him the rest of the
  -- way down and he lands as it does (the impact he's heading for over RAG_FALL_IMPACT m/s)
  -- (dropping to a lower ledge, aimed at it: not a fall - till he's missed it: well past its edge's height,
  -- or a while past when he should have reached it)
  local ld = w.ledgeDrop
  if ld then
    ld.t = ld.t + dt
    -- (on the ground - landed short of it: only once he's been down a moment, past the launch. Taking off a
    -- prop / vehicle's top the walker still reads as on it for a few frames: that was taken as a miss at
    -- 0.2 s, the jump to the ledge given up - the body dropping, back up to the walker, then the ragdoll)
    ld.groundT = (not air) and (ld.groundT or 0) + dt or 0
    local landedShort = ld.t > BOT_LDROP_MISS_T and ld.groundT > BOT_LDROP_GROUND_T
    if w.climb or w.rag or landedShort or ld.t > ld.T + 0.6 or (w.refPos and w.refPos.z < ld.catchZ - 1.5) then
      if not w.climb and not w.rag then log('I', logTag, string.format('Dropping to the ledge: missed it (%.2f s, %.1f m below where he was to catch it)', ld.t, ld.catchZ - (w.refPos and w.refPos.z or ld.catchZ))) end
      w.ledgeDrop, ld = nil, nil
    end
  end
  -- (just reset - the game puts him back where he got out, which can be up on something or high over the
  -- ground: no fall ragdoll - nor its scream and lying hurt - till he's been on the ground again; he lands
  -- on his feet as the walker. At most BOT_RESET_SAFE_T)
  if w.resetSafe then
    if not air and (w.clock or 0) - (w.resetT or -9) > 0.3 then w.resetSafe = nil
    elseif (w.clock or 0) - (w.resetT or -9) > BOT_RESET_SAFE_T then w.resetSafe = nil end
    if w.resetSafe == nil then log('I', logTag, 'Walker: on the ground again after the reset - falls hurt him again') end
  end
  if RAG_FALL_IMPACT and air and not w.climb and not w.rag and not w.ko and (vz or 0) < (RAG_FALL_START_VZ or -3) and not ld
     and (w.clock or 0) - (w.resetT or -9) > 1.5 and not w.resetSafe
     and ragdollOn and ragdollOn() and ragdollStart and not (w.jump and w.jump.own) then
    -- (how hard he'll land: where his flight comes down - the far side of a gap he's jumping, a car /
    -- container under him - else straight down; nothing found at all: not guessed, only once he's
    -- really falling fast)
    local imp
    local okP, LP = pcall(botPredictLanding, w, 1.5)
    if okP and LP then imp = -LP.vz
    elseif not w.hUnknown then imp = sqrt((vz or 0) ^ 2 + 2 * 9.81 * (w.hAbove or 10))
    else imp = (-(vz or 0) > RAG_FALL_BLIND_V) and 99 or 0 end
    if imp > RAG_FALL_IMPACT then
      log('I', logTag, string.format('Walker: falling too far (%.1f m/s now, %.1f m/s at the ground) - ragdoll', -(vz or 0), imp))
      -- (on a dive - its hand-plant already begun in the air: still a dive's fall, pitching on forward)
      local diving = (w.jump and w.jump.dive) or (w.diveRollT and (w.clock or 0) - w.diveRollT < 1.5)
      local why_ = diving and 'dive fall' or 'fall'
      if ragdollStart(w, vec3(0, 0, 0), why_) then if why_ == 'dive fall' then w.jump = nil end; return out, true, false, w.lagYaw, false end
    end
  end
  -- a dive that's still in the air after DIVE_RAG_T s (off something high, over a drop): he gives up the
  -- dive and the ragdoll takes him the rest of the way down
  if w.jump and w.jump.dive and air and not w.rag and not w.ko then
    w.diveAirT = (w.diveAirT or 0) + dt
    -- (over a big drop - coming down already, the landing he's heading for too hard: the ragdoll at once,
    -- no dive roll in the air first)
    local bigDrop = false
    if RAG_FALL_IMPACT and (vz or 0) < -0.5 then
      -- (how hard he'll land: where his flight comes down, as the fall's own check - not a 10 m guess
      -- when the ground under him is a gap he's diving across)
      local imp
      local okP, LP = pcall(botPredictLanding, w, 1.5)
      if okP and LP then imp = -LP.vz
      elseif not w.hUnknown then imp = sqrt((vz or 0) ^ 2 + 2 * 9.81 * (w.hAbove or 10))
      else imp = (-(vz or 0) > RAG_FALL_BLIND_V) and 99 or 0 end
      bigDrop = imp > RAG_FALL_IMPACT
    end
    -- (not before the dive's had a moment: his body out flat, pitching forward - the ragdoll then goes on
    -- turning the way he dove; at once, it started from the take-off, upright)
    if bigDrop and (w.diveAirT or 0) < (DIVE_RAG_MIN_T or 0) then bigDrop = false end
    if ((DIVE_RAG_T and w.diveAirT > DIVE_RAG_T) or bigDrop) and ragdollOn and ragdollOn() and ragdollStart then
      log('I', logTag, string.format('Walker: in the air %.1f s on a dive - ragdoll', w.diveAirT))
      w.diveAirT = 0
      if ragdollStart(w, vec3(0, 0, 0), 'dive fall') then w.jump = nil; return out, true, false, w.lagYaw, false end
    end
  else w.diveAirT = 0 end
  -- getting into / out of a car (19_car): a get-out just begun, the walk to the door
  if carTick then local okK, eK = pcall(carTick, C, w, dt); if not okK then log('W', logTag, 'Car in / out: ' .. tostring(eK)); w.car = nil end end
  -- the sample's traversal (17_trav): where he's been, the jump key held - tried every frame
  do local tP = perfT(); if travTick then pcall(travTick, w, C, dt) end; perfAdd('traversal checks', tP) end
  -- (deep water: swimming - 21_swim)
  if swimTick then pcall(swimTick, w, C, dt) end
  -- in the air near a ledge within reach: catch it; walking on to an edge with a drop: jump down
  if not air then w.aimGrab, w.wrChain = nil, nil end                -- (landed: no ledge aimed at, no chain)
  local tCk = perfT()
  if not w.climb and climbTry then
    if air and w.jump and (w.jump.phase == 'air') and not w.jump.dive then
      w.catchT = (w.catchT or 0) + 1
      if w.catchT % 2 == 0 then
        local okG, grabbed = pcall(climbTry, w, C, true)
        -- (off a wall run: the next wall alongside - straight into another wall run, no key)
        if not (okG and grabbed) and w.wrChain and climbWallRunTry then
          pcall(climbWallRunTry, w, C, { air = true, maxAng = 55, maxDist = 1.1, minSpd = 2.0 })
        end
      end
    elseif not air and climbEdgeCheck then
      local okA, started = false, false
      -- (the old run-up vault on its own - not with the sample's traversal: that's the jump key's)
      if climbVaultTry and not (travCanDo and TRAV_ON and travMeta and travMeta()) then okA, started = pcall(climbVaultTry, w, C, spd)
      else
        if botDiveTry then okA, started = pcall(botDiveTry, w, false) end
        -- (the sample's chooser rolled one of the other vaults for this one: 14_climb's, at random)
        if not (okA and started) and climbVaultTry and w.vaultRoll and w.vaultRoll.old and (w.clock or 0) - w.vaultRoll.t < 1.2 then
          okA, started = pcall(climbVaultTry, w, C, spd)
          -- (none of the old ones fits it (VAULT_WHY): the sample's own, the next frame)
          if not (okA and started) and w.vaultNo then w.vaultRoll.old = false; if w.hipPick then w.hipPick.pick = 'gasp' end end
        end
      end
      if climbWallRunAuto and not (okA and started) then okA, started = pcall(climbWallRunAuto, w, C, spd) end
      if climbAutoTry and not (okA and started) then okA, started = pcall(climbAutoTry, w, C, spd) end
      if not (okA and started) then pcall(climbEdgeCheck, w, C, spd) end
    end
  end
  perfAdd('climb / vault / wall checks', tCk)
  -- climbing (14_climb): the climb has the whole body
  if w.climb then
    local tP = perfT()
    local okC, o, by = pcall(climbUpdate, C, w, dt)
    perfAdd('climbing', tP)
    if not okC then
      log('W', logTag, 'Climb stopped: ' .. tostring(o)); w.climb = nil; botFreeze(w, false)
      if w.ghost and climbGhost then climbGhost(w, false) end
    else
      sig = 'climb' .. tostring(w.climb and w.climb.phase or 'end') .. tostring(w.climb and w.climb.clip and w.climb.clip.name)
      if w.sig ~= sig then
        -- (grab -> hang and climb -> settle carry on from the same pose: no easing)
        if not ((w.sig or ''):find('^climbgrabjhang') or sig:find('^climbsettle')) then
          -- (into a vault from a run: a longer easing - the run's legs are wherever they were)
          local T = sig:find('^climbvault') and 0.45 or 0.3
          w.xfade, w.xfadeTau, w.xfadeTotal, w.xfadeNew = T, nil, T, true
        end
        w.sig = sig
      end
      w.lagYaw = wrapPi(by or 0)
      w.twistTarget = 0
      return o, false, true, w.lagYaw, false
    end
  end

  -- hit reaction (flinch / stagger): the pose bends with it (botPose); a stagger still going
  -- fast after a moment: he couldn't catch himself - over he goes
  -- hit from the front / behind: the flinch / stagger clip plays (a flinch only standing or
  -- walking slowly: faster, just the bend); from the side: the bend alone
  local rc = w.react
  if rc then
    rc.t = rc.t + dt
    rc.clipOn = false
    if rc.clip then
      rc.f = rc.f + dt * rc.clip.fps
      if rc.f >= rc.fEnd then rc.clip = nil
      else
        local wt = rc.clipW * smooth(clampN(rc.t / 0.1, 0, 1)) * (1 - smooth(clampN((rc.f - (rc.fEnd - 12)) / 12, 0, 1)))
        if rc.kind == 'flinch' then wt = wt * (1 - clampN((spd - 0.4) / 0.8, 0, 1)) end
        rc.clipOn = wt > 0.3
        over(rc.clip, rc.f, wt)
      end
    end
    if rc.kind == 'stagger' and rc.t > 0.35 and rc.t < 0.9 and spd > 3.0 then
      botKnockDown(w, C, rc.dir.x, rc.dir.y, 0)
    elseif rc.t > 1.6 and not rc.clip then w.react = nil end
  end

  -- running slide: full run and the crouch key (pressed, not held from before) - Running Slide,
  -- then on as before (crouched if it's still held)
  if botCrouchKeyTick then botCrouchKeyTick(w) end
  local crouchNow = w.crouch == true
  local crouchPress = crouchNow and not w.prevCrouch
  w.prevCrouch = crouchNow
  -- (the slide loop itself - 'a and b and c' gave the last of them: the into-slide clip, its first frame a running stride)
  local GS = (C.slide_footout_into_lfoot and C.slide_footout_into_rfoot) and C.slide_footout_loop or nil
  -- the sample's sliding (BP_MovementMode_Slide; its ToSlide / FromSlide transitions): crouching at over
  -- 3.8 m/s on the ground - a slide, played as its slide set: into it off the foot that's down, the
  -- slide loop, then out of it to however he's going on (standing / crouched, still / moving). The
  -- walker's movement while sliding: the slide mode (driverArmsSender.setSlide - the slope ahead sent)
  local hvS = w.vWorld and sqrt(w.vWorld.x * w.vWorld.x + w.vWorld.y * w.vWorld.y) or spd
  if GS then
    local sl = w.slide
    -- (the mod's crouch key: one slide per press, started as it's pressed at speed, lasting while it's held -
    -- not started again on its own while it's still held, nor by a crouch left on by a tap)
    local keyOk, inV = true, BOT_SLIDE_IN_V
    if WALK_CROUCH_TOGGLE then
      keyOk = w.crouchKeyHeld and not w.slideUsed and ((w.clock or 0) - (w.crouchKeyT or -9)) < 0.4
      inV = BOT_SLIDE_KEY_V
    end
    -- (the key's own: down is enough - the walker's crouch reported back can lag behind it)
    local crouchIn = crouchNow or (WALK_CROUCH_TOGGLE and w.crouchKeyHeld == true)
    if not sl and keyOk and crouchIn and not air and not w.jump and not w.climb and not w.rag and not w.ko and hvS > inV then
      w.slideUsed = true
      local lf = ((w.phase or 0) % 1) < 0.5
      sl = { g = true, ph = 'in', clip = lf and C.slide_footout_into_lfoot or C.slide_footout_into_rfoot, f = 0, lf = 0, t = 0, sendT = 0, byKey = WALK_CROUCH_TOGGLE }
      log('I', logTag, string.format('Slide (the crouch key, %.1f m/s)', hvS))
      w.slide, w.slideOut, w.tc, w.stopC = sl, nil, nil, nil
    end
    if sl and sl.g then
      sl.t = sl.t + dt
      local quit = air or w.jump or w.climb or w.rag or w.ko
      -- (the key's slide: lasts while the key's held - let go, it ends)
      local held = (sl.byKey and w.crouchKeyHeld == true) or (not sl.byKey and crouchNow)
      -- (held: one long slide - in its pose, moving on - not ended when it slows, and never started over)
      if quit or (sl.byKey and not held) or (not held and not crouchNow) or (not held and sl.t > 0.25 and hvS <= BOT_SLIDE_OUT_V) then
        w.slide = nil
        botSlideCmd(w, false)
        if not quit then
          -- (out of it to: crouched or standing, still or moving - his keys and gait)
          local inpO = walkerInput[w.vid] or {}
          local keys = abs(inpO.x or 0) > 0.2 or abs(inpO.y or 0) > 0.2
          local nm
          -- (the key's slide: crouched after it only if the key's still held - the walker's crouch, reported
          -- back a moment late, still said crouched as it was let go: 2 steps crouched, then up)
          if sl.byKey then crouchNow = w.crouchKeyHeld == true; w.slideStandT = (not crouchNow) and (w.clock or 0) or nil end
          if crouchNow then nm = keys and 'slide_footout_out_moving_crouch' or 'slide_footout_out_idle_crouch'
          elseif not keys then nm = 'slide_footout_out_idle_stand'
          else nm = ((walkerTier and walkerTier[w.vid] or 1) >= 1) and 'slide_footout_out_moving_run' or 'slide_footout_out_moving_walk' end
          if C[nm] then w.slideOut = { clip = C[nm], f = 0 } end
          if crouchNow and C.crouch2 then w.cf2 = C.crouch2.n - 1 end
          w.spdPeak = 0
        end
      else
        -- (the slope the way he slides, for the slide mode: + uphill; sent ~10 times a second)
        sl.sendT = sl.sendT - dt
        if sl.sendT <= 0 then
          sl.sendT = 0.1
          botSlideCmd(w, true, botSlideSlope(w), held)
        end
        local rate = clampN(hvS / max(0.5, GS.speed or 4.6), MM_RATE_MIN or 0.85, MM_RATE_MAX or 1.15)
        if sl.ph == 'in' then
          sl.f = sl.f + dt * sl.clip.fps
          if sl.f >= BOT_SLIDE_IN_F then sl.ph = 'loop'; sl.lf = 0 end
        end
        local wLoop = 0
        if sl.ph == 'loop' or sl.f > BOT_SLIDE_IN_F - BOT_SLIDE_X_F then
          -- (held: kept in the slide pose - the loop's played only through the crossfade into it, then still,
          -- not cycled; his motion is the slide itself carrying him on)
          if not (held and sl.ph == 'loop') then sl.lf = (sl.lf + dt * GS.fps * rate) % GS.n end
          wLoop = sl.ph == 'loop' and 1 or smooth(clampN((sl.f - (BOT_SLIDE_IN_F - BOT_SLIDE_X_F)) / BOT_SLIDE_X_F, 0, 1))
        end
        if wLoop < 1 then over(sl.clip, min(sl.f, sl.clip.n - 1), smooth(clampN(sl.t / BOT_SLIDE_BLEND, 0, 1))) end
        if wLoop > 0 then over(GS, sl.lf, wLoop) end
        sig = sig .. 'slide'
      end
    end
  elseif crouchPress and C.slide and not air and not w.jump and not w.slide and max(spd, (w.spdPeak or 0) - 0.3) > 3.0 then
    w.slide = { f = 0 }
  end
  if w.slide and not w.slide.g then
    local sl, SC = w.slide, C.slide
    sl.f = sl.f + dt * SC.fps
    if sl.f >= SC.n - 1 or air then w.slide = nil
    else
      over(SC, sl.f, 1 - smooth(clampN((sl.f - (SC.n - 9)) / 8, 0, 1)))
      sig = sig .. 'slide'
    end
  end
  -- crouch (the walker's crouch key): Standing To Crouched down (back up: played backwards),
  -- then Crouching Idle / Crouched Walking by speed
  local CT = C.crouch2
  local Cr = C.crouch
  -- (just up out of a key slide: standing, whatever the walker's lagging crouch still says)
  if w.slideStandT and (w.clock or 0) - w.slideStandT < 0.8 and not w.crouchKeyHeld then crouchNow = false
  else w.slideStandT = nil end
  if CT and C.cidle and not w.slide then
    local n = CT.n
    w.cf2 = w.cf2 or 0
    local target = crouchNow and (n - 1) or 0
    if w.cf2 < target then w.cf2 = min(target, w.cf2 + dt * CT.fps * 1.2)
    elseif w.cf2 > target then w.cf2 = max(target, w.cf2 - dt * CT.fps * 1.6) end
    if not air and w.cf2 > 0 then
      local m = clampN(spd / 0.6, 0, 1)
      if w.cf2 < n - 1 then
        over(CT, w.cf2, 1)                                          -- (going down / coming up)
      else
        local CI = C.cidle
        w.cIdleT = ((w.cIdleT or 0) + dt) % (CI.n / CI.fps)
        over(CI, w.cIdleT * CI.fps, 1)
        local CW = C.cwalk
        if CW and m > 0 then
          w.cPhase = ((w.cPhase or 0) + min(spd / max(0.1, CW.stride or 1), 3) * dt) % 1
          over(CW, ((w.cPhase + (CW.strikeL or 0)) % 1) * CW.n, m)
        end
      end
    end
  elseif Cr and not w.slide then
    local up, n = Cr.up or (Cr.n - 1), Cr.n
    w.cf = w.cf or (n - 1)
    local target = crouchNow and (Cr.down or 0) or (n - 1)
    if w.cf > target then
      if w.cf > up then w.cf = up end
      w.cf = max(target, w.cf - dt * Cr.fps * 3)
    elseif w.cf < target then
      w.cf = min(target, w.cf + dt * Cr.fps * 1.6)
      if w.cf >= up then w.cf = n - 1 end
    end
    if w.cf < n - 1 and not air then over(Cr, w.cf, 1 - 0.45 * clampN(spd / 0.6, 0, 1)) end
  end

  -- (out of a slide: on top of the crouch / locomotion it hands over to)
  if w.slideOut then
    local so = w.slideOut
    so.f = so.f + dt * so.clip.fps
    if so.f >= BOT_SLIDE_OUT_F or air or w.jump or w.rag or w.ko or w.climb then w.slideOut = nil
    else over(so.clip, so.f, 1 - smooth(clampN((so.f - (BOT_SLIDE_OUT_F - BOT_SLIDE_X_F)) / BOT_SLIDE_X_F, 0, 1))); sig = sig .. 'slideout' end
  end
  w.prevSpd = spd

  -- turning: the body keeps facing where it was while the walker (camera) turns, then turns
  -- at a natural pace - on the spot the turn clip, whipping round the walking 180, running the
  -- running turn (mirrored for the other way); a small turn standing: the feet step round
  local bodyYaw
  w.noCatchT = max(0, (w.noCatchT or 0) - dt)
  w.dtLast = dt
  -- where the body is heading for, against the walker: where the camera looks (the walker's ball
  -- only comes round after the camera, at its own pace) - or the walker itself, if not known
  local camRel
  if w.camFwd and w.L and w.B and (w.clock or 0) - (w.camT or -1) < 0.5 then
    camRel = atan2(w.camFwd:dot(w.L), -w.camFwd:dot(w.B))
  end
  local tgt = camRel or 0
  -- (facing the way he goes - cfg.walkFaceCamera off: standing, he stays as he is and only looks round)
  local moveFace = walkStrafing and not walkStrafing(w) or false  -- (the sample's rotation modes: orient to movement unless strafing / aiming)
  -- (first person - the camera at his eyes, 12_walker: he faces where you look, walking or running; the legs
  -- strafe / back-pedal for the rest)
  local fpv = w.fpCamT and os.clock() - w.fpCamT < 0.3
  -- (the pistol out - 34_pistol: he faces where you look too, as in first person - running flat out and not
  -- aiming, the way he runs)
  if not fpv and pistolDrawn and pistolDrawn(w) and (spd < (PISTOL_ONE_HAND_V or 2.4) or pistolAimK(w) > 0.3) then fpv = true end
  if fpv and camRel then moveFace = false end
  if moveFace then tgt = moveFacing(w, spd) or w.lagYaw or 0 end
  -- (sliding: the body faces the way he slides - the sample's slide mode, facing smoothing 0.15 s)
  local slideFace = w.slide and w.slide.g and w.vWorld and w.L and w.B and (w.vWorld.x * w.vWorld.x + w.vWorld.y * w.vWorld.y) > 0.25
  if slideFace then tgt = atan2(w.vWorld:dot(w.L), -w.vWorld:dot(w.B)) end
  -- how fast the view is turning (camera, else the walker) and how long it's been still
  local vt
  if camRel and w.camFwd then
    local cw = atan2(w.camFwd.y, w.camFwd.x)
    vt = (w.prevCamW and dt > 0) and abs(wrapPi(cw - w.prevCamW)) / dt or 0
    w.prevCamW = cw
  else vt = abs(w.dyaw or 0) / max(dt, 1e-3) end
  w.viewTurn = (w.viewTurn or 0) + (vt - (w.viewTurn or 0)) * min(1, dt * 8)
  w.camRest = (vt > 0.15) and 0 or ((w.camRest or 0) + dt)
  w.headTo = tgt
  if moveFace and spd < 0.4 and camRel then w.headTo = camRel end      -- (standing: the head / chest look where the camera does)
  local off = wrapPi(w.lagYaw - tgt)                               -- the body this far off where it's heading
  -- no turn clip: the body comes round toward where it's heading, easing in and out (its turn
  -- speed builds up and slows down again near the end). Standing, a turn of up to ~70 deg is
  -- taken by the upper body alone (head, chest - botPose) till the view rests a moment.
  -- (motion matching playing a turn clip: the clip turns the body)
  if not bodyYaw and w.mmOn and w.mm and w.mm.turning then
    bodyYaw = w.lagYaw
    if mmTurnHold then hold = true end
  end
  if not bodyYaw then
    off = wrapPi(w.lagYaw - tgt)
    local maxRate = (spd < 0.6 and 2.2 or (spd < 2.6 and 2.4 or 3.6))
    local gain, accR = 3.0, 9.0
    -- (facing the way he goes, on the move: the body keeps up with his path - its turning circle
    -- already sets the pace)
    if moveFace and spd > 0.6 then maxRate, gain, accR = MOVE_FACE_RATE, 8.0, 40.0 end
    if slideFace then maxRate, gain, accR = 8.0, 1 / BOT_SLIDE_FACE_T, 60.0 end
    if air then maxRate, gain, accR = rad(300), 8.0, 60.0 end         -- (falling: the sample's turning rate limit, 300 deg/s)
    local want = -(off > 0 and 1 or -1) * min(maxRate, abs(off) * gain)
    -- (first person: quicker round, and standing he turns once you're past FP_STAND_TURN - not 70 deg - so his body
    -- is never left far behind the view)
    if fpv then maxRate, gain = max(maxRate, FP_TURN_RATE), max(gain, 6.0); accR = max(accR, 30.0) end
    local standT = (pistolDrawn and pistolDrawn(w)) and (PISTOL_STAND_TURN or 15) or (fpv and FP_STAND_TURN or 70)
    if not moveFace and spd < 0.6 and not air and abs(off) <= rad(standT) and w.camRest < 0.45 then want = 0 end
    local acc = accR * dt
    w.yawVel = (w.yawVel or 0) + clampN(want - (w.yawVel or 0), -acc, acc)
    local step = w.yawVel * dt
    if (off > 0 and off + step < 0) or (off < 0 and off + step > 0) then step = -off; w.yawVel = 0 end
    w.lagYaw = wrapPi(tgt + off + step)
    bodyYaw = w.lagYaw
  end
  -- (first person: his body never further behind the view than WALK_FP_BODY_MAX - past it, it's brought round with it)
  if fpv and camRel and not air and not slideFace then
    local o2 = wrapPi((w.lagYaw or 0) - camRel)
    local mx = rad((pistolDrawn and pistolDrawn(w)) and (PISTOL_BODY_MAX or 30) or (WALK_FP_BODY_MAX or 70))   -- (the pistol out: kept squarer to it - the arms don't wring round)
    if abs(o2) > mx then
      w.lagYaw = wrapPi(camRel + (o2 > 0 and mx or -mx))
      bodyYaw = w.lagYaw
    end
  end

  -- jump: crouch (charge) -> push off -> in the air (falling: the falling loop) -> landing
  -- (a small hop lightly, a long fall: the roll when moving, else the hard landing)
  local J = (w.jump and w.jump.J) or C.jump
  local airborne = false
  if J then
    local jw = w.jump
    if air and not jw then
      -- (off an edge - the sample's: the step off it, walking / running, off the foot that's last down)
      local oc, of_
      if (vz or 0) <= 0.8 and jmpPickOff then oc, of_ = jmpPickOff(w) end
      if oc then jw = { phase = 'air', J = oc, f = max(of_, oc.takeoff), gasp = true, off = true }; J = oc
      else jw = { phase = 'air', f = (vz or 0) > 0.8 and J.takeoff or (J.apex + 3) } end
      w.jump = jw
    end
    if jw then
      jw.t = (jw.t or 0) + dt
      if jw.wallKick and botWallDiveTick then pcall(botWallDiveTick, w, C, jw) end
      if jw.phase == 'charge' then
        -- the crouch before the jump (frames from standing to the deepest point of the take-off crouch)
        local deep = J.takeoff - 18
        jw.f = min(deep, (J.takeoff - 36) + jw.t * J.fps * 1.6)
        if jw.auto and jw.t >= 0.18 then jw.phase = 'push' end
        if air then jw.phase = 'air' end
      elseif jw.phase == 'push' then
        jw.f = jw.f + dt * J.fps * (jw.gasp and 1.0 or jw.J and 1.3 or 2.6)
        if not jw.fired and jw.f >= J.takeoff - (jw.gasp and 3 or 4) then
          jw.fired = true; jw.firedT = jw.t; botJumpImpulse(w, jw.k or 1)
          -- (a dive: up enough to clear the top, along enough to come down past its far side)
          if jw.dive then pcall(function()
            local vz = sqrt(2 * 9.81 * (jw.dive.h + 0.45))
            local tFl = 2 * vz / 9.81
            local hv = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0) or vec3(0, 0, 0)
            local hs = hv:length()
            local dir = hs > 0.3 and hv * (1 / hs) or nil
            local addH = dir and max(0, jw.dive.need / tFl - hs) or 0
            local addZ = max(0, vz - JMP_GAME_VZ)
            local add = (dir and dir * min(addH, 3) or vec3(0, 0, 0)) + vec3(0, 0, addZ)
            local veh = scenetree.findObjectById(w.vid)
            veh:applyClusterVelocityScaleAdd(veh:getRefNodeId(), 1, add.x, add.y, add.z)
          end) end
        end
        if air then jw.phase = 'air'; jw.f = max(jw.f, J.takeoff)
        elseif jw.fired and jw.t - jw.firedT > 0.5 then w.jump = nil; jw = nil end
      end
      if jw and jw.phase == 'air' then
        if air then
          jw.airT = (jw.airT or 0) + dt
          jw.vzMin = min(jw.vzMin or 0, vz or 0)
          jw.hsMax = max(jw.hsMax or 0, spd)                       -- (how fast along he went: off a run)
          jw.peakH = max(jw.peakH or 0, w.hAbove or 0)
          jw.zMax = max(jw.zMax or (w.posZ or 0), w.posZ or 0)
          if jw.J and J.apex and not jw.off then
            -- (a running / backward jump: its flight fitted to the real one - up to the top as he
            -- rises, down to the landing as he comes down)
            jw.vz0 = max(jw.vz0 or 0, vz or 0)
            local v0 = max(1.0, jw.vz0)
            local fr
            if (vz or 0) > 0 then fr = J.takeoff + (J.apex - J.takeoff) * clampN(1 - (vz or 0) / v0, 0, 1)
            elseif jw.dive and DIVE_FLIGHT_TO_GROUND then
              -- (a dive: its way down stretched to the time he really has till the ground - the speed
              -- down against the take-off's ran it out half way down any drop, the dive's last pose
              -- held in mid air; over a short one it matched)
              jw.tDown = (jw.tDown or 0) + dt
              local vd, hA = -(vz or 0), min(w.hAbove or 10, 30)
              local tg = (-vd + sqrt(vd * vd + 2 * 9.81 * max(0, hA))) / 9.81
              fr = J.apex + (J.land - 3 - J.apex) * clampN(jw.tDown / max(1e-3, jw.tDown + tg), 0, 1)
            else fr = J.apex + (J.land - 3 - J.apex) * clampN(-(vz or 0) / v0, 0, 1) end
            jw.f = max(jw.f, min(fr, J.land - 3))
          else
            jw.f = min(jw.f + dt * J.fps, J.land - 3)
          end
          airborne = true
          -- about to touch down from a real drop: start the landing (roll / landing from a fall)
          -- a moment early so the legs reach for the ground as they do in the clip
          if not jw.pre and not jw.own and (vz or 0) < -1 then
            local tg = (w.hAbove or 10) / max(1, -(vz or 0))
            if tg < 0.3 then
              local lc = botLandClip(C, jw, sqrt((vz or 0) ^ 2 + 2 * 9.81 * (w.hAbove or 0)), w)
              -- (a dive's roll: from the frame that matches him now - no lead-in from its upright start)
              if lc and lc.land then jw.pre = { clip = lc, f = lc.diveRoll and lc.land or max(0, lc.land - tg * lc.fps), wt = 0 } end
            end
          end
        else
          -- landed: how hard? (a long drop: the roll / landing it already started, else the jump's own landing)
          local impact = -(jw.vzMin or 0)
          if jw.zMax and w.posZ then jw.drop = jw.zMax - w.posZ end      -- (how far he really fell: onto a roof / container too)
          jw.phase, jw.t0 = 'land', J.land
          jw.f = max(jw.f, J.land)
          jw.impact = impact
          local lc = jw.pre and jw.pre.clip or ((not jw.own) and botLandClip(C, jw, 0, w)) or nil
          if lc then
            w.landC = { clip = lc, f = jw.pre and jw.pre.f or (lc.land or 0), gasp = lc.name and lc.name:sub(1, 4) == 'jmp_' or nil }
            if lc == C.hland then botFreeze(w, true, 1.2) end
            w.jump = nil; jw = nil
          end
        end
      end
      if jw and jw.phase == 'land' then
        jw.f = jw.f + dt * J.fps
        local len = (spd > 0.5) and 8 or min(24, (J.settled or (J.land + 24)) - J.land)
        local k = clampN(0.25 + ((jw.impact or 3) - 2) / 5, 0.25, 1)
        if jw.own then len, k = (spd > 0.5) and 12 or max(8, J.n - 1 - J.land), 1 end   -- (a vault off an edge: its own landing - eased into the run if he's going on)
        if jw.own and J.settled and J.settled > J.land + 4 then len = J.settled - J.land end   -- (a landing roll / heavy landing: all of it)
        local wj = (1 - smooth(clampN((jw.f - J.land) / len, 0, 1))) * k
        if jw.own and J.settled and J.settled > J.land + 4 then wj = 1 - smooth(clampN((jw.f - (J.settled - 10)) / 10, 0, 1)) end   -- (held, then eased out at its end)
        if wj <= 0.001 or jw.f >= J.n - 1 or jw.f - J.land >= len then w.jump = nil; jw = nil
        else over(J, jw.f, wj) end
      elseif jw then
        over(J, jw.f, 1)
        -- (a dive: the jump's take-off over it, the dive's flight coming through once he's off)
        local ds = jw.ds
        if ds then
          ds.f = min(ds.hold or (ds.clip.n - 1), ds.f + dt * (ds.rate or ds.clip.fps))
          local wd = 1
          if ds.tIn then ds.tIn = ds.tIn + dt; wd = smooth(clampN(ds.tIn / (ds.tInT or 0.3), 0, 1)) end   -- (eased in, mid-air)
          if jw.fired then wd = 1 - smooth(clampN((jw.t - (jw.firedT or jw.t)) / DIVE_JUMP_BLEND, 0, 1)) end
          if wd > 0.01 then over(ds.clip, ds.f, wd) elseif not (ds.tIn and ds.tIn < 0.3) then jw.ds = nil end
        end
        -- a long fall: arms and legs flailing (the falling loop) over the jump's in-air pose -
        -- once it starts it stays on till he lands, easing in over ~0.6 s
        local FC = (jw.gasp and C.jmp_jump_loop_fall) or C.fall
        if jw.phase == 'air' and FC and not jw.own and not jw.dive then
          local fallen = (jw.zMax and w.posZ) and (jw.zMax - w.posZ) or 99
          if not jw.falling and (vz or 0) < -2.5 and fallen > 1.0 and ((w.hAbove or 0) > 2.5 or (jw.airT or 0) > 1.0) then jw.falling = true; jw.fallT = 0 end
          -- (the sample's: its start played out, still coming down - its falling loop)
          if not jw.falling and jw.gasp and jw.f >= J.n - 2 and (vz or 0) < -0.5 then jw.falling = true; jw.fallT = 0 end
          if jw.falling then
            jw.fallT = jw.fallT + dt
            jw.fallW = min(1, (jw.fallW or 0) + dt / (jw.gasp and 0.3 or 0.6))
            over(FC, (jw.fallT * FC.fps) % FC.n, smooth(jw.fallW))
            -- in the air a long while (~2 s): the falling-from-a-great-height loop takes over
            if C.fallX and (jw.airT or 0) > 2.0 then
              jw.fallXW = min(1, (jw.fallXW or 0) + dt / 0.5)
              over(C.fallX, ((jw.airT - 2.0) * C.fallX.fps) % C.fallX.n, smooth(jw.fallXW))
            end
          end
        end
        if jw.pre then
          local pr = jw.pre
          pr.f = min(pr.f + dt * pr.clip.fps, pr.clip.land)
          pr.wt = min(1, pr.wt + dt / 0.2)
          over(pr.clip, pr.f, smooth(pr.wt))
        end
      end
      if jw then sig = sig .. 'jump' .. jw.phase end
    end
  end
  -- off the wall (Jump From Wall): the rest of the clip in the air, turned as on the wall - its own
  -- turn round shows (the body's facing goes on after the camera), faded out at its end
  local wa = w.wallAir
  if wa then
    local WC = C.wjump
    wa.f = wa.f + dt * (WC and WC.fps or 30)
    if not WC or wa.f >= WC.n - 1 or (not air and wa.f > (WC.apex or 23) + 4) then w.wallAir = nil
    else
      local wy, yo = 0, 0
      if wa.D then
        -- (off a wall run: its push-off legs, facing the way he flies - the clip's own turn round
        -- taken out, it's for jumping off backwards)
        if w.L and w.B then wy = atan2(wa.D:dot(w.L), -wa.D:dot(w.B)) end
        local cy = WC.yaw and WC.yaw[min(#WC.yaw, max(1, floor(wa.f) + 1))] or 0
        local turn = rad(cy) * (wa.mir and -1 or 1)
        yo = wrapPi(wy - (bodyYaw or 0) - turn)
      else
        if w.L and w.B then wy = atan2(wa.F:dot(w.L), -wa.F:dot(w.B)) end
        yo = wrapPi(wy - (bodyYaw or 0))
      end
      over(WC, wa.f, (wa.wt or 1) * (1 - smooth(clampN((wa.f - (WC.n - 8)) / 7, 0, 1))), wa.mir, yo)
      sig = sig .. 'wallair'
    end
  end
  -- (dropping to a lower ledge: the arms up for its edge as it comes - the jump-to-hang's reach)
  do
    local ld = w.ledgeDrop
    if ld and C.jhang and air then
      local k = smooth(clampN((ld.t - (ld.T - 0.5)) / 0.35, 0, 1))
      if k > 0.01 then over(C.jhang, 12, k) end
    end
  end
  if not air and w.leftLedge then w.leftLedge = nil end
  -- a roll / hard landing
  local lc = w.landC
  -- (a landing roll with no keys held: out of it to a stop - braking if he's still going, standing
  -- straight up out of the roll if not - not the roll's own running strides played on the spot)
  if lc and lc.gasp and not lc.from and lc.clip.name and lc.clip.name:find('_roll_') and botRollOut then
    local okO, nl = pcall(botRollOut, C, w, lc)
    if okO and nl then w.landC = nl; lc = nl end
  end
  if lc then
    lc.f = lc.f + dt * lc.clip.fps
    local wl = 1 - smooth(clampN((lc.f - (lc.clip.n - 10)) / 9, 0, 1))
    if lc.gasp and jmpLandHold then
      -- (the sample's: the landing for a moment after touch-down - JustLanded - then the locomotion again)
      lc.hold = lc.hold or jmpLandHold(lc, w)
      local after = (lc.f - (lc.clip.land or 0)) / lc.clip.fps
      wl = min(wl, 1 - smooth(clampN((after - lc.hold) / JMP_LAND_FADE, 0, 1)))
    end
    if lc.endF then
      -- (to a stop: handed back once he's settled - or as soon as a key's pressed, off he goes)
      local ip = walkerInput[w.vid] or {}
      if abs(ip.x or 0) + abs(ip.y or 0) > 0.2 and not lc.keyed then lc.keyed = true; lc.endF = math.min(lc.endF, lc.f) end
      wl = math.min(wl, 1 - smooth(clampN((lc.f - lc.endF) / 6, 0, 1)))
    end
    if lc.f >= lc.clip.n - 1 or wl <= 0.001 then w.landC = nil
    elseif lc.from then
      -- (crossing over from the roll: it plays on under, the new one coming in)
      local fr = lc.from
      fr.f = min(fr.clip.n - 1, fr.f + dt * fr.clip.fps)
      lc.xT = (lc.xT or 0) + dt
      local xw = smooth(clampN(lc.xT / BOT_ROLL_OUT_X, 0, 1))
      if xw < 1 then over(fr.clip, fr.f, wl) else lc.from = nil end
      over(lc.clip, lc.f, xw < 1 and xw or wl)
      sig = sig .. 'land' .. lc.clip.name
    else over(lc.clip, lc.f, wl); sig = sig .. 'land' .. lc.clip.name end
  end
  -- standing about: now and then another idle (after ~5 s, nothing close by); a while (~10 s)
  -- with a car / wall right behind him: he sits on it / leans on it
  local restYaw
  restYaw, hold, sig = botIdleRest(C, w, dt, spd, air, bodyYaw, over, hold, sig)
  if restYaw then bodyYaw = restYaw; w.lagYaw = restYaw end
  -- an emote (22_emote) made from a clip: over the rest - the whole body standing, else the upper body
  if emoteBlend and w.emote then
    local okE, full = pcall(emoteBlend, w, C, out, spd, air)
    if okE and full then hold = true elseif not okE then log('W', logTag, 'Emote: ' .. tostring(full)); w.emote = nil end
  end
  -- drawing / putting away the pistol (34_pistol): its animation over his upper body
  if pistolBlend and w.gun then
    local okG, eG = pcall(pistolBlend, w, C, out)
    if not okG then log('W', logTag, 'Pistol draw: ' .. tostring(eG)) end
  end
  -- something new started / ended: ease from the last pose into the new one
  if w.sig ~= sig then
    local T = w.exitBlend or 0.25                                     -- (out of a vault into the run: a little longer)
    w.exitBlend = nil
    w.xfade, w.xfadeTau, w.xfadeTotal, w.xfadeNew = T, nil, T, true; w.sig = sig
  end
  -- the upper body turns toward where the walker faces (cancelling the body's lag), not while a
  -- turn clip / landing / getting up has the body
  local tw = 0
  if not hold and not w.landC and not w.stopC then tw = clampN(wrapPi((w.headTo or 0) - (bodyYaw or 0)), -rad(85), rad(85)) end
  w.twistTarget = tw
  local stepFree = spd < 0.4 and not hold and not w.jump and not w.landC and not w.stopC and not air and not w.rest
  if w.react and w.react.kind == 'stagger' then stepFree = true end    -- (catch-steps)
  w.bodyYawOut = bodyYaw
  return out, airborne, hold, bodyYaw, stepFree
end

-- running off an edge (a drop of 1.2 m or more): off it in a vault - the spinning vault off a
-- low height, the long dive off a high one (~3 m or more: a roof) - its flight fitted to the real
-- fall, landing as the animation does
EDGE_DIVE_HIGH = 3.0
function botEdgeDive(w, C, drop)
  if w.jump or w.climb or w.ko then return false end
  -- (Unreal's: the jump off a cliff and the landing roll for a high one, the running jump and a heavy
  -- landing for a lower one; else the vaults as before)
  local clip
  if drop >= EDGE_DIVE_HIGH then clip = C.diveH or C.vault4 else clip = C.diveL or C.vault1 end
  if not (clip and clip.takeoff and clip.land) then return false end
  if not clip.apex then
    -- (the top of its flight: the hips highest between take-off and landing)
    local a, best = clip.takeoff, -1e9
    for i = clip.takeoff, clip.land do local z = clip.frames[i + 1][3]; if z > best then a, best = i, z end end
    clip.apex = a
  end
  w.jump = { phase = 'push', J = clip, f = max(0, clip.takeoff - 6), t = 0, auto = true, k = 0.8, own = true }
  w.tc, w.stopC, w.landC = nil, nil, nil
  log('I', logTag, string.format('Off the edge (%.1f m drop): %s', drop, (clip == C.diveH and 'the cliff jump and roll') or (clip == C.diveL and 'the running jump') or (clip == C.vault4 and 'the long dive') or 'the spinning vault'))
  return true
end

-- standing idle: variety, sitting, leaning
IDLE_VARY_T = 5.0                        -- standing this long: another idle now and then (s)
IDLE_REST_T = 10.0                       -- this long, a car / wall right behind: sit on it / lean on it (s)
function botIdleRest(C, w, dt, spd, air, bodyYaw, over, hold, sig)
  local inp = walkerInput[w.vid] or {}
  local keys = abs(inp.x or 0) > 0.2 or abs(inp.y or 0) > 0.2 or w.crouch or w.jump
  -- (the pistol out - 34_pistol: no idles, no sitting / leaning - they moved the view, aiming; drawn while
  -- sitting or leaning: up off it as for a key)
  local gunOut = pistolDrawn and w.gun and pistolDrawn(w) or false
  if gunOut then keys = true end
  local rs = w.rest
  local function backDir()
    local h = bodyYaw or w.lagYaw or 0
    return unit(w.L * -sin(h) + w.B * cos(h))                   -- (forward is L sin h - B cos h)
  end
  if rs then
    -- sitting / leaning: any key (or a hit - botHit) and he gets up / off
    rs.t = rs.t + dt
    if keys and not rs.leaving then
      rs.leaving = true
      if rs.kind == 'lean' or not C.sit1 then rs.done = true end
      if rs.kind == 'sit' then
        -- (up off it: the sit down backwards, from its seated end)
        local dn = C.sit1.down or 77
        if rs.clip == C.sit1 then rs.f = min(rs.f, dn) else rs.clip, rs.f = C.sit1, dn end
      end
    end
    local clip = rs.clip
    if rs.leaving and not rs.done then
      rs.f = rs.f - dt * clip.fps * 1.4
      if rs.f <= 8 then rs.done = true end
    elseif not rs.leaving then
      rs.f = rs.f + dt * clip.fps
      if clip == C.sit1 and rs.f >= clip.n - 1 then
        -- (seated: on with the sitting loop - or held there)
        if C.sit2 then rs.clip, rs.f = C.sit2, 0; rs.clip0 = C.sit2 else rs.f = clip.n - 1 end
      elseif clip.loop then rs.f = rs.f % clip.n end
    end
    if rs.done then
      w.rest = nil
      botFreeze(w, false)
      w.stillT, w.idleV = 0, nil
      return nil, hold, sig
    end
    -- the body moved so its back / seat meets the surface (the walker stays put)
    local plane = (rs.clip.backY or 0.2) + (rs.clip.frames[min(rs.clip.n, floor(rs.f) + 1)][2] or 0)
    local want = clampN(rs.d - plane, -0.4, 0.25)
    if rs.leaving then want = want * clampN(rs.f / ((C.sit1 and C.sit1.down) or 77), 0, 1) end
    rs.shift = (rs.shift or 0) + (want - (rs.shift or 0)) * min(1, dt / 0.25)
    w.restOff = rs.back * rs.shift
    over(rs.clip, rs.f, 1)
    return rs.yaw, true, sig .. 'rest' .. (rs.clip and rs.clip.name or '')
  end
  w.restOff = nil
  local still = not air and spd < 0.15 and not keys and not w.tc and not w.stopC and not w.landC and not w.react
    and not w.slide and not w.ko and (w.cf2 or 0) <= 0
  if not still or gunOut then w.stillT, w.idleV = 0, nil; return nil, hold, sig end
  w.stillT = (w.stillT or 0) + dt
  -- (looked at around him twice a second: what's behind, and anything close by)
  w.restLookT = (w.restLookT or 0) - dt
  if w.restLookT <= 0 and w.stillT >= IDLE_VARY_T - 0.5 and climbRayAny and w.refPos then
    w.restLookT = 0.5
    local feet = w.refPos + (w.U or vec3(0, 0, 1)) * (w.groundZ or WALK_GROUND)
    local up = vec3(0, 0, 1)
    local bk = backDir()
    local near = false
    if bk then
      local lf = up:cross(bk)
      for _, d in ipairs({ bk, bk * -1, lf, lf * -1 }) do
        for _, hh in ipairs({ 0.55, 1.2 }) do
          local t = climbRayAny(feet + up * hh, d, 0.75, w.vid)
          if t then near = true end
        end
      end
      local tLo, vLo = climbRayAny(feet + up * 0.55, bk, 0.9, w.vid)
      local tHi = climbRayAny(feet + up * 1.25, bk, 0.9, w.vid)
      local what
      -- (a car - a vehicle no taller than ~1.7 m there: sat on; a wall, or a truck / container side: leaned on)
      local carTop
      if tLo and vLo and climbFloorAt then
        local tp = climbFloorAt(feet + bk * (tLo + 0.15) + up * 2.2, w.vid)
        carTop = tp and (tp - feet.z) or nil
      end
      if tLo and vLo and carTop and carTop < 1.7 and (C.sit1 or C.sit2) then what = 'sit'
      elseif tLo and tHi and abs(tHi - tLo) < 0.25 and C.lean then what = 'lean' end
      w.restNear = { near = near, what = what, d = tLo, back = bk }
    else w.restNear = nil end
  end
  local rn = w.restNear
  -- a while still with something to rest on behind: sit / lean
  if rn and rn.what and w.stillT >= IDLE_REST_T and not w.idleV then
    local clip = (rn.what == 'lean') and C.lean or (C.sit1 or C.sit2)
    local yaw = bodyYaw or w.lagYaw or 0
    w.rest = { kind = rn.what, clip = clip, clip0 = clip, f = 0, t = 0, d = rn.d, back = rn.back, yaw = yaw, shift = 0 }
    botFreeze(w, true)
    log('I', logTag, string.format('Walker %s (%.2f m behind him)', rn.what == 'lean' and 'leaning on a wall' or 'sitting on a car', rn.d))
    return yaw, true, sig .. 'rest' .. clip.name
  end
  -- another idle now and then, if nothing's close by
  local iv = w.idleV
  if not iv and w.stillT >= (w.idleNext or IDLE_VARY_T) and rn and not rn.near then
    local pool = {}
    if C.idle2 then pool[#pool + 1] = C.idle2 end
    if C.idle3 then pool[#pool + 1] = C.idle3 end
    if #pool > 0 then iv = { clip = pool[math.random(#pool)], f = 0 }; w.idleV = iv end
  end
  if iv then
    iv.f = iv.f + dt * iv.clip.fps
    local n = iv.clip.n
    if iv.f >= n - 1 then
      w.idleV = nil
      w.idleNext = w.stillT + 4 + math.random() * 6
    else
      over(iv.clip, iv.f, smooth(clampN(iv.f / 10, 0, 1)) * (1 - smooth(clampN((iv.f - (n - 12)) / 11, 0, 1))))
    end
  end
  return nil, hold, sig
end

-- vehicle side: the walker's player controller (driverArmsSender)
local function walkerCmd(w, cmd)
  local v = w and w.vid and scenetree and scenetree.findObjectById and scenetree.findObjectById(w.vid)
  if v and v.queueLuaCommand then v:queueLuaCommand(cmd) end
end
function botWalkerCmd(w, cmd) walkerCmd(w, cmd) end         -- (for the other parts)
-- running at a wide obstacle (hip high, deeper than a vault - 14_climb's climbDiveAhead): a dive over
-- it, rolling out of the landing. By itself once he's close enough to leave the ground (anyKey: the
-- jump key - from wherever he is)
BOT_DIVE_AUTO = true
-- sprinting and looking up (DIVE_LOOK_UP): the dive takes what's ahead
-- the dive's start: the sample's running / sprinting jump (its take-off off the foot he's on), the
-- dive's own flight coming in over it once he's off the ground (DIVE_JUMP_BLEND s)
DIVE_JUMP_START = true
DIVE_JUMP_BLEND = 0.35
DIVE_RAG_MIN_T = 0.3                     -- a dive over a big drop: the ragdoll takes over after this long of the dive (s)
DIVE_FLIGHT_TO_GROUND = true             -- the dive's way down timed by how long till he reaches the ground (not by his speed down)
DIVE_JUMP_LEAD = 9                       -- the take-off this many frames on (both clips started so far back)
function botDiveJumpStart(w)
  local jw = w.jump
  if not (DIVE_JUMP_START and jw and jw.J and jmpPickStart) then return end
  local okS, c, f = pcall(jmpPickStart, w)
  if not (okS and c and c.takeoff) then return end
  jw.f = max(0, (jw.J.takeoff or 12) - DIVE_JUMP_LEAD)
  jw.ds = { clip = c, f = max(0, c.takeoff - DIVE_JUMP_LEAD) }
end
DIVE_ON_JUMP_ONLY = true                 -- the dive only when jump is pressed (sprinting, looking up) - then always, nothing else first; false: by itself too
DIVE_FLAT = true                         -- sprinting and looking up: a dive even with nothing to dive over (flat ground)
DIVE_FLAT_WAIT = 2.5                     -- ... unless something's this far ahead (m, + half a second's run): the dive over it waited for
DIVE_REARM_LOOK = true                   -- ... once per look up (look back down below the angle for the next one; jump still dives again)
BOT_DIVE_LOOK_ONLY = true                -- the dive only when sprinting and looking up (false: also by itself over a wide one / with jump)
function botDiveLookUp(w, spd)
  spd = spd or (w.v and w.v:length() or 0)
  return DIVE_LOOK_UP and (w.camPitch or 0) >= rad(DIVE_LOOK_UP) and (w.clock or 0) - (w.camT or -1) < 0.5
    and (walkerTier and walkerTier[w.vid] or 0) >= 2 and spd >= (DIVE_LOOK_SPEED or 3) and true or false
end
function botDiveTry(w, anyKey)
  if not (climbDiveAhead and jmpPickDive) or w.inAir or w.jump or w.climb or w.ko or w.rag or w.slide then return false end
  -- (the dive: only with the jump key - sprinting and looking up; never by itself)
  if DIVE_ON_JUMP_ONLY and not anyKey then return false end
  local spd = w.v and w.v:length() or 0
  if spd < 2.4 then return false end
  if not anyKey then
    if not BOT_DIVE_AUTO then return false end
    local inp = walkerInput[w.vid] or {}
    if (inp.y or 0) < 0.5 then return false end
  end
  -- (sprinting and looking up - DIVE_LOOK_UP deg or more: a dive over anything hip high ahead,
  -- narrow or wide, a drop beyond it or not; or off an edge he's running off)
  local lookUp = botDiveLookUp(w, spd)
  if lookUp and climbDiveLookAhead then
    local okL, VL = pcall(climbDiveLookAhead, w)
    if okL and VL then
      w.divePending = w.clock or 0
      if not anyKey and VL.d > spd * 0.3 + 0.6 then return false end
      local jc, jf = jmpPickDive(w)
      if not jc then return false end
      w.jump = { phase = 'push', J = jc, f = jf, t = 0, auto = true, k = 1, gasp = true, roll = true,
                 dive = { h = VL.top - VL.floor, need = VL.d + min(VL.depth, 2.5) + 0.8 } }
      botDiveJumpStart(w)
      if not anyKey then w.diveArmed = false end
      log('I', logTag, string.format('Dive (looking up): over it - %.2f m high, %.2f m across', VL.top - VL.floor, VL.depth))
      return true
    end
    local okE, E = pcall(climbEdgeAhead, w)
    if okE and E and E.top - E.floor >= 1.0 then
      w.divePending = w.clock or 0
      if not anyKey and E.d > 0.35 + spd * 0.06 then return false end
      local jc, jf = jmpPickDive(w)
      if not jc then return false end
      w.jump = { phase = 'push', J = jc, f = jf, t = 0, auto = true, k = 1, gasp = true, roll = true,
                 dive = { h = 0.3, need = 0 } }
      botDiveJumpStart(w)
      if not anyKey then w.diveArmed = false end
      log('I', logTag, string.format('Dive (looking up): off the edge - %.1f m down', E.top - E.floor))
      return true
    end
  end
  -- (nothing ahead to dive over, no edge coming: a dive all the same - on flat ground, rolling out of it)
  if lookUp and DIVE_FLAT and not (not anyKey and DIVE_REARM_LOOK and w.diveArmed == false) then
    -- (by itself, with something coming up ahead that the dive over it wants, closer: waited for -
    -- two rays along the run, knee and hip high)
    if not anyKey and w.vWorld and w.refPos then
      local vh = vec3(w.vWorld.x, w.vWorld.y, 0)
      local hl = vh:length()
      if hl > 0.5 then
        local d = vh * (1 / hl)
        local feet = w.refPos + vec3(0, 0, w.groundZ or -0.66)
        local len = DIVE_FLAT_WAIT + spd * 0.5
        for _, hgt in ipairs({ 0.5, 0.9 }) do
          local okR, t = pcall(castRayStatic, feet + vec3(0, 0, hgt), d, len)
          if okR and type(t) == 'number' and t < len - 1e-3 then return false end
        end
      end
    end
    local jc, jf = jmpPickDive(w)
    if jc then
      w.divePending = w.clock or 0
      w.jump = { phase = 'push', J = jc, f = jf, t = 0, auto = true, k = 1, gasp = true, roll = true,
                 dive = { h = 0.3, need = 0 } }
      botDiveJumpStart(w)
      if not anyKey then w.diveArmed = false end
      log('I', logTag, string.format('Dive (looking up): on open ground, %s', anyKey and 'jump pressed' or 'by itself'))
      return true
    end
  end
  -- (only by looking up: no dive of its own over a wide one, nor with the jump key - BOT_DIVE_LOOK_ONLY)
  if BOT_DIVE_LOOK_ONLY then return false end
  local okD, V = pcall(climbDiveAhead, w)
  if not (okD and V) then return false end
  -- (a dive coming: nothing else - the auto wall climb, a mantle - takes the obstacle meanwhile)
  w.divePending = w.clock or 0
  -- (by itself: when the take-off is due - about a stride and a bit from its face)
  if not anyKey and V.d > spd * 0.3 + 0.6 then return false end
  local jc, jf = jmpPickDive(w)
  if not jc then return false end
  w.jump = { phase = 'push', J = jc, f = jf, t = 0, auto = true, k = 1, gasp = true, roll = true,
             dive = { h = V.top - V.floor, need = V.d + V.depth + 0.8 } }
  return true
end
-- the slide mode on the vehicle side (on: with the slope ahead, deg, + uphill)
function botSlideCmd(w, on, slope, hold)
  walkerCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.setSlide then s.setSlide(%s, %.1f, %s) end', on and 'true' or 'false', slope or 0, hold and 'true' or 'false'))
end
-- the ground's slope the way he's moving (deg, + uphill; the sample's SlopeAngle from the floor's normal)
function botSlideSlope(w)
  local p, v = w.lastFootP or w.refPos, w.vWorld
  if not (p and v) then return 0 end
  local hl = sqrt(v.x * v.x + v.y * v.y)
  if hl < 0.2 then return 0 end
  local d = vec3(v.x / hl, v.y / hl, 0)
  local function gz(o)
    local okR, t = pcall(castRayStatic, o, vec3(0, 0, -1), 2.0)
    if okR and type(t) == 'number' and t < 1.999 then return o.z - t end
    return nil
  end
  local up = vec3(0, 0, 0.8)
  local a, b = gz(p - d * 0.4 + up), gz(p + d * 0.4 + up)
  if not (a and b) then return 0 end
  return math.deg(atan2(b - a, 0.8))
end
function botFreeze(w, on, forT)
  walkerCmd(w, 'local p = controller and controller.getControllerSafe("playerController"); if p and p.setFreeze then p.setFreeze(' .. (on and 1 or 0) .. ') end')
  if on and forT then w.unfreezeAt = (w.clock or 0) + forT end
end
-- the step cycle (0..1, as w.phase) of a loop clip whose legs best match clip frame f (mirrored:
-- left and right swapped)
function botMatchPhase(C, clip, f, mir, loop)
  local B = botData()
  if not (B and loop and loop.frames and clip and clip.frames) then return nil end
  local legs = { 'LeftUpLeg', 'LeftLeg', 'RightUpLeg', 'RightLeg' }
  local a = clip.frames[min(clip.n, max(1, floor(f) + 1))]
  local best, bj = 1e9, nil
  for j = 1, loop.n do
    local b = loop.frames[j]
    local e = 0
    for _, nm in ipairs(legs) do
      local bi = B.idx[nm]
      if bi then
        local src = mir and B.mirror[bi] or bi
        local o1, o2 = 3 + (src - 1) * 4, 3 + (bi - 1) * 4
        local w1, x1, y1, z1 = a[o1 + 1], a[o1 + 2], a[o1 + 3], a[o1 + 4]
        if mir then y1, z1 = -y1, -z1 end
        local d = abs(w1 * b[o2 + 1] + x1 * b[o2 + 2] + y1 * b[o2 + 3] + z1 * b[o2 + 4])
        e = e + (1 - d)
      end
    end
    if e < best then best, bj = e, j end
  end
  if not bj then return nil end
  return ((bj - 1) / loop.n - (loop.strikeL or 0)) % 1
end
-- the walker's speed scaled (0..1 of the keys: driverArmsSender), sent when it changes
function botWalkDamp(w, k)
  if abs(k - (w.dampSent or 1)) < 0.04 and not (k == 1 and (w.dampSent or 1) ~= 1) then return end
  w.dampSent = k
  walkerCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.setWalkDamp then s.setWalkDamp(%.2f) end', k))
end
-- the jump's upward speed when the mod gives it itself (the game's own jump measures ~4.8 m/s)
BOT_JUMP_VZ = 4.7
-- the walker's speed scaled down (its whole motion: on the ground, along it)
function botScaleSpeed(w, k)
  pcall(function()
    local v = scenetree.findObjectById(w.vid)
    if k ~= k then return end
    v:applyClusterVelocityScaleAdd(v:getRefNodeId(), clampN(k, 0, 1), 0, 0, 0)
  end)
end
function botJumpImpulse(w, k)
  -- standing on a vehicle / prop (a container, a car roof): the game's jump only goes when the
  -- ball touches the ground, which it doesn't report there - so the jump is given here, the same
  -- speed up, keeping the speed along (a running jump stays one)
  if w.onThing and walkerContact[w.vid] ~= true then
    local okJ = pcall(function()
      local v = scenetree.findObjectById(w.vid)
      v:applyClusterVelocityScaleAdd(v:getRefNodeId(), 1, 0, 0, BOT_JUMP_VZ)
    end)
    if okJ then return end
  end
  walkerCmd(w, string.format('local s = extensions.driverArmsSender; if s and s.doJump then s.doJump(%.3f) end', k))
end

-- jump key (the game's: a short crouch first; ours: hold to charge, let go to jump)
function botJumpKey(vid, down, auto)
  local w = walkers[vid]
  if not w then return false end
  if down then
    -- ragdolled: jump gets him up (the sample's: jump, on the ground)
    if w.rag then if not w.dead then w.rag.wantUp = true end; climbCancelGameJump(w); return true end   -- (down - 35_health: only a reset gets him up)
    if w.climb then w.climb.jumpKey = true; climbCancelGameJump(w); return true end
    -- the camera dive (25_sdive): down - up again; the second press soon after a plain jump - the dive
    if sdiveKey and sdiveKey(w) then climbCancelGameJump(w); return true end
    if not auto then w.jumpHeld = true end
    -- sprinting and looking up: jump is the dive - first, whatever's ahead or not (nothing else gets it)
    if botDiveTry and botDiveLookUp and botDiveLookUp(w) and botDiveTry(w, true) then return true end
    -- the sample's way (17_trav): a traversal; none - crouched / sliding: up instead of a jump
    local gaspLedge = false
    if travTry and travCanDo and travCanDo(w) then
      local okT, started, res = pcall(travTry, w, botClips(), 'press')
      if okT and started then climbCancelGameJump(w); return true end
      if not okT then log('W', logTag, 'Traversal: ' .. tostring(started)) end
      -- (a ledge the sample's traversal covers - up to 2.75 m - that it can't do: a jump, not the old climbs)
      gaspLedge = okT and type(res) == 'table' and res.hasFront and (res.height or 9) <= 2.75
    end
    -- (running at a wide one - hip high, deeper than a vault: a dive over it, rolling out of the landing)
    if botDiveTry and botDiveTry(w, true) then return true end
    if w.slide or (w.crouch and not w.inAir and not w.jump) then
      if travStandUp then travStandUp(w) end
      climbCancelGameJump(w)
      return true
    end
    if not gaspLedge then
      if climbWallRunTry and climbWallRunTry(w, botClips()) then return true end
      if climbTry and climbTry(w, botClips()) then return true end
    end
    if (w.jump and w.jump.phase == 'air') or w.inAir then
      -- in the air: grab the ledge he's looking at, as soon as it's within reach (on till he lands)
      w.aimGrab = { t = 0 }
      climbCancelGameJump(w)
      local okG, grabbed = false, false
      if climbTry then okG, grabbed = pcall(climbTry, w, botClips(), true) end
      -- (no ledge to grab: a wall alongside - another wall run, back to back)
      if not (okG and grabbed) and climbWallRunTry then
        pcall(climbWallRunTry, w, botClips(), { air = true, maxAng = 55, maxDist = 1.3, minSpd = 2.0 })
      end
      return true
    end
    if w.jump or w.ko or (w.air or 0) > 0 then return true end
    if sdiveTap then sdiveTap(w) end                              -- (a plain jump: a second press soon makes it the camera dive)
    -- running: the running jump, straight off (no crouch first)
    local C = botClips()
    local sp_ = w.v and w.v:length() or 0
    if C and C.bjump and sp_ > 0.6 and abs(w.dirA or 0) > rad(120) then
      -- going backwards: Jump Backward
      w.jump = { phase = 'push', J = C.bjump, f = max(0, C.bjump.takeoff - 4), t = 0, auto = true, k = 1 }
      return true
    end
    -- the sample's jump: the start that fits his speed and feet, launched at once
    if jmpPickStart then
      local jc, jf = jmpPickStart(w)
      if jc then w.jump = { phase = 'push', J = jc, f = jf, t = 0, auto = true, k = 1, gasp = true }; return true end
    end
    if C and C.rjump and max(sp_, w.spdPeak or 0) > 2.4 then
      w.jump = { phase = 'push', J = C.rjump, f = C.rjump.takeoff - 8, t = 0, auto = true, k = 1 }
      return true
    end
    w.jump = { phase = 'charge', f = 0, t = 0, auto = auto, k = 1 }
  else
    w.jumpHeld = nil
    local jw = w.jump
    if jw and jw.phase == 'charge' and not jw.auto then
      jw.k = 1 + 1.4 * clampN((jw.t - 0.2) / 0.9, 0, 1)            -- held longer: a bigger jump (up to ~2.4x)
      jw.phase = 'push'
    end
  end
  return true
end
function M.onWalkerJumpKey(vid)
  -- (another player's walker here: BeamMP plays his keys into it - his jump is his game's, not one to add here)
  if mpRemote and mpRemote(vid) then return end
  if not botJumpKey(vid, true, true) then botJumpImpulse({ vid = vid }, 1) end
end
function M.walkerJump(down, player)
  local p = tonumber(player) or 0
  local okV, v = pcall(darsPlayerVeh, p)
  if not (okV and v) then return end
  local vid = v:getId()
  if not walkers[vid] then return end
  botJumpKey(vid, down == true or down == 1, false)
end

-- Unreal-style movement's own keys (input actions): run while held, walk on / off
local function walkerSenderCmd(cmd, player)
  local p = tonumber(player) or 0
  local okV, v = pcall(darsPlayerVeh, p)
  if not (okV and v) or not walkers[v:getId()] then return end
  v:queueLuaCommand('local s = extensions.driverArmsSender; if s then ' .. cmd .. ' end')
end
function M.walkerSprint(down, player) walkerSenderCmd(string.format('if s.setSprint then s.setSprint(%s) end', tostring(down == true or down == 1)), player) end
function M.walkerWalkToggle(player) walkerSenderCmd('if s.toggleWalk then s.toggleWalk() end', player) end
-- crouch on foot (held) - running, a slide - a key of its own (the game's own crouch is Shift + C
-- often clashing: with the run key held that's the free camera)
-- tapped: crouch toggled (crouched till tapped again); pressed running / sprinting: a slide for as long
-- as it's held, standing again when let go (WALK_CROUCH_TOGGLE false: crouched only while held, as before)
WALK_CROUCH_TOGGLE = true
local crouchKeyHold = {}
function M.walkerCrouchKey(down, player)
  local p = tonumber(player) or 0
  local on = down == true or down == 1
  local function send(c) walkerSenderCmd(string.format('local s = extensions.driverArmsSender; if s and s.modCrouch then s.modCrouch(%d) end', c and -1 or 1), p) end
  if not WALK_CROUCH_TOGGLE then send(on); return end
  local okV, v = pcall(darsPlayerVeh, p)
  local vid = okV and v and v:getId() or nil
  local w = vid and walkers[vid]
  -- (a tap - let go within WALK_CROUCH_TAP_T: crouched / up again; held longer: crouched - sliding if he's
  -- going fast - for as long as it's held, up again when let go)
  if on then
    if w then w.ckDown, w.ckHeld, w.ckFast = w.clock or 0, false, nil end
    crouchKeyHold[vid or ('p' .. tostring(p))] = { send = send }
    if not w then send(not (vid and walkerCrouch[vid] == true)) end
    -- (pressed going fast, on the ground: the slide at once - not after the tap's wait: crouching then
    -- slowed him under the slide's speed before it could start. Held, it lasts; let go, it ends)
    local hv = w and w.vWorld
    local hs = hv and sqrt(hv.x * hv.x + hv.y * hv.y) or 0
    if w and hs > BOT_SLIDE_KEY_V and not w.inAir and not w.climb and not w.rag and not w.ko then
      w.ckHeld, w.ckFast = true, true
      w.crouchKeyHeld, w.crouchKeyT, w.slideUsed = true, w.clock or 0, nil
      send(true)
    end
  else
    local h = crouchKeyHold[vid or ('p' .. tostring(p))]
    crouchKeyHold[vid or ('p' .. tostring(p))] = nil
    if w and w.ckFast and (w.clock or 0) - (w.ckDown or -9) < WALK_CROUCH_TAP_T then
      -- (a quick tap going fast: the slide ends; crouched on, as a tap does)
      w.ckHeld, w.ckDown, w.crouchKeyHeld, w.slideUsed, w.ckFast = false, nil, nil, nil, nil
    elseif w and w.ckHeld then
      w.ckHeld, w.ckDown, w.crouchKeyHeld, w.slideUsed, w.ckFast = false, nil, nil, nil, nil
      send(false)                                                    -- (let go of the hold / slide: up)
    elseif w and w.ckDown then
      w.ckDown = nil
      send(not (walkerCrouch[vid] == true))                          -- (a tap: crouched / up again)
    end
  end
end
-- every frame: the crouch key held past a tap - crouched (and sliding, going fast) while it's held
function botCrouchKeyTick(w)
  if not (w and w.ckDown and not w.ckHeld) then return end
  if (w.clock or 0) - w.ckDown < WALK_CROUCH_TAP_T then return end
  local h = crouchKeyHold[w.vid]
  if not h then w.ckDown = nil; return end
  w.ckHeld = true
  w.crouchKeyHeld, w.crouchKeyT, w.slideUsed = true, w.clock or 0, nil
  if walkerCrouch[w.vid] ~= true then h.send(true) end
end
-- the rotation mode: strafe on / off (toggle), aiming (held: strafing, the aim offset on)
local function playerWalker(player)
  local okV, v = pcall(darsPlayerVeh, tonumber(player) or 0)
  if not (okV and v) then return nil end
  return walkers[v:getId()] and v:getId() or nil
end
function M.walkerStrafeToggle(player)
  local vid = playerWalker(player)
  if not vid then return end
  local cur = walkerStrafe[vid]
  if cur == nil then cur = WALK_STRAFE_DEFAULT end
  walkerStrafe[vid] = not cur
  log('I', logTag, 'Walker: ' .. (walkerStrafe[vid] and 'strafing (facing the camera)' or 'facing the way he goes'))
end
function M.walkerAim(down, player)
  local vid = playerWalker(player)
  if not vid then return end
  walkerAim[vid] = (down == true or down == 1) or nil
end

-- run tiers (shift): the walker side reports the tier it switched to
walkerTier = {}             -- vid -> 0 walk / 1 jog / 2 run (the speed key)
function M.onWalkerTier(vid, tier)
  -- (another player's walker here: BeamMP plays his speed key into it - his walk / jog / run, not yours to be told)
  if mpRemote and mpRemote(vid) then return end
  local prev = walkerTier[vid]
  walkerTier[vid] = tonumber(tier) or 0
  -- (Unreal-style movement: running while the key's held needs no message - only the walk toggle)
  if moveModelOn and moveModelOn() and (walkerTier[vid] == 2 or prev == 2) then return end
  local names = { [0] = 'Walk', 'Jog', 'Run' }
  pcall(function() guihooks.trigger('Message', { ttl = 1.5, category = 'driverArmsWalkTier', icon = 'directions_run', msg = names[tonumber(tier) or 0] or '' }) end)
end

-- hit (a car, a wall at speed): knocked over the way he was pushed
-- the reaction clips: the frames to play (the hit .. settled again)
REACT_RANGE = { flinchF = { 0, 60 }, flinchB = { 14, 100 }, stagF = { 0, 41 }, stagB = { 0, 50 } }
-- a vehicle right against him (its box within ~0.7 m of his body) - when the game's collision list
-- doesn't say (it can lag, or miss it after the walker's been a ghost climbing a vehicle)
-- a vehicle's box where it is NOW (centre, unit axes, half extents) - the engine's live one when
-- it has it (the 'spawn' box can lag behind a moving car), else the spawn box
function vehBoxNow(id, v)
  local okB, c, ax, ex = pcall(function()
    if be and be.getObjectOOBBCenterXYZ and (not be.getObjectOOBBIsInitialized or be:getObjectOOBBIsInitialized(id)) then
      local c_ = vec3(be:getObjectOOBBCenterXYZ(id))
      local ax_, ex_ = {}, {}
      for k = 0, 2 do
        local h = vec3(be:getObjectOOBBHalfAxisXYZ(id, k))
        local l = h:length()
        ax_[k + 1], ex_[k + 1] = (l > 1e-6) and h * (1 / l) or vec3(k == 0 and 1 or 0, k == 1 and 1 or 0, k == 2 and 1 or 0), l
      end
      return c_, ax_, ex_
    end
    local bb = (v or scenetree.findObjectById(id)):getSpawnWorldOOBB()
    local e = vec3(bb:getHalfExtents())
    return vec3(bb:getCenter()), { vec3(bb:getAxis(0)), vec3(bb:getAxis(1)), (vec3(bb:getAxis(2))) }, { e.x, e.y, e.z }
  end)
  if okB then return c, ax, ex end
  return nil
end

-- the same as an object like the game's OOBB (getCenter / getHalfExtents / getAxis / isContained),
-- but where the vehicle is now
function vehOOBB(v)
  local id = v:getId()
  local c, axs, ex = vehBoxNow(id, v)
  if not c then return v:getSpawnWorldOOBB() end
  return {
    getCenter = function() return c end,
    getHalfExtents = function() return vec3(ex[1], ex[2], ex[3]) end,
    getAxis = function(_, i) return axs[i + 1] end,
    isContained = function(_, p)
      local d = p - c
      return abs(d:dot(axs[1])) <= ex[1] and abs(d:dot(axs[2])) <= ex[2] and abs(d:dot(axs[3])) <= ex[3]
    end,
  }
end

local function botVehicleAgainst(w, vid)
  local best
  pcall(function()
    local P = w.refPos + (w.U or vec3(0, 0, 1)) * 0.3
    for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
      local id = v:getId()
      local c, axs, ex = nil, nil, nil
      if id ~= vid then c, axs, ex = vehBoxNow(id, v) end
      if c then
        local d2 = 0
        for i = 1, 3 do
          local q = abs((P - c):dot(axs[i])) - ex[i]
          if q > 0 then d2 = d2 + q * q end
        end
        if d2 < 1.0 * 1.0 and (not best or d2 < best.d2) then best = { d2 = d2, id = id } end
      end
    end
  end)
  local o = best and map and map.objects and map.objects[best.id] or nil
  -- (only one that's moving - running into a parked car / container isn't being hit by it)
  if o and o.vel and vec3(o.vel.x, o.vel.y, 0):length() < 0.5 then o = nil end
  return o
end
function botHit(vid, ax, ay, az, kx, ky)
  local w = walkers[vid]
  if not (w and w.L and w.bot) then return end
  local a = vec3(ax, ay, 0)
  local ah = a:length()
  if ah < 18 then return end
  local function why(r)
    if (w.clock or 0) - (w.hitLogT or -9) > 1.0 then
      w.hitLogT = w.clock or 0
      log('I', logTag, string.format('Walker jolted %.0f m/s2 - no reaction: %s', ah, r))
    end
  end
  if w.ko or w.rag then return why('already down') end
  if w.climb then return why('climbing') end
  if w.rest then w.rest = nil; botFreeze(w, false) end               -- (sitting / leaning: up he gets with it)
  local C = botClips()
  if not C then return end
  -- only a real hit: touching another vehicle (his own hard stops / sharp turns jolt too); the
  -- push is the way that vehicle was going against him
  local other
  pcall(function()
    local objs = map and map.objects or {}
    local me = objs[vid]
    for id, c in pairs(me and me.objectCollisions or {}) do
      if id ~= vid and c and c ~= 0 and objs[id] then other = objs[id]; break end
    end
    -- (the game lists a touch in the OTHER vehicle's collisions too - as its traffic code reads them)
    if not other then
      for id, o in pairs(objs) do
        local cc = id ~= vid and o.objectCollisions and o.objectCollisions[vid]
        if cc and cc ~= 0 then other = o; break end
      end
    end
  end)
  if not other then other = botVehicleAgainst(w, vid) end
  if not other then return why('no vehicle touching him') end
  return botHitBy(w, C, other, a, ah)
end
-- the hit reaction as an animation (no ragdoll): a flinch or a stagger - dir the way he's pushed in his body's
-- frame (x left, y back), hard how hard (m/s). Cars (botHitBy) and bullets (35_health) both
function botReactPlay(w, C, dir, kind, hard)
  local rc = { kind = kind, dir = dir, t = 0, amp = kind == 'flinch' and rad(9 + 3 * hard) or rad(16 + 2 * hard), arms = kind == 'stagger' and 1 or 0.3 }
  -- the clip for a hit from the front (pushed back) / behind; the more from the side, the less
  -- of it (and the more of the bend)
  local fore = abs(dir.y) / max(1e-3, abs(dir.x) + abs(dir.y))
  local cw = smooth(clampN((fore - 0.35) / 0.3, 0, 1))
  local nm = (kind == 'flinch' and 'flinch' or 'stag') .. (dir.y > 0 and 'F' or 'B')
  local clip, rng = C and C[nm], REACT_RANGE[nm]
  if clip and rng and cw > 0 then
    rc.clip, rc.clipW, rc.f, rc.fEnd = clip, cw, rng[1], min(clip.n - 1, rng[2])
    rc.amp, rc.arms = rc.amp * (1 - 0.85 * cw), rc.arms * (1 - cw)
  end
  w.react = rc
  if kind == 'stagger' then botFreeze(w, true, rc.clip and max(0.7, (rc.fEnd - rc.f) / rc.clip.fps * 0.75) or 0.7) end
  log('I', logTag, string.format('Walker %s (%.1f m/s)', kind, hard))
end
-- (a push, world, into his body's frame: x left, y back)
function botPushLocal(w, push)
  local px, py = push:dot(w.L), push:dot(w.B)
  local by = -(w.lagYaw or 0)
  px, py = px * cos(by) - py * sin(by), px * sin(by) + py * cos(by)
  local dl = sqrt(px * px + py * py)
  return dl > 1e-3 and vec3(px / dl, py / dl, 0) or vec3(0, 1, 0)
end
-- hit by that vehicle (map.objects entry): how hard decides a flinch, a stagger or knocked over
function botHitBy(w, C, other, a, ah)
  local push, relSpeed = a, 0
  pcall(function()
    local rel = vec3(other.vel.x, other.vel.y, 0) - vec3(w.vWorld.x, w.vWorld.y, 0)
    relSpeed = rel:length()
    if relSpeed > 1.5 then push = rel end
  end)
  local px, py = push:dot(w.L), push:dot(w.B)                    -- pushed toward (walker frame: x left, y back)
  local by = -(w.lagYaw or 0)                                    -- into his body's frame
  px, py = px * cos(by) - py * sin(by), px * sin(by) + py * cos(by)
  -- how hard: a nudge flinches, a shove staggers (catch-steps, arms out - falls if he can't
  -- catch himself), a real hit knocks him over
  local hard = max(relSpeed, ah / 9)
  if hard < 5.5 and ah < 45 then
    local dl = sqrt(px * px + py * py)
    local dir = dl > 1e-3 and vec3(px / dl, py / dl, 0) or vec3(0, 1, 0)
    local kind = hard < 2.5 and 'flinch' or 'stagger'
    -- (a slow car creeping into him: hands on it, pushed back with it - the physics body)
    local carSp = 0
    pcall(function() carSp = vec3(other.vel.x, other.vel.y, 0):length() end)
    if physCarPush and cfg and cfg.ragCarPush ~= false and PHYS_PUSH_V and carSp >= PHYS_PUSH_V[1] and carSp <= PHYS_PUSH_V[2] then
      local okP, took = pcall(physCarPush, w, other)
      if okP and took then return end
    end
    -- (the physics body: a stagger is its body catching its balance)
    if kind == 'stagger' and mjStagger then
      local okS, took = pcall(mjStagger, w, push, hard)
      if okS and took then return end
    end
    botReactPlay(w, C, dir, kind, hard)
    return
  end
  -- (a car hit: the ragdoll takes it from the car's real shape and speed - see ragdollStart)
  w.hitByVeh = other and other.id and { id = other.id, vel = vec3(other.vel.x, other.vel.y, other.vel.z or 0) } or nil
  botKnockDown(w, C, px, py, ah, push)
  w.hitByVeh = nil
end
-- up from where the ragdoll came to rest: the getting-up animation for how he's lying, turned to
-- line up with his body (headA: which way his head points, walker frame)
-- which get-up, by what he's doing: hurt - slowly; crouch held - into a crouch; a direction held - walking
-- off, with sprint - running off; else standing up - and the one that starts most like he's lying
GU_PREFER_SLACK = 0.6                    -- the get-up he was settled toward kept unless another now matches this much better
function botGetUpChoose(w, Pts, rolling)
  local C, B = botClips(), botData()
  if not (C and B and Pts) then return nil end
  local inp = walkerInput and walkerInput[w.vid] or {}
  local keys = math.abs(inp.x or 0) + math.abs(inp.y or 0) > 0.2
  local kind = 'stand'
  if (w.limpPending and (w.limpPending.k or 0) >= GU_HURT_K) then kind = 'hurt'
  elseif walkerCrouch and walkerCrouch[w.vid] == true then kind = 'crouch'
  elseif keys then kind = ((walkerTier and walkerTier[w.vid] or 1) >= 2) and 'run' or 'walk' end
  local okM, m = pcall(botGetUpMatch, B, C, Pts, rolling, kind)
  if not okM then log('W', logTag, 'Get-up match: ' .. tostring(m)); return nil end
  -- (lying unlike any get-up's start - curled up, holding a leg: only their lying-down frames, never one
  -- already half up; he's then settled whole - rolled flat - on to that start)
  if m and m.cost > GU_POOR_MATCH and not rolling then
    local okL, mL = pcall(botGetUpMatch, B, C, Pts, rolling, kind, GU_LYING_SEARCH)
    if okL and mL then mL.poor = true; m = mL end
  end
  -- (settled toward one get-up's start: that one - not chosen afresh, which swapped it for another that
  -- matched worse once he got there - unless he's plainly lying some other way by now)
  local pf = w.guPrefer
  w.guPrefer = nil
  if pf and pf.clip and C[pf.clip] and m and not rolling then
    local okP, mP = pcall(botGetUpMatch, B, C, Pts, rolling, kind, nil, { clip = C[pf.clip], mir = pf.mir })
    if okP and mP then
      if mP.cost <= m.cost + GU_PREFER_SLACK then
        if mP.cost > GU_POOR_MATCH then mP.poor = true end
        log('I', logTag, string.format('Walker ragdoll: getting up with the one he was settled toward - %s (pose match %.2f; the best now %s %.2f)', pf.clip, mP.cost, m.up.name or '?', m.cost))
        m = mP
      else
        log('I', logTag, string.format('Walker ragdoll: lying differently from the settle - %s matches %.2f, %s %.2f: that one', pf.clip, mP.cost, m.up.name or '?', m.cost))
      end
    end
  end
  return m, kind
end
RAG_SKIN_LIFT = true                     -- the ragdoll's drawn body lifted out of the ground where the mesh is into it
RAG_SKIN_LIFT_MAX = 0.12                 -- ... by at most this (m)
RAG_SKIN_LIFT_UP, RAG_SKIN_LIFT_DOWN = 0.06, 0.3   -- ... eased up / back down over about this long (s)
function botRagSkinLift(w, B, Hr, Qr, dt)
  local rg = w.rag
  if not (rg and rg.pts and rg.idx) then return 0 end
  local base = w.refPos
  if RAG_POSE_FROM_CMD and rg.cmd and (rg.cmd - w.refPos):length() < 2 then base = rg.cmd end
  local up = w.U or vec3(0, 0, 1)
  local pen = 0
  for _, pr in ipairs(B.probes) do
    local P = rg.pts[rg.idx[pr.name] or 0]
    if P and P.floor and P.floor > -1e8 then
      -- (the ground under this part, walker-local - its height where the part is)
      local gz = (P.floor - base.z) / max(0.5, up.z)
      local h, q = Hr[pr.bi], Qr[pr.bi]
      if h and q then
        for _, o in ipairs(pr.pts) do
          local v = qrot(q[1], q[2], q[3], q[4], o)
          local d = gz - (h.z + v.z)
          if d > pen then pen = d end
        end
      end
    end
  end
  pen = min(pen, RAG_SKIN_LIFT_MAX)
  local cur = rg.skinLift or 0
  local tau = (pen > cur) and RAG_SKIN_LIFT_UP or RAG_SKIN_LIFT_DOWN
  cur = cur + (pen - cur) * min(1, dt / tau)
  rg.skinLift = cur
  return cur
end
function botRagGetUp(w, faceUp, headA, Pts, rollDir)
  local C = botClips()
  local B = botData()
  if not (C and B) then botFreeze(w, false); return end
  local m, kind = botGetUpChoose(w, Pts, rollDir ~= nil)
  local okM = m ~= nil
  if okM and m then
    -- (its facing: the match's, less the body turn the pose is drawn with on top - lagYaw; the ragdoll's
    -- pose was drawn in the walker's own facing. Missing that swung his whole body round as he got up)
    w.ko = { phase = 'up', up = m.up, f = m.f, mir = m.mir, upYaw = wrapPi(m.yaw - (w.lagYaw or 0)), t = 0, fromRag = true, kind = kind }
    -- (a poor match - lying unlike any get-up's start: blended in over longer)
    if m.cost > GU_POOR then w.ko.blend = 0.7 + min(GU_POOR_MAX, (m.cost - GU_POOR) * 0.6) end
    -- (walking / running off: handed over to the walking as his feet start to go)
    if (kind == 'walk' or kind == 'run') and m.up.rootV then
      for i = floor(m.f) + 1, m.up.n do
        local rv_ = m.up.rootV[i]
        if rv_ and math.sqrt(rv_[1] * rv_[1] + rv_[2] * rv_[2]) > 1.0 then w.ko.fadeAt, w.ko.fadeLen = i - 1, 8; break end
      end
    end
    -- (a rolling get-up carries him on the way he was rolling: its own root motion)
    if rollDir and m.up.rootV then w.ko.rollDir = rollDir end
    log('I', logTag, string.format('Walker ragdoll: getting up (%s) - %s from frame %d%s (pose match %.2f%s)', kind, m.up.name or '?', m.f, m.mir and ', mirrored' or '', m.cost, w.ko.blend and string.format(', poor: blended over %.1f s', w.ko.blend) or ''))
    return
  end
  local up = faceUp and (C.upB or C.upF) or (C.upF or C.upB)
  if not up then botFreeze(w, false); return end
  local f0 = (up == C.upF) and 40 or 4
  local _, upA = botLieInfo(B, up, f0, false)
  w.ko = { phase = 'up', up = up, f = f0, upYaw = wrapPi(headA - upA - (w.lagYaw or 0)), t = 0, fromRag = true }
end
-- knocked over: the fall the way he was pushed (px, py: body frame, x left, y back)
-- a moving vehicle INTO his body (not just his walking ball): a hit, whatever the jolt says. A car
-- can roll the walker's ball along without a sharp jolt - he'd just be pushed into walking - so
-- every frame the body (shins, hips, chest) is checked against the moving vehicles' boxes
BOT_PROX_MARGIN = 0.12                   -- this close to a vehicle's box counts as touching (m)
BOT_PROX_SPEED = 1.5                     -- coming at him at least this fast (m/s, against him)
-- FLINCH: a car whose path sweeps through him in the next moment - he flinches with his top half
-- (hands up in front of his face, chest leaning and turning away from it, head turned away, chin down),
-- his legs carrying on walking / running / standing as they were. It hits him: knocked over as ever.
BOT_FLINCH = true
BOT_FLINCH_T = 0.45                      -- the car this soon on him (s) ...
BOT_FLINCH_V = 4.0                       -- ... and moving at least this fast (m/s)
BOT_FLINCH_MARGIN = 0.2                  -- ... its path within this of his body (m)
BOT_FLINCH_HOLD = 0.5                    -- held at least this long once it's begun (s)
BOT_FLINCH_LEAN, BOT_FLINCH_TWIST = 16, 22   -- his chest leaning / turning away (deg)
BOT_FLINCH_HEAD, BOT_FLINCH_CHIN = 35, 14    -- his head turned away / chin down (deg)
function botFlinchCheck(w)
  if not BOT_FLINCH or w.rag or w.ko or w.climb or not (w.refPos and w.L and w.B) then return end
  local now = w.clock or 0
  local feet = w.refPos + vec3(0, 0, w.ballStand or -0.66)
  local objs = map and map.objects or {}
  local vw = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0) or vec3(0, 0, 0)
  for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
    local id = v:getId()
    local o = objs[id]
    if id ~= w.vid and o and o.pos and o.vel then
      local op = vec3(o.pos.x, o.pos.y, o.pos.z)
      local cv = vec3(o.vel.x, o.vel.y, 0)
      if (op - feet):length() < 18 and cv:length() > BOT_FLINCH_V then
        local c, axs, ex = vehBoxNow(id, v)
        if c then
          -- (its box carried along its way - and him along his - over the next moment)
          for k = 1, 9 do
            local tt = BOT_FLINCH_T * k / 9
            local cc = c + cv * tt
            local P0 = feet + vw * tt
            local hitNow = false
            for _, hh in ipairs({ 0.5, 1.1 }) do
              local P = P0 + vec3(0, 0, hh)
              local inside = true
              for i = 1, 3 do if abs((P - cc):dot(axs[i])) > ex[i] + BOT_FLINCH_MARGIN then inside = false; break end end
              if inside then hitNow = true; break end
            end
            if hitNow then
              local toward = c - feet; toward.z = 0
              if toward:length() < 1e-3 then toward = cv * -1 end
              local f = w.flinch
              if not f then
                f = { k = 0 }
                w.flinch = f
                log('I', logTag, string.format('Walker: vehicle %d about to hit him (%.1f m/s, %.2f s) - flinching', id, cv:length(), tt))
              end
              f.toward, f.until_ = toward:normalized(), now + BOT_FLINCH_HOLD
              return
            end
          end
        end
      end
    end
  end
end

-- (the nearest point of a vehicle's box to P)
local function boxNearest(c, axs, ex, P)
  local d = P - c
  local q = c
  for i = 1, 3 do q = q + axs[i] * clampN(d:dot(axs[i]), -ex[i], ex[i]) end
  return q
end

-- BRACING AGAINST A CAR (the physics body on): walking into a car - parked or barely moving - his hands come out
-- on to it before he gets there
BOT_BRACE_ON = false                     -- hands out on to a car / another player he walks into (off)
BOT_BRACE_D = { 0.95, 0.45 }            -- starting this far from it, fully out by this far (m, his chest to it)
BOT_BRACE_HIT_V = 1.8                    -- his speed into a car that's an impact - hands out (m/s; walking up to it: nothing)
BOT_BRACE_LOOK = 0.3                     -- ... out this long before he gets there (s)
BOT_BRACE_NUDGE_V = 0.12                 -- a car creeping into him this fast: hands out too (faster ones: pushed, the physics body)
BOT_BRACE_HOLD = 0.9                     -- held out this long after (s)
BOT_BRACE_LEAN = 10                     -- leaning in to it this much, hands on it (deg)
BOT_BRACE_CAR_V = 1.0                   -- (a car moving faster than this: not one he puts his hands on - the flinch / a hit)
function botBraceCheck(w)
  -- (off: no hands put out on to a car / another player he walks up to)
  if not BOT_BRACE_ON then w.brace = nil; return end
  if not (cfg and cfg.ragBrace ~= false and mjOn and mjOn()) then w.brace = w.brace and w.brace.k > 0 and w.brace or nil; return end
  local b = w.brace
  if w.rag or w.ko or w.climb or w.car or not (w.refPos and w.L and w.B) then
    if b then b.want = 0 end
    return
  end
  local feet = w.refPos + vec3(0, 0, w.ballStand or -0.66)
  local chest = feet + vec3(0, 0, 1.25)
  local vw = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0) or vec3(0, 0, 0)
  local objs = map and map.objects or {}
  local best
  for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
    local id = v:getId()
    local o = objs[id]
    if id ~= w.vid and o and o.pos and (vec3(o.pos.x, o.pos.y, o.pos.z) - feet):length() < 8 then
      local cv = o.vel and vec3(o.vel.x, o.vel.y, 0) or vec3(0, 0, 0)
      if cv:length() < BOT_BRACE_CAR_V then
        local c, axs, ex = vehBoxNow(id, v)
        if c then
          local q = boxNearest(c, axs, ex, chest)
          local d = vec3(q.x - chest.x, q.y - chest.y, 0)
          local dl = d:length()
          if dl < BOT_BRACE_D[1] and q.z > feet.z + 0.5 and (not best or dl < best.dl) then best = { dl = dl, dir = dl > 1e-3 and d * (1 / dl) or vec3(0, 0, 0), c = c, axs = axs, ex = ex, id = id, cv = cv } end
        end
      end
    end
  end
  -- (only an impact: walking up to it, nothing - his hands come out when he runs into it, or it nudges /
  -- shoves into him; held a moment after, then down again)
  local want = 0
  local now = w.clock or 0
  if best then
    local toward = vw:dot(best.dir)                                  -- (his speed into it)
    local carIn = -best.cv:dot(best.dir)                             -- (its speed into him)
    local hit = (toward > BOT_BRACE_HIT_V and best.dl < 0.3 + toward * BOT_BRACE_LOOK)
             or (carIn > BOT_BRACE_NUDGE_V and best.dl < 0.5)
    if hit then
      b = b or { k = 0 }
      w.brace = b
      if (b.untilT or -9) < now then log('I', logTag, string.format('Walker: bumped into a car (%.1f m/s in, it %.1f m/s) - hands out', toward, carIn)) end
      b.untilT = now + BOT_BRACE_HOLD
    end
    if b and (b.untilT or -9) > now then want = 1 end
  end
  if want > 0 then
    b = b or { k = 0 }
    w.brace = b
    b.want = want
    -- (the car: where his hands go is worked out in the pose, from where his shoulders really are)
    b.car = best
  elseif b then b.want = 0 end
end

-- LIMPING after a hard hit (the physics body - how hurt it was, 20_physrag): up again, he limps a while - slower,
-- leaning to that side, a hand on it - wearing off
BOT_LIMP_V = { 1.5, 0.9 }              -- his speed at most: a light - the worst limp (m/s)
BOT_LIMP_IN = 0.6                        -- the limp (its lean, the hand on the hip) eased in over this long (s)
function botLimpUpdate(w, dt)
  if w.limpPending and not w.rag and not w.ko then
    if cfg and cfg.ragLimp ~= false then
      local k = w.limpPending.k
      local dur = PHYS_LIMP_T[1] + (PHYS_LIMP_T[2] - PHYS_LIMP_T[1]) * k
      w.limp = { k0 = k, k = k, t = 0, dur = dur, side = w.limpPending.side or 'r' }
      log('I', logTag, string.format('Walker: hurt (%.2f) - limping for %.0f s', k, dur))
    end
    w.limpPending = nil
  end
  local L = w.limp
  if not L then return end
  if w.rag or w.ko or w.car then return end
  L.t = L.t + dt
  -- (full for the first half, then wearing off)
  L.k = L.k0 * (1 - smooth(clampN((L.t / L.dur - 0.5) * 2, 0, 1)))
  if L.t >= L.dur then w.limp = nil; return end
  -- (no running: a walk, slower the worse it is)
  local vmax = BOT_LIMP_V[1] + (BOT_LIMP_V[2] - BOT_LIMP_V[1]) * L.k
  local hv = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0):length() or 0
  if hv > vmax + 0.1 and not w.inAir then botScaleSpeed(w, max(0.85, vmax / hv)) end
end

BOT_PUSH_TOUCH = 0.4                    -- (a slow car: once it's this far from his middle - about at his toes)
function botProxHit(w, C)
  if w.ko or w.rag or w.climb or not (w.refPos and w.L and w.B) then return end
  if (w.clock or 0) - (w.proxHitT or -9) < 0.6 then return end
  -- (a car about to hit him: he flinches - his top half only, over whatever he's doing)
  local tF = perfT()
  pcall(botFlinchCheck, w)
  perfAdd('cars near him: flinch', tF)
  -- (the physics body: loaded and ready - timed under its own names)
  if mjFlinchCheck then
    local okF, fl = pcall(mjFlinchCheck, w)
    if okF and fl then return end
  end
  local tH = perfT()
  local okH, eH = pcall(botProxHitCars, w, C)
  perfAdd('cars near him: hit / push', tH)
  if not okH then log('W', logTag, 'Cars near him: ' .. tostring(eH)) end
end
function botProxHitCars(w, C)
  -- (still against it a moment after the first touch - it kept on into him: over he goes)
  local again = (w.clock or 0) - (w.proxHitT or -9) < 2.0 or w.react ~= nil
  local feet = w.refPos + vec3(0, 0, w.ballStand or -0.66)
  local objs = map and map.objects or {}
  local vw = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0) or vec3(0, 0, 0)
  for _, v in ipairs(getAllVehicles and getAllVehicles() or {}) do
    local id = v:getId()
    local o = objs[id]
    -- (map.objects has where each one is: a far one is skipped before its box is worked out)
    local near = not (o and o.pos) or (vec3(o.pos.x, o.pos.y, o.pos.z) - feet):length() < 12
    local minV = BOT_PROX_SPEED
    if physCarPush and cfg and cfg.ragCarPush ~= false and PHYS_PUSH_V then minV = min(minV, PHYS_PUSH_V[1]) end
    if id ~= w.vid and near and o and o.vel and vec3(o.vel.x, o.vel.y, 0):length() > minV then
      local c, axs, ex = vehBoxNow(id, v)
      if c and (c - feet):length() < 8 then
        for _, hh in ipairs({ 0.45, 0.95, 1.35 }) do
          local P = feet + vec3(0, 0, hh)
          local d2 = 0
          for i = 1, 3 do
            local q = abs((P - c):dot(axs[i])) - ex[i]
            if q > 0 then d2 = d2 + q * q end
          end
          local carSp = vec3(o.vel.x, o.vel.y, 0):length()
          local slow = carSp < BOT_PROX_SPEED
          if d2 < (slow and BOT_PUSH_TOUCH or BOT_PROX_MARGIN) ^ 2 then
            local rel = vec3(o.vel.x, o.vel.y, 0) - vw
            -- (coming at him: its speed against him, toward his body)
            local toward = (P - c); toward.z = 0
            local tl = toward:length()
            local closing = tl > 1e-3 and -rel:dot(toward * (1 / tl)) or rel:length()
            -- (a slow one creeping into him: pushed back, hands on it - starting as it reaches his feet)
            if slow then
              if closing < -0.15 and physCarPush and mjReady and mjReady() then
                w.proxHitT = w.clock or 0
                local okP, took = pcall(physCarPush, w, o)
                if okP and took then return end
              end
            elseif rel:length() > BOT_PROX_SPEED and closing < -0.3 or tl < 1e-3 then
              w.proxHitT = w.clock or 0
              log('I', logTag, string.format('Walker hit by vehicle %d (body against it, %.1f m/s)', id, rel:length()))
              botHitBy(w, C, o, rel * 9, again and max(50, rel:length() * 9) or rel:length() * 9)
              return
            end
          end
        end
      end
    end
  end
end
function botKnockDown(w, C, px, py, ah, pushW)
  -- (physics: a ragdoll, if it's on - the push world-wise: the hitting car's speed against him,
  -- else the way he was going)
  if ragdollOn and ragdollOn() and ragdollStart then
    if not pushW then
      local v = w.vWorld and vec3(w.vWorld.x, w.vWorld.y, 0) or vec3(0, 0, 0)
      pushW = v * 0.5
    end
    if ragdollStart(w, pushW, string.format('%.0f m/s2', ah or 0)) then return end
  end
  local clip, mir
  if abs(py) >= abs(px) then
    if py > 0 then clip = C.stumB else clip = C.fallF end         -- pushed back: hit from the front; pushed forward: from behind
  else
    clip = C.fallS; mir = px > 0                                  -- (the clip falls to his right)
  end
  clip = clip or C.fallF or C.stumB or C.fallS
  if not clip then return end
  w.ko = { phase = 'fall', clip = clip, mir = mir, f = clip.start or 0 }
  w.jump, w.tc, w.landC, w.stopC, w.react = nil, nil, nil, nil, nil
  botFreeze(w, true)
  log('I', logTag, string.format('Walker knocked over (%.0f m/s2, %s%s)', ah or 0, clip.name, mir and ', mirrored' or ''))
end
do
  local prevCrash = M.onCrash
  M.onCrash = function(vid, ...)
    pcall(botHit, vid, ...)
    if prevCrash then return prevCrash(vid, ...) end
  end
end

-- something worth a look for the head: the nearest vehicle moving by (over ~2 m/s) within ~12 m
function botLookTarget(w)
  local best, bd
  pcall(function()
    for id, o in pairs(map and map.objects or {}) do
      if id ~= w.vid and o.pos and o.vel then
        local p = vec3(o.pos.x, o.pos.y, o.pos.z)
        local sp = vec3(o.vel.x, o.vel.y, 0):length()
        local d = (p - w.refPos):length()
        if sp > 2 and d < 12 and (not bd or d < bd) then best, bd = p + vec3(0, 0, 0.6), d end
      end
    end
  end)
  return best
end

---------------------------------------------------------------- the pose
-- g: groundZ, airborne, bodyYaw, lock (per-foot state), dt, v (walker-frame velocity), turn, moving
BOT_FEET_DROP = 0.0                      -- the body set this much lower than the ball's bottom (m)
-- ... and lower again by how far the walker's ball really reaches below the ground the game's
-- ray finds (both measured standing still): the ball sits ~0.2 m lower than that ray says, and
-- on a prop (no ray there) the ball's bottom is the top it stands on
-- Better: the body set so his shoulders (mid-shoulder, standing) are level with the top of the
-- walker's own body (its jbeam frame, measured standing) - feet that far below it
function botFeetDrop(w)
  local B = botData()
  -- (his feet on the ground: at the bottom of the walker's ball, as measured standing - the
  -- game's ground ray finds the ground ~0.2 m above where the ball really touches)
  local drop = 0
  if w and w.ballStand and w.footOff then drop = clampN(w.footOff - w.ballStand, -0.1, 0.5) end
  drop = drop + BOT_FEET_DROP
  if w and (not w.dropLogged or abs(drop - w.dropLogged) > 0.05) then
    w.dropLogged = drop
    log('I', logTag, string.format('walker feet set on the bottom of its ball (%.2f m below the ground ray)', drop))
  end
  return drop
end
-- the pieces' frames: each bone's head and turn; blend bands between them (blendFrame)
-- THE HANDS: every finger joint its own bone (posed here, not by the clips - they don't have the fingers):
-- each finger curled into the palm at its three joints, about its own knuckle axis, from the hand as it is.
-- Relaxed by default; gripping (hanging from a ledge - BOT_GRIP: grip[side] 0..1); the gesture
-- (curl[side] 0..1: the middle finger out straight, the others in a fist, the thumb over them)
HAND_RELAXED = { Thumb = { 0.15, 0.15, 0.1 }, Index = { 0.2, 0.25, 0.15 }, Middle = { 0.25, 0.3, 0.2 }, Ring = { 0.3, 0.35, 0.25 }, Pinky = { 0.35, 0.4, 0.3 } }
HAND_GRIP = { Thumb = { 0.3, 0.3, 0.2 }, Index = { 1.3, 0.75, 0.45 }, Middle = { 1.3, 0.75, 0.45 }, Ring = { 1.3, 0.75, 0.45 }, Pinky = { 1.3, 0.75, 0.45 } }
HAND_GESTURE = { Thumb = { 0.3, 0.9, 0.9 }, Index = { 1.45, 1.55, 1.0 }, Middle = { 0, 0, 0 }, Ring = { 1.45, 1.55, 1.0 }, Pinky = { 1.45, 1.55, 1.0 } }
-- (the emotes' hands - 22_emote: shape[side] 0..1)
HAND_SHAPES = {
  point = { Thumb = { 0.5, 0.6, 0.5 }, Index = { 0, 0.05, 0.05 }, Middle = { 1.45, 1.55, 1.0 }, Ring = { 1.45, 1.55, 1.0 }, Pinky = { 1.45, 1.55, 1.0 } },
  fist = { Thumb = { 0.5, 0.6, 0.5 }, Index = { 1.45, 1.55, 1.0 }, Middle = { 1.45, 1.55, 1.0 }, Ring = { 1.45, 1.55, 1.0 }, Pinky = { 1.45, 1.55, 1.0 } },
  open = { Thumb = { 0.05, 0.05, 0.0 }, Index = { 0.02, 0.03, 0.02 }, Middle = { 0.02, 0.03, 0.02 }, Ring = { 0.03, 0.04, 0.03 }, Pinky = { 0.05, 0.05, 0.04 } },
}
local FINGERS = { 'Thumb', 'Index', 'Middle', 'Ring', 'Pinky' }
-- (the middle finger's thumb: folded in across the front of the curled fingers - turned toward the little finger
-- side, not down into the palm as relaxed / gripping)
HAND_GESTURE_THUMB_TO = vec3 and vec3(0, 1, 0) or nil
-- (each finger's bones and its curl axis at rest: its direction crossed with where it curls to - the palm,
-- facing down in the T-pose; the thumb across it, toward the little finger)
local function handRig(B)
  if B.handRig ~= nil then return B.handRig or nil end
  B.handRig = false
  local R = {}
  for _, sd in ipairs({ 'Left', 'Right' }) do
    local iH = B.idx[sd .. 'Hand']
    if not iH then return nil end
    R[sd] = { hand = iH, fingers = {} }
    for _, fg in ipairs(FINGERS) do
      local b1, b2, b3 = B.idx[sd .. 'Hand' .. fg .. '1'], B.idx[sd .. 'Hand' .. fg .. '2'], B.idx[sd .. 'Hand' .. fg .. '3']
      if b1 and b2 and b3 then
        local d = (B.rest[b2] - B.rest[b1]):normalized()
        local to = fg == 'Thumb' and vec3(0, 0.6, -0.8):normalized() or vec3(0, 0, -1)
        local ax = d:cross(to)
        if ax:length() > 1e-4 then
          local axG
          if fg == 'Thumb' and HAND_GESTURE_THUMB_TO then
            local g = d:cross(HAND_GESTURE_THUMB_TO)
            if g:length() > 1e-4 then axG = g:normalized() end
          end
          R[sd].fingers[#R[sd].fingers + 1] = { name = fg, b = { b1, b2, b3 }, axis = ax:normalized(), axisG = axG }
        end
      end
    end
  end
  B.handRig = R
  return R
end
function botHands(B, H, Q, curl, grip, shape)
  local R = handRig(B)
  if not R then return end
  for _, sd in ipairs({ 'Left', 'Right' }) do
    local r = R[sd]
    local iH = r.hand
    local qh = Q[iH]
    local hw, hx, hy, hz = qh[1], qh[2], qh[3], qh[4]
    local gk = grip and grip[sd] or 0
    local ck = curl and curl[sd] or 0
    local shp = shape and HAND_SHAPES[shape.shape]
    local sk = shp and (shape[sd] or 0) or 0
    for _, f in ipairs(r.fingers) do
      local rel, gr, ge = HAND_RELAXED[f.name], HAND_GRIP[f.name], HAND_GESTURE[f.name]
      local fax = f.axis
      if f.axisG and ck > 0 then fax = (f.axis * (1 - ck) + f.axisG * ck):normalized() end
      local ax = qrot(hw, hx, hy, hz, fax)                          -- (the knuckle axis as the hand is now)
      local cum, prev = 0, iH
      for k = 1, 3 do
        local a = rel[k]
        if gk > 0 then a = a + (gr[k] - a) * gk end
        if ck > 0 then a = a + (ge[k] - a) * ck end
        if sk > 0 then a = a + (shp[f.name][k] - a) * sk end
        cum = cum + a
        local h = cum * 0.5
        local c, s_ = cos(h), sin(h)
        local bi = f.b[k]
        Q[bi] = qmulT(c, ax.x * s_, ax.y * s_, ax.z * s_, hw, hx, hy, hz)
        local q = Q[prev]
        H[bi] = H[prev] + qrot(q[1], q[2], q[3], q[4], B.off[bi])
        prev = bi
      end
      -- (the pistol's grip - 34_pistol: each segment then turned the way its animation has it, in the palm's
      -- frame, by its share - the ones after it turned along)
      local ov = botHandOvr and botHandOvr[sd]
      local segs = ov and ov.f and ov.f[f.name]
      if segs and ov.k > 0.001 then
        local iM, iI, iP = B.idx[sd .. 'HandMiddle1'], B.idx[sd .. 'HandIndex1'], B.idx[sd .. 'HandPinky1']
        if iM and iI and iP then
          local pa = (H[iM] - H[iH]):normalized()
          local pb = H[iP] - H[iI]; pb = (pb - pa * pb:dot(pa)):normalized()
          local pc = pa:cross(pb)
          for k = 1, 3 do
            local dW = segs[k]
            local bi = f.b[k]
            if dW then
              local want = pa * dW[1] + pb * dW[2] + pc * dW[3]
              local nxt = f.b[k + 1] or bi
              local q = Q[bi]
              local cur = qrot(q[1], q[2], q[3], q[4], B.off[nxt])
              local rw, rx, ry, rz = qbetween(cur, want)
              -- (a share of it)
              rw = clampN(rw, -1, 1)
              local sn0 = sqrt(max(0, 1 - rw * rw))
              if sn0 > 1e-6 then
                local h_ = math.acos(rw) * ov.k
                local sn = sin(h_) / sn0
                rw, rx, ry, rz = cos(h_), rx * sn, ry * sn, rz * sn
                for m = k, 3 do
                  local qm = Q[f.b[m]]
                  Q[f.b[m]] = qmulT(rw, rx, ry, rz, qm[1], qm[2], qm[3], qm[4])
                end
                for m = k + 1, 3 do
                  local qp = Q[f.b[m - 1]]
                  H[f.b[m]] = H[f.b[m - 1]] + qrot(qp[1], qp[2], qp[3], qp[4], B.off[f.b[m]])
                end
              end
            end
          end
        end
      end
    end
  end
end
-- (the frames' tables and vectors kept and refilled each call - they're used within the frame they're made
-- for: placing the pieces - not ~80 new vectors and 30 tables a frame for the garbage collector)
local framePool = setmetatable({}, { __mode = 'k' })
function botFrames(B, H, Q, curl, grip, shape, poolKey)
  botHands(B, H, Q, curl, grip, shape)
  -- (poolKey: another player's character (24_mp) - his own tables: the shared ones are the player's, kept
  -- from frame to frame (his idle pose shown again from them) - another's written into them was shown as his)
  local key = poolKey or B
  local P = framePool[key]
  if not P then P = { F = { _joints = {} }, out = {}, cols = {} }; framePool[key] = P end
  local F, cols = P.F, P.cols
  for bi = 1, B.n do
    local q = Q[bi]
    local w, x, y, z = q[1], q[2], q[3], q[4]
    local c = cols[bi]
    if not c then c = { vec3(0, 0, 0), vec3(0, 0, 0), vec3(0, 0, 0), {} }; cols[bi] = c end
    local cx, cy, cz = c[1], c[2], c[3]
    cx.x, cx.y, cx.z = 1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)
    cy.x, cy.y, cy.z = 2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)
    cz.x, cz.y, cz.z = 2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)
    local nm = B.names[bi]
    local fr = c[4]
    fr.o, fr.x, fr.y, fr.z = H[bi], cx, cy, cz
    F[nm] = fr
    F._joints[nm] = H[bi]
  end
  -- THE FOREARMS' TWIST BONES (the model's Left / RightForeArmTwist, at the wrist - not in the walking skeleton, so
  -- never set on foot: left as the forearm, the hand's roll - an emote's palm turned over - all at the wrist, the skin
  -- there wrung half a turn): turned WALK_TWIST_WRIST of the hand's roll round the forearm, as in the car (26_cardrv)
  P.tw = P.tw or {}
  for _, sd in ipairs({ 'Left', 'Right' }) do
    local nm = sd .. 'ForeArmTwist'
    local iF, iH = B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
    if not B.idx[nm] and iF and iH and Q[iF] and Q[iH] and H[iF] and H[iH] then
      local f, h = Q[iF], Q[iH]
      -- (the hand's turn against the forearm, and its part round the forearm's own length)
      local rw, rx, ry, rz = qmul(f[1], -f[2], -f[3], -f[4], h[1], h[2], h[3], h[4])
      local a = qrot(f[1], -f[2], -f[3], -f[4], H[iH] - H[iF])
      local al = a:length()
      if al > 1e-6 then
        a = a * (1 / al)
        local th = 2 * atan2(rx * a.x + ry * a.y + rz * a.z, rw)
        if th > pi then th = th - 2 * pi elseif th < -pi then th = th + 2 * pi end
        local mx = rad(WALK_TWIST_MAX)
        th = max(-mx, min(mx, th * WALK_TWIST_WRIST))
        local c_, s_ = cos(th * 0.5), sin(th * 0.5)
        local w, x, y, z = qmul(f[1], f[2], f[3], f[4], c_, a.x * s_, a.y * s_, a.z * s_)
        local fr = P.tw[nm]
        if not fr then fr = { x = vec3(0, 0, 0), y = vec3(0, 0, 0), z = vec3(0, 0, 0) }; P.tw[nm] = fr end
        fr.x.x, fr.x.y, fr.x.z = 1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)
        fr.y.x, fr.y.y, fr.y.z = 2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)
        fr.z.x, fr.z.y, fr.z.z = 2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)
        fr.o = H[iH]
        F[nm] = fr
        F._joints[nm] = H[iH]
      end
    end
  end
  local out = P.out
  out.bot, out.heads = F, H
  return out
end
WALK_TWIST_WRIST = 0.9                   -- (the forearm's twist bone, at the wrist: this share of the hand's roll)
WALK_TWIST_MAX = 150                     -- (deg: at most)

-- a rotation (quaternion) from an orthonormal basis (its columns x, y, z)
local function qFromBasis(x, y, z)
  local m00, m01, m02 = x.x, y.x, z.x
  local m10, m11, m12 = x.y, y.y, z.y
  local m20, m21, m22 = x.z, y.z, z.z
  local tr = m00 + m11 + m22
  local qw, qx, qy, qz
  if tr > 0 then
    local s = sqrt(tr + 1) * 2
    qw, qx, qy, qz = 0.25 * s, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s
  elseif m00 > m11 and m00 > m22 then
    local s = sqrt(1 + m00 - m11 - m22) * 2
    qw, qx, qy, qz = (m21 - m12) / s, 0.25 * s, (m01 + m10) / s, (m02 + m20) / s
  elseif m11 > m22 then
    local s = sqrt(1 + m11 - m00 - m22) * 2
    qw, qx, qy, qz = (m02 - m20) / s, (m01 + m10) / s, 0.25 * s, (m12 + m21) / s
  else
    local s = sqrt(1 + m22 - m00 - m11) * 2
    qw, qx, qy, qz = (m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, 0.25 * s
  end
  local l = sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
  return qw / l, qx / l, qy / l, qz / l
end
-- a body frame from its left / right points and its up: x to the left, z up, y back
local function basis(Lp, Rp, upv)
  local x = (Lp - Rp):normalized()
  local u = upv - x * upv:dot(x)
  if u:length() < 1e-6 then u = vec3(0, 0, 1) end
  u = u:normalized()
  return x, u:cross(x), u
end
-- the pose from the ragdoll's points (walker frame, by bone name): the hips and chest turned as
-- their points are, each limb bone aimed at the next point down it (its twist from its parent),
-- everything else carried along with its parent
function botRagPose(B, P)
  local R = function(nm) return B.rest[B.idx[nm]] end
  local Q = {}
  local function setQ(nm, w_, x_, y_, z_) local i = B.idx[nm]; if i then Q[i] = { w_, x_, y_, z_ } end end
  local function rotQ(q, v) return qrot(q[1], q[2], q[3], q[4], v) end
  -- (the torso: rest frame -> now)
  local function frameQ(Ln, Rn, upA, upB, Pl, Pr, Pa, Pb)
    local rx, ry, rz = basis(R(Ln), R(Rn), R(upB) - R(upA))
    local cx, cy, cz = basis(Pl, Pr, Pb - Pa)
    local rw, rx_, ry_, rz_ = qFromBasis(rx, ry, rz)
    local cw, cx_, cy_, cz_ = qFromBasis(cx, cy, cz)
    return qmulT(cw, cx_, cy_, cz_, rw, -rx_, -ry_, -rz_)          -- (now * rest^-1)
  end
  local midH = (P.LeftUpLeg + P.RightUpLeg) * 0.5
  local qH = frameQ('LeftUpLeg', 'RightUpLeg', 'Hips', 'Spine2', P.LeftUpLeg, P.RightUpLeg, midH, P.Spine2)
  local qC = frameQ('LeftArm', 'RightArm', 'Hips', 'Spine2', P.LeftArm, P.RightArm, P.Hips, (P.LeftArm + P.RightArm) * 0.5)
  local function nl(a, b, t)
    local d = a[1] * b[1] + a[2] * b[2] + a[3] * b[3] + a[4] * b[4]
    local s = d < 0 and -1 or 1
    local q = { a[1] + (b[1] * s - a[1]) * t, a[2] + (b[2] * s - a[2]) * t, a[3] + (b[3] * s - a[3]) * t, a[4] + (b[4] * s - a[4]) * t }
    local l = sqrt(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2 + q[4] ^ 2)
    return { q[1] / l, q[2] / l, q[3] / l, q[4] / l }
  end
  setQ('Hips', qH[1], qH[2], qH[3], qH[4])
  local s1, s2 = nl(qH, qC, 0.35), nl(qH, qC, 0.7)
  setQ('Spine', s1[1], s1[2], s1[3], s1[4]); setQ('Spine1', s2[1], s2[2], s2[3], s2[4])
  setQ('Spine2', qC[1], qC[2], qC[3], qC[4])
  -- (a bone aimed from its point at the next one, starting from its parent's turn)
  local function aim(nm, parentQ, fromN, toN, restFrom, restTo)
    local d0 = rotQ(parentQ, R(restTo) - R(restFrom))
    local d1 = P[toN] - P[fromN]
    local aw, ax, ay, az = qbetween(d0, d1)
    local q = qmulT(aw, ax, ay, az, parentQ[1], parentQ[2], parentQ[3], parentQ[4])
    setQ(nm, q[1], q[2], q[3], q[4])
    return q
  end
  local qN = aim('Neck', qC, 'Spine2', 'Head', 'Spine2', 'Head')
  setQ('Head', qN[1], qN[2], qN[3], qN[4])
  for _, sd in ipairs({ 'Left', 'Right' }) do
    setQ(sd .. 'Shoulder', qC[1], qC[2], qC[3], qC[4])
    local qA = aim(sd .. 'Arm', qC, sd .. 'Arm', sd .. 'ForeArm', sd .. 'Arm', sd .. 'ForeArm')
    local qF = aim(sd .. 'ForeArm', qA, sd .. 'ForeArm', sd .. 'Hand', sd .. 'ForeArm', sd .. 'Hand')
    setQ(sd .. 'Hand', qF[1], qF[2], qF[3], qF[4])
    local qU = aim(sd .. 'UpLeg', qH, sd .. 'UpLeg', sd .. 'Leg', sd .. 'UpLeg', sd .. 'Leg')
    local qL = aim(sd .. 'Leg', qU, sd .. 'Leg', sd .. 'Foot', sd .. 'Leg', sd .. 'Foot')
    local qT = aim(sd .. 'Foot', qL, sd .. 'Foot', sd .. 'ToeBase', sd .. 'Foot', sd .. 'ToeBase')
    setQ(sd .. 'ToeBase', qT[1], qT[2], qT[3], qT[4])
  end
  -- the rest (fingers...): as their parent; then the heads down the chain from the pelvis point
  local H = {}
  for bi = 1, B.n do
    local p = B.parent[bi]
    if not Q[bi] then Q[bi] = p > 0 and Q[p] or { 1, 0, 0, 0 } end
    if p == 0 then H[bi] = P.Hips
    else local q = Q[p]; H[bi] = H[p] + qrot(q[1], q[2], q[3], q[4], B.off[bi]) end
  end
  return H, Q
end

BOT_AIRARMS_UP, BOT_AIRARMS_ELBOW = 75, 20   -- falling fast: the arms up this much at the shoulder / elbow (deg)
BOT_GRIP_IN = -0.035                     -- hanging: the wrist this far in from the edge's face (- : out in front of it)
BOT_GRIP_UP = -0.11                      -- and this far above the top (- : below the lip, the fingers hooked over)
BOT_GRIP_CURL1, BOT_GRIP_CURL2 = 80, 40  -- the fingers bent at the knuckles, and the rest further (deg)
BOT_LEAN_MAX = math.rad(12)              -- leaning into a turn: at most this (the sample's lean amount 1)
BOT_LEAN_TAU = 0.1                       -- ... eased over about this long (s)
-- a pose's body frame (its bones' global turns Q, hips at the origin): x his left (the hips' line),
-- z up his spine, y = z x x - from where the bones are, by FK
function guBodyFrame(B, Q)
  local iH, iL, iR, iC = B.idx.Hips, B.idx.LeftUpLeg, B.idx.RightUpLeg, B.idx.Spine2
  if not (iH and iL and iR and iC) then return nil end
  local H = {}
  for bi = 1, B.n do
    local p = B.parent[bi]
    if p == 0 then H[bi] = vec3(0, 0, 0)
    else local q = Q[p]; H[bi] = H[p] + qrot(q[1], q[2], q[3], q[4], B.off[bi]) end
  end
  local x = H[iL] - H[iR]
  if x:length() < 1e-4 then return nil end
  x = x:normalized()
  local z = H[iC] - H[iH]
  z = z - x * z:dot(x)
  if z:length() < 1e-4 then return nil end
  z = z:normalized()
  return { x, z:cross(x), z }
end
-- the turn taking frame b on to frame a (a * b^T), as a quaternion (w, x, y, z), w >= 0
function guFrameTurn(a, b)
  local m = {}
  for i = 1, 3 do
    m[i] = {}
    for j = 1, 3 do
      local s_ = 0
      for k = 1, 3 do
        local av, bv = a[k], b[k]
        local ac = (i == 1 and av.x) or (i == 2 and av.y) or av.z
        local bc = (j == 1 and bv.x) or (j == 2 and bv.y) or bv.z
        s_ = s_ + ac * bc
      end
      m[i][j] = s_
    end
  end
  local tr = m[1][1] + m[2][2] + m[3][3]
  local qw, qx, qy, qz
  if tr > 0 then
    local S = sqrt(tr + 1) * 2
    qw, qx, qy, qz = 0.25 * S, (m[3][2] - m[2][3]) / S, (m[1][3] - m[3][1]) / S, (m[2][1] - m[1][2]) / S
  elseif m[1][1] > m[2][2] and m[1][1] > m[3][3] then
    local S = sqrt(1 + m[1][1] - m[2][2] - m[3][3]) * 2
    qw, qx, qy, qz = (m[3][2] - m[2][3]) / S, 0.25 * S, (m[1][2] + m[2][1]) / S, (m[1][3] + m[3][1]) / S
  elseif m[2][2] > m[3][3] then
    local S = sqrt(1 + m[2][2] - m[1][1] - m[3][3]) * 2
    qw, qx, qy, qz = (m[1][3] - m[3][1]) / S, (m[1][2] + m[2][1]) / S, 0.25 * S, (m[2][3] + m[3][2]) / S
  else
    local S = sqrt(1 + m[3][3] - m[1][1] - m[2][2]) * 2
    qw, qx, qy, qz = (m[2][1] - m[1][2]) / S, (m[1][3] + m[3][1]) / S, (m[2][3] + m[3][2]) / S, 0.25 * S
  end
  local l = sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
  qw, qx, qy, qz = qw / l, qx / l, qy / l, qz / l
  if qw < 0 then qw, qx, qy, qz = -qw, -qx, -qy, -qz end
  return qw, qx, qy, qz
end
function botPose(B, C, blend, g)
  local _pt0 = perfT and perfT() or os.clock()
  if g.w and g.w.replantDone then g.w.replant, g.w.replantDone = nil, nil end
  local drop = botFeetDrop(g.w)
  local acc = { h = { 0, 0, 0 }, q = {}, w = 0 }
  for k = 1, 4 * B.n do acc.q[k] = 0 end
  for bi = 1, B.n do acc.q[4 * bi - 3] = 1e-6 end
  for _, e in ipairs(blend) do botAdd(B, acc, e[1], e[2], e[3], e[4], e[5], e[6]) end
  if acc.w <= 1e-6 then return nil end
  local hx, hy, hz = acc.h[1] / acc.w, acc.h[2] / acc.w, acc.h[3] / acc.w
  -- (the whole body this much lower than the ball's bottom - the feet were showing above the ground)
  g.groundZ = g.groundZ - drop
  -- (lying after the dive: his height off the walker's own ball bottom too, not the ground ray under it - that
  -- ray looks past a ledge's edge before the ball goes over it: the body dropped to the floor below, then back
  -- up as he went over, then fell)
  -- (and the ground the ray finds well under the walker's own ball bottom while he's not called in the air yet -
  -- just off the top of a prop / vehicle / ledge, its support not let go of for a few frames: his body put on
  -- that ground far below dropped him there, then back up to the walker once he was in the air, then fell)
  local gapBelow = g.w and g.w.footOff and ((g.groundZ + drop) < g.w.footOff - BOT_GROUND_GAP_AIR)
  if gapBelow and g.w and not g.w.climb and not g.w.rag and not g.airborne and not g.w.dbgGapLog then
    g.w.dbgGapLog = true
    log('I', logTag, string.format('Walker: the ground %.2f m under his ball - his body kept with the walker, not put down there', g.w.footOff - (g.groundZ + drop)))
  elseif not gapBelow and g.w then g.w.dbgGapLog = nil end
  local onWalker = g.airborne or (SD_LIE_ON_WALKER and g.w and g.w.sdive and g.w.sdive.phase ~= 'air')
                   or (gapBelow and g.w and not g.w.climb and not g.w.rag)
  if onWalker then hz = (C.standH or hz) + (((g.w and g.w.footOff) or WALK_GROUND) - g.groundZ) - drop end   -- (in the air: standing height under the walker)
  -- (in the air the walker's ball and its springy body shake frame to frame: his height followed
  -- along a smooth jump arc - gravity, eased on to where the walker is - not every shake of it;
  -- landed, the difference eased out quickly)
  do
    local ww = g.w
    if ww and ww.refPos and not BOT_NO_AIR_SMOOTH then
      local dtp = g.dt or 0.016
      local m = ww.refPos.z + g.groundZ + hz
      local af = ww.airF
      if g.airborne and not ww.climb and not ww.rag then
        if not af or not af.on then af = { on = true, z = m - (af and af.off or 0), v = (ww.vWorld and ww.vWorld.z) or 0 } end
        af.v = af.v - 9.81 * dtp
        af.z = af.z + af.v * dtp
        local e = m - af.z
        af.z = af.z + e * 0.3
        af.v = af.v + e * 2.0
        af.off = af.z - m
        if abs(af.off) > 0.25 then af.z = m + (af.off > 0 and 0.25 or -0.25); af.off = af.z - m end
      elseif af then
        af.on = false
        af.off = (af.off or 0) * math.exp(-dtp / 0.06)
        if abs(af.off) < 0.002 then af = nil end
      end
      ww.airF = af
      if af and af.off then hz = hz + af.off end
    end
  end
  if perfAdd then perfAdd('pose: blending the clips', _pt0) end
  local _pt1 = perfT and perfT() or os.clock()
  -- the whole body turned against the walker (lag / turn)
  local by = g.bodyYaw or 0
  local qzw, qzz = cos(by * 0.5), sin(by * 0.5)
  if by ~= 0 then hx, hy = hx * cos(by) - hy * sin(by), hx * sin(by) + hy * cos(by) end
  local Q = {}
  for bi = 1, B.n do
    local d = 4 * (bi - 1)
    local qw, qx, qy, qz = acc.q[d + 1], acc.q[d + 2], acc.q[d + 3], acc.q[d + 4]
    local l = sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
    qw, qx, qy, qz = qw / l, qx / l, qy / l, qz / l
    if by ~= 0 then qw, qx, qy, qz = qmul(qzw, 0, 0, qzz, qw, qx, qy, qz) end
    Q[bi] = { qw, qx, qy, qz }
    if bi > B.nAnim and B.parent[bi] > 0 then local q = Q[B.parent[bi]]; Q[bi] = { q[1], q[2], q[3], q[4] } end   -- (the fingers: as the hand till botHands)
  end
  local w = g.w
  -- ragdolled: the bones from where the physics points are - nothing else on top
  if w and w.rag and ragdollLocal then
    local P = ragdollLocal(w)
    if P then
      local okR, Hr, Qr = pcall(botRagPose, B, P)
      if okR and Hr then
        -- (the mesh is bulkier than the physics body, and the real ground isn't the flat one it lies on:
        -- the drawn body lifted out by however far the head / shoulders / back / hips are into it)
        if RAG_SKIN_LIFT and #B.probes > 0 then
          local okL, lift = pcall(botRagSkinLift, w, B, Hr, Qr, g.dt or 0.016)
          if okL and lift and lift > 1e-4 then
            for bi = 1, B.n do local h = Hr[bi]; Hr[bi] = vec3(h.x, h.y, h.z + lift) end
          end
        end
        w.poseH = Hr
        -- (what's shown, for the blend out into getting up: from this pose, not the one before he fell)
        local cp = {}
        for bi = 1, B.n do cp[bi] = Qr[bi] end
        local hp = Hr[B.idx.Hips]
        w.lastQ, w.lastH, w.rawQ, w.rawH, w.blendOff = cp, { hp.x, hp.y, hp.z }, nil, nil, nil
        w.hipsLocal = vec3(hp.x, hp.y, hp.z + drop)
        local frR = botFrames(B, Hr, Qr)
        -- (the pistol out: kept in his right hand as he tumbles / lies there - not left where it last was, in the air)
        if pistolBones and w.gun and frR and frR.bot then
          w.gun.ragHold = true
          pcall(pistolBones, w, frR.bot)
          w.gun.ragHold = nil
        end
        return frR
      end
    end
  end
  if perfAdd then perfAdd('pose 2a: rotations in, ragdoll', _pt1) end
  local _ps0 = perfT and perfT() or os.clock()
  -- the upper body turned on its own (leading a camera turn): the turn shared up the spine, the
  -- head turned the whole way, the chest about 60 %, about the vertical
  -- the aim offset (16_mmatch): strafing / aiming, the upper body aims where the camera looks - the
  -- old twist and look-round give way to it as it comes on
  local aoW = 0
  if w and aoUpdate then aoW = aoUpdate(w, g.bodyYaw or 0, g.dt or 0.016) or 0 end
  if w and B.desc then
    local tgt = (w.twistTarget or 0) * (1 - aoW)
    w.twist = (w.twist or 0) + (tgt - (w.twist or 0)) * (1 - math.exp(-(g.dt or 0.016) / 0.07))
    local tw = w.twist
    if abs(tw) > 1e-3 then
      for _, nm in ipairs({ 'Spine', 'Spine1', 'Spine2', 'Neck', 'Head' }) do
        local root = B.idx[nm]
        if root then
          local a = tw * 0.2
          local hw, hs = cos(a * 0.5), sin(a * 0.5)
          for _, bi in ipairs(B.desc[root]) do
            qmulIn(Q[bi], hw, 0, 0, hs)
          end
        end
      end
    end
  end
  -- sitting / leaning: the body moved back / in to the surface (the walker stays where it is)
  if w and w.restOff and not w.climb and w.L and w.B then hx, hy = hx + w.restOff:dot(w.L), hy + w.restOff:dot(w.B) end
  -- climbing: the hips where the climb puts them (world -> the walker's frame)
  if w and w.climb and w.climbRoot and w.refPos and w.L and w.B then
    local d = w.climbRoot - w.refPos
    local up = w.U or vec3(0, 0, 1)
    hx, hy, hz = d:dot(w.L), d:dot(w.B), d:dot(up) - (g.groundZ + drop)     -- (FK adds the lowered ground back: hips at the climb place, less the drop)
    local tl = w.climbTilt
    for _, tr in ipairs(tl and (tl.list or { tl }) or {}) do
      if abs(tr.angle) > 1e-3 then
        -- the whole body turned about the hands' hold on the edge (world -> the walker's frame); swinging
        -- on one hand: side to side about that hand too
        local ax = vec3(tr.axis:dot(w.L), tr.axis:dot(w.B), tr.axis:dot(up))
        local hw, hs = cos(tr.angle * 0.5), sin(tr.angle * 0.5)
        for bi = 1, B.n do qmulIn(Q[bi], hw, ax.x * hs, ax.y * hs, ax.z * hs) end
        local pv = tr.pivot - w.refPos
        local pl = vec3(pv:dot(w.L), pv:dot(w.B), pv:dot(up) - (g.groundZ + drop))
        local rel = vec3(hx, hy, hz) - pl
        local rr = qrot(hw, ax.x * hs, ax.y * hs, ax.z * hs, rel)
        hx, hy, hz = pl.x + rr.x, pl.y + rr.y, pl.z + rr.z
      end
    end
  end
  if perfAdd then perfAdd('pose 2b: twist, sitting, climbing', _ps0) end
  local _ps1 = perfT and perfT() or os.clock()
  -- looking up / down with the camera: the head the whole way, the neck and chest some of it,
  -- shared up the spine (about the upper body's own side axis)
  if w and B.desc then
    local tgtP = 0
    if w.camPitch and not (w.ko or w.climb or w.sdPose) and (w.clock or 0) - (w.camT or -1) < 0.5 then
      tgtP = clampN(w.camPitch, -rad(WALK_NECK_DOWN or 70), rad(WALK_NECK_UP or 60))   -- (as far as the first-person view goes: his head with it)
    end
    w.pitch = (w.pitch or 0) + (tgtP - (w.pitch or 0)) * (1 - math.exp(-(g.dt or 0.016) / 0.1))
    local pa = w.pitch
    if abs(pa) > 1e-3 then
      local h = (g.bodyYaw or 0) + (w.twist or 0)                 -- (where the upper body faces)
      local ax, ay = cos(h), sin(h)                                 -- its left
      for _, e in ipairs({ { 'Spine', 0.1 }, { 'Spine1', 0.15 }, { 'Spine2', 0.15 }, { 'Neck', 0.25 }, { 'Head', 0.35 } }) do
        local root = B.idx[e[1]]
        if root then
          local a = -pa * e[2]
          local hw, hs = cos(a * 0.5), sin(a * 0.5)
          for _, bi in ipairs(B.desc[root]) do
            qmulIn(Q[bi], hw, ax * hs, ay * hs, 0)
          end
        end
      end
    end
  end
  if perfAdd then perfAdd('pose 2c: look up / down', _ps1) end
  -- the camera dive (25_sdive): the whole body turned over, head first the way he dives
  if w and w.sdPose and sdiveTilt then hx, hy, hz = sdiveTilt(B, C, Q, w, hx, hy, hz) end
  -- (lying / sliding on a slope: along the ground, not level - 25_sdive)
  if w and sdSlopeAlign then hx, hy, hz = sdSlopeAlign(B, Q, w, hx, hy, hz, g and g.dt) end
  local _ps2 = perfT and perfT() or os.clock()
  -- leaning, the sample's way (Update_AdditiveLean): the change in velocity, in the velocity's own
  -- frame - its sideways part, over 5 - 8 m/s2 (by speed, 2 - 3.2 m/s), -1..1 - leans the upper body
  -- that way (into a turn), up to BOT_LEAN_MAX; sideways only, on the ground
  if w and B.desc and w.vWorld and w.L and w.B and not (w.ko or w.climb) and not BOT_NO_LEAN then
    local dt_ = max(1e-3, g.dt or 0.016)
    local v = vec3(w.vWorld.x, w.vWorld.y, 0)
    local acc = w.leanVPrev and (v - w.leanVPrev) * (1 / dt_) or vec3(0, 0, 0)
    w.leanVPrev = v
    if acc:length() > 30 then acc = vec3(0, 0, 0) end
    local sp = v:length()
    local amt = 0
    if not g.airborne and sp > 0.05 then
      local u = v * (1 / sp)
      local right = vec3(u.y, -u.x, 0)
      amt = clampN(acc:dot(right) / (5 + 3 * clampN((sp - 2) / 1.2, 0, 1)), -1, 1)
    end
    local k = 1 - math.exp(-dt_ / BOT_LEAN_TAU)
    w.leanAmt = (w.leanAmt or 0) + (amt - (w.leanAmt or 0)) * k
    w.leanDir = w.leanDir or vec3(0, 0, 0)
    local tgtD = (sp > 0.05) and vec3(v.y / sp, -v.x / sp, 0) * w.leanAmt or vec3(0, 0, 0)
    w.leanDir = w.leanDir + (tgtD - w.leanDir) * k
    local dl = vec3(w.leanDir:dot(w.L), w.leanDir:dot(w.B), 0)
    local mag = dl:length()
    if mag > 1e-3 then
      local ax, ay = -dl.y / mag, dl.x / mag                        -- (up x the lean: tips the top toward it)
      local ang = min(1, mag) * BOT_LEAN_MAX
      for _, e in ipairs({ { 'Spine', 0.35 }, { 'Spine1', 0.3 }, { 'Spine2', 0.2 }, { 'Neck', 0.15 } }) do
        local root = B.idx[e[1]]
        if root then
          local a1 = ang * e[2]
          local hw, hs = cos(a1 * 0.5), sin(a1 * 0.5)
          for _, bi in ipairs(B.desc[root]) do
            qmulIn(Q[bi], hw, ax * hs, ay * hs, 0)
          end
        end
      end
    end
  end
  if perfAdd then perfAdd('pose 2d: lean', _ps2) end
  local _ps3 = perfT and perfT() or os.clock()
  -- orientation warping (16_mmatch mmWarpUpdate): the legs turned to the way he really goes, the
  -- hips half way, the spine back the other half - the upper body faces where it did
  local mwp = w and w.mm and w.mmWarp
  if mwp and B.desc and mwp.a > 0.01 and abs(mwp.ang) > 1e-3 and not (w.ko or w.climb or w.rag or g.airborne) and not BOT_NO_WARP then
    local a = mwp.ang * mwp.a
    local function turnZ(root, ang)
      local hw, hs = cos(ang * 0.5), sin(ang * 0.5)
      for _, bi in ipairs(B.desc[root]) do qmulIn(Q[bi], hw, 0, 0, hs) end
    end
    if B.idx.Hips then turnZ(B.idx.Hips, a * 0.5) end
    for _, nm in ipairs({ 'LeftUpLeg', 'RightUpLeg' }) do if B.idx[nm] then turnZ(B.idx[nm], a * 0.5) end end
    for _, e in ipairs({ { 'Spine', 0.5 }, { 'Spine1', 0.3 }, { 'Spine2', 0.2 } }) do if B.idx[e[1]] then turnZ(B.idx[e[1]], -a * 0.5 * e[2]) end end
  end
  if perfAdd then perfAdd('pose 2e: orientation warp', _ps3) end
  local _ps4 = perfT and perfT() or os.clock()
  -- the head (and neck) turned to look at something worth a look: a vehicle moving close by
  if w and B.desc and w.refPos and w.L and w.B and not (w.ko or w.climb) and not BOT_NO_LOOK then
    w.lookT = (w.lookT or 0) - (g.dt or 0.016)
    if w.lookT <= 0 then
      w.lookT = 0.3
      local _plt = perfT and perfT() or os.clock()
      w.lookP = botLookTarget(w)
      if perfAdd then perfAdd('pose 2g: look-at search (vehicles)', _plt) end
    end
    local yawT, pitT = 0, 0
    local h = (g.bodyYaw or 0) + (w.twist or 0)
    if w.lookP then
      local up = w.U or vec3(0, 0, 1)
      local d = w.lookP - (w.refPos + up * 0.7)
      local tx, ty, tz = d:dot(w.L), d:dot(w.B), d:dot(up)
      local lc = tx * cos(h) + ty * sin(h)
      local fc = tx * sin(h) - ty * cos(h)
      yawT = atan2(lc, fc)
      pitT = atan2(tz, sqrt(tx * tx + ty * ty))
      if abs(yawT) > rad(100) then yawT, pitT = 0, 0 end            -- (behind him: not over his shoulder)
      yawT, pitT = clampN(yawT, -rad(70), rad(70)), clampN(pitT, -rad(35), rad(35))
    end
    yawT, pitT = yawT * (1 - aoW), pitT * (1 - aoW)
    local k = 1 - math.exp(-(g.dt or 0.016) / 0.15)
    w.lookYaw = (w.lookYaw or 0) + (yawT - (w.lookYaw or 0)) * k
    w.lookPit = (w.lookPit or 0) + (pitT - (w.lookPit or 0)) * k
    if abs(w.lookYaw) + abs(w.lookPit) > 1e-3 then
      for _, e in ipairs({ { 'Neck', 0.4 }, { 'Head', 0.6 } }) do
        local root = B.idx[e[1]]
        if root then
          local ay_ = w.lookYaw * e[2]
          local hw, hs = cos(ay_ * 0.5), sin(ay_ * 0.5)
          local hh = h + w.lookYaw
          local lx, ly = cos(hh), sin(hh)
          local ap = -w.lookPit * e[2]
          local pw, ps = cos(ap * 0.5), sin(ap * 0.5)
          for _, bi in ipairs(B.desc[root]) do
            local q = Q[bi]
            local qw, qx, qy, qz = qmul(hw, 0, 0, hs, q[1], q[2], q[3], q[4])
            Q[bi] = qmulT(pw, lx * ps, ly * ps, 0, qw, qx, qy, qz)
          end
        end
      end
    end
  end
  if w and aoW > 1e-3 and aoApply then pcall(aoApply, C, B, w, Q, g.bodyYaw or 0) end
  if perfAdd then if perfAdd then perfAdd('pose 2f: head look-at', _ps4) end
  perfAdd('pose: body turns, look, lean', _pt1) end
  local _pt2 = perfT and perfT() or os.clock()
  -- uneven ground under him (steps, curbs, slopes): each foot's ground found below it; the hips
  -- let down for the lower foot, the higher foot's leg bent up to its ground (below). All eased -
  -- when it can't be had (in the air, on a prop, climbing) it eases back to nothing, never snaps
  local feetDz
  if w then
    local t1, t2 = 0, 0
    if w.refPos and w.L and w.B and not (w.ko or w.climb or w.rest or w.onThing or g.airborne) and w.footW and not BOT_NO_FEETIK then
      local gw = w.refPos.z + (w.groundZ or 0)                     -- (the ground under the walker)
      local dz = {}
      -- (a foot that hasn't moved since its last trace - standing, a planted foot - keeps what was
      -- found: no rays again; most frames most feet are still)
      w.feetRC = w.feetRC or {}
      local RC = w.feetRC
      local function still(si, fp, tp)
        local c = RC[si]
        if not (c and fp) then return false end
        local a, b = fp.x - c.fx, fp.y - c.fy
        if a * a + b * b > 0.0004 or abs(gw - c.gw) > 0.01 then return false end
        if tp and c.tx then local e, f = tp.x - c.tx, tp.y - c.ty; if e * e + f * f > 0.0004 then return false end end
        return true
      end
      local keep = {}
      for si = 1, 2 do
        local fp = w.footW[si]
        dz[si] = 0
        keep[si] = still(si, fp, w.toeW and w.toeW[si])
        if keep[si] then dz[si] = RC[si].dz
        elseif fp then
          local o = vec3(fp.x, fp.y, gw + 0.6)
          local okR, t = pcall(castRayStatic, o, vec3(0, 0, -1), 1.3)
          if okR and type(t) == 'number' and t < 1.29 then dz[si] = clampN((o.z - t) - gw, -0.4, 0.4) end
        end
      end
      -- (only how the feet's grounds differ - and a few cm of slope - counts: both feet's ground
      -- well off the walker's own is a ground ray that missed what he stands on, not a step)
      local mean = (dz[1] + dz[2]) * 0.5
      local common = clampN(mean, -0.08, 0.08)
      t1, t2 = dz[1] - (mean - common), dz[2] - (mean - common)
      -- (the ground's slope under each foot - the sample's FootPlacement: the foot turned flat on it;
      -- heel, toe and a point beside it traced, a step's edge under it - heights far apart - counts as flat)
      if BOT_FOOT_ALIGN and w.toeW then
        w.footN = w.footN or {}
        for si = 1, 2 do
          local fp, tp = w.footW[si], w.toeW[si]
          local n = vec3(0, 0, 1)
          -- (a foot that's moved: its slope traced every other frame, the feet taking turns - the
          -- normal is eased anyway)
          local turn = ((w.footNTurn or 0) % 2) + 1 == si
          if keep[si] and RC[si].n then n = RC[si].n
          elseif not turn and w.footN[si] then n = w.footN[si]
          elseif fp and tp then
            local fwd = vec3(tp.x - fp.x, tp.y - fp.y, 0)
            if fwd:length() > 0.05 then
              fwd = fwd:normalized()
              local side = vec3(-fwd.y, fwd.x, 0)
              local function gp(x, y)
                local o = vec3(x, y, gw + 0.6)
                local okR, t = pcall(castRayStatic, o, vec3(0, 0, -1), 1.3)
                if okR and type(t) == 'number' and t < 1.29 then return vec3(x, y, o.z - t) end
              end
              local c = fp + fwd * 0.06
              local pa, pb, pc = gp(c.x - fwd.x * 0.1, c.y - fwd.y * 0.1), gp(c.x + fwd.x * 0.1, c.y + fwd.y * 0.1), gp(c.x + side.x * 0.08, c.y + side.y * 0.08)
              if pa and pb and pc and abs(pa.z - pb.z) < 0.08 and abs(pc.z - (pa.z + pb.z) * 0.5) < 0.06 then
                local nn = (pb - pa):cross(pc - pa)
                if nn.z < 0 then nn = nn * -1 end
                if nn:length() > 1e-6 then
                  nn = nn:normalized()
                  if nn.z >= math.cos(rad(BOT_FOOT_ALIGN_MAX)) then n = nn end
                end
              end
            end
          end
          w.footN[si] = n
        end
      end
      w.footNTurn = (w.footNTurn or 0) + 1
      -- (what was found, for the next frame's still feet)
      for si = 1, 2 do
        local fp, tp = w.footW[si], w.toeW and w.toeW[si]
        if fp and not keep[si] then
          RC[si] = { fx = fp.x, fy = fp.y, tx = tp and tp.x, ty = tp and tp.y, gw = gw, dz = dz[si], n = w.footN and w.footN[si] }
        end
      end
    end
    local k = 1 - math.exp(-(g.dt or 0.016) / 0.08)
    w.feetDzS = w.feetDzS or { 0, 0 }
    w.feetDzS[1] = w.feetDzS[1] + (t1 - w.feetDzS[1]) * k
    w.feetDzS[2] = w.feetDzS[2] + (t2 - w.feetDzS[2]) * k
    -- (each foot's ground normal, walker-local, eased the same way - flat when it can't be had)
    w.footNS = w.footNS or { vec3(0, 0, 1), (vec3(0, 0, 1)) }
    for si = 1, 2 do
      local nw = (t1 ~= 0 or t2 ~= 0 or w.footN) and w.footN and w.footN[si] or nil
      local nl = vec3(0, 0, 1)
      if nw and w.L and w.B then nl = vec3(nw:dot(w.L), nw:dot(w.B), nw:dot(w.U or vec3(0, 0, 1))) end
      if w.ko or w.climb or w.rest or w.onThing or g.airborne then nl = vec3(0, 0, 1) end
      local cur = w.footNS[si] + (nl - w.footNS[si]) * k
      w.footNS[si] = cur:length() > 1e-6 and cur:normalized() or vec3(0, 0, 1)
    end
    local f1, f2 = w.feetDzS[1], w.feetDzS[2]
    if abs(f1) + abs(f2) > 0.002 then
      local hipDrop = max(0, -min(f1, f2))
      hz = hz - hipDrop
      feetDz = { f1, f2, hip = hipDrop }
    end
  end
  if perfAdd then perfAdd('pose: ground under the feet', _pt2) end
  local _pt3 = perfT and perfT() or os.clock()
  -- something started / ended (a turn, a jump, getting up...): the new pose straight away, with
  -- the gap to the last pose shown laid over it and faded out (offset blending - the new motion
  -- isn't held back, nothing jumps; the old way, chasing the new pose, looked floaty)
  if w then
    -- (and any sudden jump in the animation itself - a switch a frame late, a clip cut - is
    -- caught the same way: a bone turned more than ~25 deg, or the hips moved 15 cm, in a frame)
    -- (not while climbing / vaulting: those switch by phase, and their clips really are that quick -
    -- a vault's spin turns the head 50 deg a frame; the walker moving under the hips isn't one either)
    -- GETTING UP FROM WHERE HE LIES: the get-up clip turned and moved as a whole - its hips on to the
    -- ragdoll's, tilt and roll and all - at its first frame, and that eased off as he rises; the blend
    -- below then only has his arms and legs to bring over (it used to swing his whole body round to the
    -- clip's way of lying, the hips in a fifth of a second)
    local ko_ = w.ko
    local ur = w.upRoot
    if ur and not (ko_ and ko_ == ur.ko and ko_.phase == 'up') then w.upRoot, ur = nil, nil end
    if not ur and GU_ROOT_ALIGN and ko_ and ko_.phase == 'up' and ko_.fromRag and not ko_.rootAligned
       and w.xfadeNew and w.lastQ and w.lastH and B.idx.Hips then
      ko_.rootAligned = true
      -- (the turn between the two bodies by where their hips and chest are - not the hips bone's own
      -- turn: the ragdoll's and the clips' hips bones needn't share a twist)
      local rw, rx, ry, rz = 1, 0, 0, 0
      local Fa, Fb = guBodyFrame(B, w.lastQ), guBodyFrame(B, Q)
      if Fa and Fb then rw, rx, ry, rz = guFrameTurn(Fa, Fb) end
      -- (too far apart to turn the clip on to him - it would swing round through itself: not turned, the
      -- whole of the difference blended out slowly instead)
      local turnDeg = math.deg(2 * math.acos(clampN(rw, -1, 1)))
      if turnDeg > GU_ROOT_MAX then
        log('I', logTag, string.format('Walker ragdoll: getting up - the clip %.0f deg from how he lies: not turned on to him, blended over %.1f s', turnDeg, GU_FAR_BLEND_T))
        rw, rx, ry, rz = 1, 0, 0, 0
        w.xfadeTotal = max(w.xfadeTotal or 0, GU_FAR_BLEND_T / 1.3)
      end
      local up_ = ko_.up
      ur = { ko = ko_, q = { rw, rx, ry, rz }, h = { w.lastH[1] - hx, w.lastH[2] - hy, w.lastH[3] - (g.groundZ + hz) },
             f0 = ko_.f, f1 = ko_.f + max(4, (up_.n - ko_.f) * GU_ROOT_FADE) }
      if ko_.fadeAt then ur.f1 = max(ko_.f + 2, min(ur.f1, ko_.fadeAt)) end     -- (walking / running off: eased off before it hands over)
      w.upRoot = ur
      log('I', logTag, string.format('Walker ragdoll: getting up from where he lies - the clip turned %.0f deg, moved %.2f m to him, eased off over %.1f s',
        math.deg(2 * math.acos(clampN(rw, -1, 1))), math.sqrt(ur.h[1] ^ 2 + ur.h[2] ^ 2 + ur.h[3] ^ 2),
        (ur.f1 - ur.f0) / (up_.fps * (up_.upRate or 1.25))))
    end
    if ur then
      local u = clampN((ko_.f - ur.f0) / max(1e-3, ur.f1 - ur.f0), 0, 1)
      local k = 1 - smooth(u)
      if k <= 1e-3 then w.upRoot = nil
      else
        local o = ur.q
        local ow, ox, oy, oz = 1 + (o[1] - 1) * k, o[2] * k, o[3] * k, o[4] * k
        local l = sqrt(ow * ow + ox * ox + oy * oy + oz * oz)
        ow, ox, oy, oz = ow / l, ox / l, oy / l, oz / l
        for bi = 1, B.n do
          local q = Q[bi]
          Q[bi] = qmulT(ow, ox, oy, oz, q[1], q[2], q[3], q[4])
        end
        hx, hy, hz = hx + ur.h[1] * k, hy + ur.h[2] * k, hz + ur.h[3] * k
      end
    end
    if not w.xfadeNew and not w.climb and w.rawQ and w.rawH and w.lastQ and w.lastH then
      local big = abs(hx - w.rawH[1]) + abs(hy - w.rawH[2]) + abs((g.groundZ + hz) - w.rawH[3]) > 0.15
      if not big then
        for bi = 1, B.n do
          local a, b = w.rawQ[bi], Q[bi]
          if abs(a[1] * b[1] + a[2] * b[2] + a[3] * b[3] + a[4] * b[4]) < 0.975 then big = true; break end
        end
      end
      if big then w.xfade, w.xfadeTotal, w.xfadeNew = 0.25, 0.25, true end
    end
    local raw = {}
    for bi = 1, B.n do raw[bi] = Q[bi] end
    w.rawQ, w.rawH = raw, { hx, hy, g.groundZ + hz }
    if (w.xfade or 0) > 0 and w.lastQ and w.lastH and w.xfadeNew then
      w.xfadeNew = nil
      local off = {}
      for bi = 1, B.n do
        local a, b = w.lastQ[bi], Q[bi]
        -- (the turn from the new to the old: old * inverse(new), the short way round)
        local ow, ox, oy, oz = qmul(a[1], a[2], a[3], a[4], b[1], -b[2], -b[3], -b[4])
        if ow < 0 then ow, ox, oy, oz = -ow, -ox, -oy, -oz end
        off[bi] = { ow, ox, oy, oz }
      end
      w.blendOff = { q = off, h = { w.lastH[1] - hx, w.lastH[2] - hy, w.lastH[3] - (g.groundZ + hz) }, t = 0, T = max(0.15, (w.xfadeTotal or 0.25) * 1.3),
                     slowLegs = w.upRoot and true or nil }        -- (getting up from where he lies: the legs eased over like the rest)
      -- (getting up from the ragdoll: his arms and legs brought over to the get-up evenly over GU_LIMB_BLEND_T -
      -- the usual blend does most of it in its first fifth of a second, which showed as a snap)
      if w.upRoot then w.blendOff.T, w.blendOff.even = max(w.blendOff.T, GU_LIMB_BLEND_T), true end
      w.xfade = 0
      w.replant = true                                              -- (the feet: planted afresh where the new animation has them)
    end
    local bo = w.blendOff
    if bo then
      bo.t = bo.t + (g.dt or 0.016)
      local u = clampN(bo.t / bo.T, 0, 1)
      local k = (1 - u) * (1 - u)                                       -- (eases off: quickest at first, gently to nothing)
      if bo.even then k = 1 - smooth(u) end                             -- (getting up: eased in and out, evenly)
      -- (the legs and hips over much quicker: a long morph of the legs - feet sliding into where the
      -- new animation has them - is what showed; the upper body keeps the smooth one)
      local uL = clampN(bo.t / min(bo.T, BOT_LEG_BLEND_T), 0, 1)
      local kL = (1 - uL) * (1 - uL)
      if not BOT_LEG_SET then
        BOT_LEG_SET = {}
        for _, nm in ipairs({ 'Hips', 'LeftUpLeg', 'LeftLeg', 'LeftFoot', 'LeftToeBase', 'RightUpLeg', 'RightLeg', 'RightFoot', 'RightToeBase' }) do
          if B.idx[nm] then BOT_LEG_SET[B.idx[nm]] = true end
        end
      end
      if u >= 1 then w.blendOff = nil
      else
        for bi = 1, B.n do
          local o, q = bo.q[bi], Q[bi]
          local kk = (BOT_LEG_SET[bi] and not bo.slowLegs) and kL or k
          local ow, ox, oy, oz = 1 + (o[1] - 1) * kk, o[2] * kk, o[3] * kk, o[4] * kk
          local l = sqrt(ow * ow + ox * ox + oy * oy + oz * oz)
          ow, ox, oy, oz = ow / l, ox / l, oy / l, oz / l
          Q[bi] = qmulT(ow, ox, oy, oz, q[1], q[2], q[3], q[4])
        end
        local kH = bo.slowLegs and k or kL
        hx = hx + bo.h[1] * kH
        hy = hy + bo.h[2] * kH
        hz = hz + bo.h[3] * kH
      end
    end
    local cp = {}
    for bi = 1, B.n do cp[bi] = Q[bi] end                          -- (the feet below replace entries, not change them)
    w.lastQ, w.lastH = cp, { hx, hy, g.groundZ + hz }
    w.hipsLocal = vec3(hx, hy, g.groundZ + hz + drop)   -- (where the climb code places hips: before the drop)
  end
  -- hit reaction: the upper body jolts the way he was pushed and springs back (a damped wobble),
  -- the head a bit more; staggering, the arms go out for balance
  local rc = w and w.react
  if rc and B.desc then
    local t = rc.t
    local ang = rc.amp * math.exp(-3.2 * t) * sin(min(t * 11, pi * 0.5) + max(0, t * 11 - pi * 0.5) * 0.9)
    local d = rc.dir
    local by = g.bodyYaw or 0                                     -- (push in the body's frame -> walker frame)
    local dx, dy = d.x * cos(by) - d.y * sin(by), d.x * sin(by) + d.y * cos(by)
    local ax, ay = -dy, dx                                        -- bend axis: up x push
    local function bendFrom(root, a)
      local hw, hs = cos(a * 0.5), sin(a * 0.5)
      for _, bi in ipairs(B.desc[root]) do
        local q = Q[bi]
        Q[bi] = qmulT(hw, ax * hs, ay * hs, 0, q[1], q[2], q[3], q[4])
      end
    end
    if B.idx.Spine then bendFrom(B.idx.Spine, ang) end
    if B.idx.Neck then bendFrom(B.idx.Neck, ang * 0.6) end
    local armsW = (rc.arms or 0) * math.exp(-1.6 * t) * clampN(t * 6, 0, 1)
    if armsW > 0.01 then
      for si, sd in ipairs({ 'Left', 'Right' }) do
        local ia = B.idx[sd .. 'Arm']
        if ia then
          local sgn = si == 1 and 1 or -1
          local a2 = -sgn * rad(55) * armsW                         -- (arms up and out, about the body's forward axis)
          local fx, fy = sin(by), -cos(by)
          local hw, hs = cos(a2 * 0.5), sin(a2 * 0.5)
          for _, bi in ipairs(B.desc[ia]) do
            local q = Q[bi]
            Q[bi] = qmulT(hw, fx * hs, fy * hs, 0, q[1], q[2], q[3], q[4])
          end
        end
      end
    end
  end
  if perfAdd then perfAdd('pose: offset blend', _pt3) end
  local _pt4 = perfT and perfT() or os.clock()
  -- bones from the hips out
  local H = {}
  -- (plain numbers: one new vector per bone, not three - this runs for every bone several times a frame)
  local parent, offs = B.parent, B.off
  local function fk(bi)
    local p = parent[bi]
    if p == 0 then H[bi] = vec3(hx, hy, g.groundZ + hz)
    else
      local q, v, hp = Q[p], offs[bi], H[p]
      local w_, x, y, z = q[1], q[2], q[3], q[4]
      local vx, vy, vz = v.x, v.y, v.z
      local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
      H[bi] = vec3(hp.x + vx + w_ * tx + (y * tz - z * ty), hp.y + vy + w_ * ty + (z * tx - x * tz), hp.z + vz + w_ * tz + (x * ty - y * tx))
    end
  end
  for bi = 1, B.n do fk(bi) end
  -- stride warping (16_mmatch mmWarpUpdate): each foot moved along the way he goes, its distance
  -- from under the hip scaled - longer strides for more speed than the clip has, shorter for less
  if mwp and mwp.a > 0.01 and abs(mwp.stride - 1) > 0.01 and w.v and not (w.ko or w.climb or w.rag or g.airborne) and not BOT_NO_WARP then
    local vl = vec3(w.v.x, w.v.y, 0)
    if vl:length() > 0.3 then
      local u = vl:normalized()
      local k = (mwp.stride - 1) * mwp.a
      for _, sd in ipairs({ 'Left', 'Right' }) do
        local iU, iK, iA, iT = B.idx[sd .. 'UpLeg'], B.idx[sd .. 'Leg'], B.idx[sd .. 'Foot'], B.idx[sd .. 'ToeBase']
        if iU and iK and iA then
          local Hp, K, A = H[iU], H[iK], H[iA]
          local along = (A - Hp):dot(u)
          local A2 = A + u * (along * k)
          local l1, l2 = B.off[iK]:length(), B.off[iA]:length()
          local pole = K - (Hp + A) * 0.5
          local byy = g.bodyYaw or 0
          local fwd = vec3(sin(byy), -cos(byy), 0)
          if pole:length() < 0.03 then pole = fwd end
          local K2 = solveIK(Hp, A2, l1, l2, pole:normalized(), fwd)
          if K2 then
            local q1 = Q[iU]
            local aw, ax, ay, az = qbetween(K - Hp, K2 - Hp)
            Q[iU] = qmulT(aw, ax, ay, az, q1[1], q1[2], q1[3], q1[4])
            local q2 = Q[iK]
            local bw, bx, by2, bz = qbetween(A - K, A2 - K2)
            Q[iK] = qmulT(bw, bx, by2, bz, q2[1], q2[2], q2[3], q2[4])
            fk(iK); fk(iA); if iT then fk(iT) end
          end
        end
      end
    end
  end
  if perfAdd then perfAdd('pose: bones (FK), stride', _pt4) end
  local _pt5 = perfT and perfT() or os.clock()
  -- the reaching arm (off a wall run): the arm on the side of what he's reaching for, out
  -- straight toward it
  -- in the air: the arms float up as he falls (the faster, the higher), eased in and out - no
  -- aiming at edges (that went to wherever a ray hit)
  if w and not w.climb and not w.ko and not BOT_NO_AIRARMS then
    local jw = w.jump
    local vz = w.vWorld and w.vWorld.z or 0
    local want = 0
    if g.airborne and not (jw and jw.own) then
      want = clampN((-vz - 0.5) / 7.0, 0, 1)
      if jw and jw.fallW then want = want * (1 - 0.7 * jw.fallW) end   -- (the falling loop flails them itself)
    end
    local dtA = g.dt or 0.016
    local cur = w.airArms or 0
    cur = cur + (want - cur) * (1 - math.exp(-dtA / (want > cur and 0.25 or 0.12)))
    w.airArms = cur
    if cur > 0.01 then
      local upV = vec3(0, 0, 1)
      for _, sd in ipairs({ 'Left', 'Right' }) do
        local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
        if iS and iE and iW then
          -- (the whole arm turned up about the shoulder, up to ~75 deg; the forearm a little more,
          -- elbows soft)
          local d = (H[iE] - H[iS])
          if d:length() > 1e-4 then
            d = d:normalized()
            local ax = d:cross(upV)
            if ax:length() > 1e-3 then
              ax = ax:normalized()
              local function turnDesc(bi, deg)
                local h = rad(deg) * cur * 0.5
                local c, s_ = cos(h), sin(h)
                for _, b2 in ipairs(B.desc[bi]) do
                  local q = Q[b2]
                  Q[b2] = qmulT(c, ax.x * s_, ax.y * s_, ax.z * s_, q[1], q[2], q[3], q[4])
                end
              end
              turnDesc(iS, BOT_AIRARMS_UP)
              turnDesc(iE, BOT_AIRARMS_ELBOW)
              for _, b2 in ipairs(B.desc[iS]) do fk(b2) end
            end
          end
        end
      end
    end
  end
  -- hanging and looking round (14_climb's cl.reach): the body follows the reaching arm and the head -
  -- the turn shared up the spine (lower back a little, chest most), the chest leaning out to that
  -- side and back off the wall; the hold on the edge is then put back on it below
  do
    local clr = w and w.climb
    local hr0 = clr and (clr.phase == 'hang' or clr.phase == 'wallup' or clr.phase == 'wallup2') and clr.reach
    if hr0 and hr0.w > 0.01 and hr0.dir and hr0.side and w.refPos and w.L and w.B and B.desc then
      local up = w.U or vec3(0, 0, 1)
      local dl = vec3(hr0.dir:dot(w.L), hr0.dir:dot(w.B), hr0.dir:dot(up))
      local k = smooth(clampN(hr0.w, 0, 1))
      local yawR = atan2(dl.x, -dl.y) - (g.bodyYaw or 0)
      while yawR > pi do yawR = yawR - 2 * pi end
      while yawR < -pi do yawR = yawR + 2 * pi end
      yawR = clampN(yawR, -rad(100), rad(100)) * k
      local by_ = g.bodyYaw or 0
      local fwd = vec3(sin(by_), -cos(by_), 0)                       -- (his front: into the wall)
      local side = hr0.side == 'Left' and 1 or -1
      for _, e in ipairs({ { 'Spine', 0.12, 0.25 }, { 'Spine1', 0.15, 0.35 }, { 'Spine2', 0.18, 0.4 } }) do
        local root = B.idx[e[1]]
        if root then
          -- (turned about the vertical, then leant out to the side - about his front - and back)
          local a = yawR * e[2]
          local hw, hs = cos(a * 0.5), sin(a * 0.5)
          local lean = -rad(BOT_HANG_LEAN) * k * e[3] * side            -- (about his front: + leans him to his right)
          local lw, ls = cos(lean * 0.5), sin(lean * 0.5)
          for _, bi in ipairs(B.desc[root]) do
            local q = Q[bi]
            local qw, qx, qy, qz = qmul(hw, 0, 0, hs, q[1], q[2], q[3], q[4])
            Q[bi] = qmulT(lw, fwd.x * ls, fwd.y * ls, 0, qw, qx, qy, qz)
          end
        end
      end
      -- (the hips swung a little out from under him toward that side)
      -- (not any more: it pulled the other hand off the edge, and the body was lifted to put it
      -- back - up and down as the camera went round)
      for bi = 1, B.n do fk(bi) end
    end
  end
  -- hanging / grabbing: the hands on the real edge - each one's grip moved to the ledge line where
  -- it is along it, just over the lip (the clip only has them about there)
  local cl = w and w.climb
  if cl and cl.L and w.refPos and w.L and w.B and not BOT_NO_HANDS then
    local ph, clip = cl.phase, cl.clip
    local wt = 0
    if ph == 'hang' or ph == 'f2b' then wt = 1
    elseif ph == 'grab' and clip then wt = smooth(clampN((cl.f - (clip.n - 10)) / 8, 0, 1))
    elseif ph == 'drop' and clip then wt = 1 - smooth(clampN((cl.f - ((clip.release or 15) - 6)) / 6, 0, 1))
    elseif ph == 'up' and clip and cl.fs and cl.fromHang then wt = 1 - smooth(clampN((cl.f - cl.fs) / 10, 0, 1))
    elseif ph == 'corner' then wt = 1
    elseif ph == 'hop' and clip then
      -- (off the old ledge, in the air, on to the new one)
      wt = max(1 - smooth(clampN(cl.f / 6, 0, 1)), smooth(clampN((cl.f - (clip.n - 12)) / 8, 0, 1)))
    elseif ph == 'down' and clip and cl.fEnd then wt = 1 - smooth(clampN((cl.f - cl.fEnd) / 12, 0, 1)) end
    if wt > 0.01 then
      local L_ = cl.L
      local up = w.U or vec3(0, 0, 1)
      local Lw = vec3(0, 0, 1):cross(L_.F)
      local function toLocal(p) local d = p - w.refPos; return vec3(d:dot(w.L), d:dot(w.B), d:dot(up)) end
      local function toWorld(v) return w.refPos + w.L * v.x + w.B * v.y + up * v.z end
      -- (the hang animations hold him a little low for his hands to be over the lip: the body
      -- lifted the shortfall, up to 25 cm)
      local lift = 0
      for _, sd in ipairs({ 'Left', 'Right' }) do
        local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
        if iS and iE and iW then
          local S, E, W = H[iS], H[iE], H[iW]
          local hw = toWorld(W)
          local tgtW = L_.E + Lw * (hw - L_.E):dot(Lw) + L_.F * BOT_GRIP_IN + vec3(0, 0, BOT_GRIP_UP)
          local T = toLocal(tgtW)
          local reach = ((E - S):length() + (W - E):length()) * 0.97
          local dxy = vec3(T.x - S.x, T.y - S.y, 0):length()
          if dxy < reach then
            local needZ = (T.z - S.z) - sqrt(reach * reach - dxy * dxy)
            if needZ > lift then lift = needZ end
          end
        end
      end
      lift = clampN(lift, 0, 0.25) * wt
      -- (looking round - an arm reaching out, the body turned and leant with it: the body not lifted
      -- any more than it was hanging still - it went up and down with the camera)
      local hrL = ph == 'hang' and cl.reach
      local reaching = hrL and (hrL.w or 0) > 0.01
      if reaching then lift = min(lift, w.handLiftRest or w.handLift or 0) end
      w.handLift = (w.handLift or 0) + (lift - (w.handLift or 0)) * (1 - math.exp(-(g.dt or 0.016) / 0.1))
      if not reaching then w.handLiftRest = w.handLift end
      lift = w.handLift
      if lift > 0.002 then
        hz = hz + lift
        for bi = 1, B.n do fk(bi) end
      end
      for _, sd in ipairs({ 'Left', 'Right' }) do
        local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
        if iS and iE and iW then
          local S, E, W = H[iS], H[iE], H[iW]
          local hw = toWorld(W)
          local along = (hw - L_.E):dot(Lw)
          local tgtW = L_.E + Lw * along + L_.F * BOT_GRIP_IN + vec3(0, 0, BOT_GRIP_UP)
          local wtS = wt
          local T = W + (toLocal(tgtW) - W) * wtS
          local l1, l2 = (E - S):length(), (W - E):length()
          if (T - S):length() < l1 + l2 + 0.45 then                    -- (way out of reach: leave it be; a bit: the arm straight toward it)
            local E2, W2 = solveIK(S, T, l1, l2, E - (S + W) * 0.5, vec3(0, 0, -1))
            if E2 and W2 then
              -- (the whole arm turned with it - hand and fingers too: left behind, the fingers
              -- showed as a second hand where the animation had them)
              local aw, ax, ay, az = qbetween(E - S, E2 - S)
              for _, bi in ipairs(B.desc[iS]) do local q = Q[bi]; Q[bi] = qmulT(aw, ax, ay, az, q[1], q[2], q[3], q[4]) end
              for _, bi in ipairs(B.desc[iS]) do fk(bi) end
              local E3, W3 = H[iE], H[iW]
              local bw, bx, by2, bz = qbetween(W3 - E3, W2 - E2)
              for _, bi in ipairs(B.desc[iE]) do local q = Q[bi]; Q[bi] = qmulT(bw, bx, by2, bz, q[1], q[2], q[3], q[4]) end
              for _, bi in ipairs(B.desc[iE]) do fk(bi) end
            end
          end
          -- the grip: the hand turned up the face (wrist just under the lip), the fingers hooked
          -- over the top - knuckles and fingers bent down on to it
          local i1, i2 = B.idx[sd .. 'HandMiddle1'], B.idx[sd .. 'HandMiddle2']
          if i1 and i2 then
            local Fl = vec3(L_.F:dot(w.L), L_.F:dot(w.B), L_.F:dot(up))
            local hd = H[i1] - H[iW]
            if hd:length() > 1e-4 then
              hd = hd:normalized()
              local want = (vec3(0, 0, 1) * cos(rad(12)) + Fl * sin(rad(12))):normalized()
              local aim = (hd + (want - hd) * wtS):normalized()
              local rw, rx, ry, rz = qbetween(hd, aim)
              for _, bi in ipairs(B.desc[iW]) do local q = Q[bi]; Q[bi] = qmulT(rw, rx, ry, rz, q[1], q[2], q[3], q[4]) end
              local ax = aim:cross(Fl)
              if ax:length() > 1e-3 then
                ax = ax:normalized()
                local function turn(bi, deg)
                  local h = rad(deg) * wtS * 0.5
                  local c, s_ = cos(h), sin(h)
                  local q = Q[bi]
                  Q[bi] = qmulT(c, ax.x * s_, ax.y * s_, ax.z * s_, q[1], q[2], q[3], q[4])
                end
                -- (the fingers hooked over the top: botHands, every finger)
                w.handGrip = w.handGrip or {}
                w.handGrip[sd] = wtS
              end
              for _, bi in ipairs(B.desc[iW]) do fk(bi) end
            end
          end
        end
      end
    end
  end
  -- flinching from a car about to hit him (botFlinchCheck): his top half only - chest leaning and
  -- turning away from it, hands up in front of his face (IK), head turned away, chin down - eased in
  -- fast, out slowly; his legs as the animation has them
  local fl = w and w.flinch
  if fl and w.refPos and w.L and w.B and not w.rag then
    local want = ((w.clock or 0) < (fl.until_ or 0)) and 1 or 0
    local dt_ = g.dt or 0.016
    fl.k = clampN(fl.k + (want > fl.k and dt_ / 0.12 or -dt_ / 0.4), 0, 1)
    if fl.k <= 0 and want == 0 then w.flinch = nil
    else
      local k = smooth(fl.k)
      local tw_ = fl.toward
      local tx, ty = tw_:dot(w.L), tw_:dot(w.B)                    -- (toward the car, walker frame: x left, y back)
      -- (chest: leaning away - about the axis up x away - and turned so the shoulder nearest it goes back)
      local ax, ay = ty, -tx                                         -- (up x (-toward))
      local function turnDesc(root, w_, x_, y_, z_)
        for _, bi in ipairs(B.desc[root]) do local q = Q[bi]; Q[bi] = qmulT(w_, x_, y_, z_, q[1], q[2], q[3], q[4]) end
      end
      local lean = rad(BOT_FLINCH_LEAN) * k
      -- (which way to turn: the shoulders square away from the car - toward its side means turning away)
      local by0 = g.bodyYaw or 0
      local side = atan2(tx, -ty) - by0                              -- (the car's bearing from his front, + to his left)
      while side > pi do side = side - 2 * pi end
      while side < -pi do side = side + 2 * pi end
      local twist = -clampN(side, -1, 1) * rad(BOT_FLINCH_TWIST) * k
      local iSp = B.idx.Spine1 or B.idx.Spine
      if iSp then
        turnDesc(iSp, cos(lean * 0.5), ax * sin(lean * 0.5), ay * sin(lean * 0.5), 0)
        turnDesc(iSp, cos(twist * 0.5), 0, 0, sin(twist * 0.5))
        for _, bi in ipairs(B.desc[iSp]) do fk(bi) end
      end
      -- (hands up in front of his face, a little toward the car - elbows down and out)
      local iHd = B.idx.Head
      if iHd then
        local Hh = H[iHd]
        local fwd = vec3(sin(by0), -cos(by0), 0)                    -- (his front, walker frame)
        local guard = (fwd * 0.6 + vec3(tx, ty, 0) * 0.5):normalized()
        for si, sd in ipairs({ 'Left', 'Right' }) do
          local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
          if iS and iE and iW then
            local S, E, W = H[iS], H[iE], H[iW]
            local l1, l2 = (E - S):length(), (W - E):length()
            local sideV = vec3(cos(by0), sin(by0), 0) * (si == 1 and 1 or -1)   -- (out to that side)
            local T0 = Hh + guard * 0.24 + sideV * 0.09 + vec3(0, 0, -0.04)
            local dT = T0 - S
            if dT:length() > (l1 + l2) * 0.97 then T0 = S + dT:normalized() * ((l1 + l2) * 0.97) end
            local T = W + (T0 - W) * k
            local pole = sideV * 0.5 + vec3(0, 0, -1)
            local E2, W2 = solveIK(S, T, l1, l2, pole, vec3(0, 0, -1))
            if E2 and W2 then
              local aw, ax2, ay2, az2 = qbetween(E - S, E2 - S)
              for _, bi in ipairs(B.desc[iS]) do local q = Q[bi]; Q[bi] = qmulT(aw, ax2, ay2, az2, q[1], q[2], q[3], q[4]) end
              for _, bi in ipairs(B.desc[iS]) do fk(bi) end
              local E3, W3 = H[iE], H[iW]
              local bw, bx, by2, bz = qbetween(W3 - E3, W2 - E2)
              for _, bi in ipairs(B.desc[iE]) do local q = Q[bi]; Q[bi] = qmulT(bw, bx, by2, bz, q[1], q[2], q[3], q[4]) end
              for _, bi in ipairs(B.desc[iE]) do fk(bi) end
            end
          end
        end
      end
      -- (head turned away from it, chin down)
      local iN = B.idx.Neck
      if iN then
        local yawAway = -clampN(side, -pi, pi)
        local hy = clampN(yawAway, -rad(BOT_FLINCH_HEAD), rad(BOT_FLINCH_HEAD)) * k
        turnDesc(iN, cos(hy * 0.5), 0, 0, sin(hy * 0.5))
        local rx, ry = cos(by0), sin(by0)                            -- (his left axis: chin down about it)
        local ch = rad(BOT_FLINCH_CHIN) * k
        turnDesc(iN, cos(ch * 0.5), rx * sin(ch * 0.5), ry * sin(ch * 0.5), 0)
        for _, bi in ipairs(B.desc[iN]) do fk(bi) end
      end
    end
  end
  -- (one arm reaching a walker-frame point with IK - eased by k from where the animation has the hand)
  local function armTo(sd, T0, k, pole)
    local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
    if not (iS and iE and iW) then return end
    local S, E, W = H[iS], H[iE], H[iW]
    local l1, l2 = (E - S):length(), (W - E):length()
    local dT = T0 - S
    if dT:length() > (l1 + l2) * 0.97 then T0 = S + dT:normalized() * ((l1 + l2) * 0.97) end
    local T = W + (T0 - W) * k
    local E2, W2 = solveIK(S, T, l1, l2, pole, vec3(0, 0, -1))
    if not (E2 and W2) then return end
    local aw, ax2, ay2, az2 = qbetween(E - S, E2 - S)
    for _, bi in ipairs(B.desc[iS]) do local q = Q[bi]; Q[bi] = qmulT(aw, ax2, ay2, az2, q[1], q[2], q[3], q[4]) end
    for _, bi in ipairs(B.desc[iS]) do fk(bi) end
    local E3, W3 = H[iE], H[iW]
    local bw, bx, by2, bz = qbetween(W3 - E3, W2 - E2)
    for _, bi in ipairs(B.desc[iE]) do local q = Q[bi]; Q[bi] = qmulT(bw, bx, by2, bz, q[1], q[2], q[3], q[4]) end
    for _, bi in ipairs(B.desc[iE]) do fk(bi) end
  end
  local function toLocal(P)
    local up = w.U or vec3(0, 0, 1)
    local d0 = P - w.refPos
    return vec3(d0:dot(w.L), d0:dot(w.B), d0:dot(up))
  end
  local function turnAll(root, aw, ax, ay, az)
    if not (root and B.desc[root]) then return end
    for _, bi in ipairs(B.desc[root]) do local q = Q[bi]; Q[bi] = qmulT(aw, ax, ay, az, q[1], q[2], q[3], q[4]) end
    for _, bi in ipairs(B.desc[root]) do fk(bi) end
  end
  -- BRACING against a car he's walking into (botBraceCheck): each hand out from its own shoulder on to the
  -- car's real body (its mesh: the side / boot / bonnet in front of that shoulder), elbows giving a little,
  -- leaning in on them - eased in as he nears it, out as he leaves, the hands' spots smoothed
  local br = w and w.brace
  if br and w.refPos and w.L and w.B and not w.rag and not BOT_NO_HANDS then
    local dt_ = g.dt or 0.016
    local want = br.want or 0
    br.k = clampN((br.k or 0) + clampN(want - (br.k or 0), -dt_ / 0.35, dt_ / 0.12), 0, 1)
    if br.k <= 0 and want <= 0 then w.brace = nil
    elseif br.car then
      local k = smooth(br.k)
      local car = br.car
      local by0 = g.bodyYaw or 0
      local lw = vec3(cos(by0), sin(by0), 0)                         -- (his left, walker frame)
      local up = w.U or vec3(0, 0, 1)
      local function toWorld(h) return w.refPos + w.L * h.x + w.B * h.y + up * h.z end
      local lwW = (w.L * lw.x + w.B * lw.y); lwW = vec3(lwW.x, lwW.y, 0):normalized()
      local iSp = B.idx.Spine1 or B.idx.Spine
      local iC = B.idx.Spine2 or iSp
      local chestW = iC and toWorld(H[iC]) or w.refPos
      local dir = car.dir
      br.Ts = br.Ts or {}
      local short = 0
      for si, sd in ipairs({ 'Left', 'Right' }) do
        local iS = B.idx[sd .. 'Arm']
        if iS then
          local sg = si == 1 and 1 or -1
          local S = toWorld(H[iS])
          -- (aimed: ahead of that shoulder, a bit low and a bit out)
          local A = S + dir * 0.1 + lwW * (0.06 * sg) + vec3(0, 0, -0.2)
          local T
          if vehMeshRay then
            -- (straight at the car from there: its side / back)
            local o = A - dir * 0.3
            local okR, t = pcall(vehMeshRay, car.id, o, dir, 1.3)
            if okR and t and t < 1.3 then T = o + dir * (t - 0.03) end
            -- (nothing that way at that height - over a boot / bonnet: his hand down on its top)
            local reachTo = T and (T - S):length() or 9
            if not T or reachTo > 0.62 then
              -- (just in past its edge: where its face is, found lower down - else its box's)
              local fo = A - dir * 0.3 + vec3(0, 0, -0.45)
              local okF, tf = pcall(vehMeshRay, car.id, fo, dir, 1.5)
              local edge = (okF and tf and tf < 1.5) and (fo + dir * tf) or boxNearest(car.c, car.axs, car.ex, A)
              local o2 = vec3(edge.x, edge.y, S.z + 0.3) + dir * 0.05
              local okD, t2 = pcall(vehMeshRay, car.id, o2, vec3(0, 0, -1), 1.3)
              if okD and t2 and t2 < 1.3 then
                local T2 = o2 + vec3(0, 0, -(t2 - 0.03))
                if (T2 - S):length() < reachTo then T = T2 end
              end
            end
          end
          if not T then T = boxNearest(car.c, car.axs, car.ex, A) end
          -- (each hand stays on its own side of him - never across in front of the other)
          local side = (T - chestW):dot(lwW) * sg
          if side < 0.06 then T = T + lwW * ((0.06 - side) * sg) end
          -- (smoothed: no jumping about as he moves or the aim crosses an edge)
          local P0 = br.Ts[sd]
          if P0 and (P0 - T):length() < 0.6 then T = P0 + (T - P0) * min(1, dt_ * 8) end
          br.Ts[sd] = T
          -- (how far short his arm is of it from where he stands)
          local iE, iW = B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
          if iE and iW then
            local armL = (H[iE] - H[iS]):length() + (H[iW] - H[iE]):length()
            short = max(short, (T - S):length() - armL * 0.95)
          end
        end
      end
      -- (leaning in to it - a little always, his weight on his hands; more if his arms are short of it)
      local lean = clampN(rad(BOT_BRACE_LEAN) + short / 0.5, 0, rad(30)) * k
      if iSp then turnAll(iSp, cos(lean * 0.5), lw.x * sin(lean * 0.5), lw.y * sin(lean * 0.5), 0) end
      for si, sd in ipairs({ 'Left', 'Right' }) do
        if br.Ts[sd] then armTo(sd, toLocal(br.Ts[sd]), k, lw * (0.6 * (si == 1 and 1 or -1)) + vec3(0, 0, -1)) end
      end
    end
  end
  -- AN EMOTE ON FOOT (22_emote: the middle finger): that arm up toward where the camera looks, the hand
  -- turned with its back to them, fingers up - over whatever he's doing (walking, running: the other arm
  -- swings on); a couple of jabs at them
  if emoteTick then pcall(emoteTick, w, g.dt or 0.016, g.bodyYaw) end
  local ea = w and w.emoteArm
  -- (each hand by its share: changing hands as the camera goes round - one comes down as the other goes up)
  for _, sd in ipairs({ 'Left', 'Right' }) do
  local kS = ea and (sd == 'Left' and ea.kL or ea.kR) or 0
  if ea and kS > 0.01 and w.refPos and w.L and w.B and not w.rag and not w.ko and not w.climb and not BOT_NO_HANDS then
    local iS, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'Hand']
    if iS and iW then
      local k = smooth(kS)
      local by0 = g.bodyYaw or 0
      local lw = vec3(cos(by0), sin(by0), 0)                         -- (his left, walker frame)
      local fw = vec3(sin(by0), -cos(by0), 0)                        -- (his front)
      local d = ea.dir
      -- (never reaching round behind him: at most out to his side)
      local ahead = d:dot(fw)
      if ahead < 0.1 then d = (d + fw * (0.1 - ahead)):normalized() end
      local sg = sd == 'Left' and 1 or -1
      local S = H[iS]
      -- (the arm out at them - EMOTE_FINGER_OUT ahead of that shoulder, EMOTE_FINGER_UP above it - the elbow a little
      -- bent, then the forearm tipped up EMOTE_FINGER_ELBOW_UP more at the elbow; each jab pushes it a few cm at them)
      local jb = ea.jab or 0
      local T = S + d * (EMOTE_FINGER_OUT + 0.04 * jb) + vec3(0, 0, EMOTE_FINGER_UP + 0.02 * jb) + lw * (EMOTE_FINGER_SIDE * sg)
      armTo(sd, T, k, lw * (0.8 * sg) + vec3(0, 0, -0.8))
      do
        local iE_ = B.idx[sd .. 'ForeArm']
        local eu = rad(EMOTE_FINGER_ELBOW_UP or 0) * k
        if iE_ and abs(eu) > 1e-4 then
          local fa0 = H[iW] - H[iE_]
          local axu = fa0:cross(vec3(0, 0, 1))
          if axu:length() > 1e-4 then
            axu = axu:normalized()
            turnAll(iE_, cos(eu * 0.5), axu.x * sin(eu * 0.5), axu.y * sin(eu * 0.5), axu.z * sin(eu * 0.5))
          end
        end
      end
      -- (the wrist: straight on the forearm, then turned about it - no more - so the palm faces him and the
      -- camera behind him, the back of the hand to them)
      local iE = B.idx[sd .. 'ForeArm']
      if iE then
        local E, Wr = H[iE], H[iW]
        local fa = (Wr - E); if fa:length() > 1e-4 then fa = fa:normalized() end
        local q = Q[iW]
        local hx, hy, hz = qcols(q[1], q[2], q[3], q[4])
        local fingerNow = (hx * sg):normalized()
        -- (the wrist bent so the fingers point up - a touch toward them - not along the forearm: the arm's out now)
        local fUp = (vec3(0, 0, 1) * 0.9 + d * 0.1):normalized()
        local aw, ax2, ay2, az2 = qbetween(fingerNow, (fingerNow + (fUp - fingerNow) * (k * EMOTE_FINGER_BEND)):normalized())
        for _, bi in ipairs(B.desc[iW]) do local qq = Q[bi]; Q[bi] = qmulT(aw, ax2, ay2, az2, qq[1], qq[2], qq[3], qq[4]) end
        for _, bi in ipairs(B.desc[iW]) do fk(bi) end
        q = Q[iW]
        hx, hy, hz = qcols(q[1], q[2], q[3], q[4])
        local ax = (hx * sg):normalized()
        local palm = hz * (EMOTE_PALM_SIGN or -1)
        local want = d * -1
        local pN, wN = palm - ax * palm:dot(ax), want - ax * want:dot(ax)
        if pN:length() > 1e-3 and wN:length() > 1e-3 then
          pN, wN = pN:normalized(), wN:normalized()
          local ang = math.atan2(ax:dot(pN:cross(wN)), pN:dot(wN))
          ang = clampN(ang, -2.2, 2.2) * k
          local h_ = ang * 0.5
          local sn = math.sin(h_)
          local cw, cx2, cy2, cz2 = math.cos(h_), ax.x * sn, ax.y * sn, ax.z * sn
          for _, bi in ipairs(B.desc[iW]) do local qq = Q[bi]; Q[bi] = qmulT(cw, cx2, cy2, cz2, qq[1], qq[2], qq[3], qq[4]) end
          for _, bi in ipairs(B.desc[iW]) do fk(bi) end
        end
        -- (THE SHOULDER TAKES SOME OF THE TURN: a hand turned that far round isn't all wrist - the elbow swings out
        -- round the shoulder-to-wrist line (the hand stays where it is, as it's turned) as far as takes most of the
        -- forearm's twist off the wrist, never past EMOTE_SWIVEL_MAX, never the elbow up over the shoulder; the
        -- twist left is shared up the forearm (botFrames' twist bone). Without it the forearm was wrung - a dog bone)
        if EMOTE_SWIVEL then
          local S0, W0 = H[iS], H[iW]
          local axw = W0 - S0
          local ah = B.off[iW]
          if axw:length() > 1e-4 and ah:length() > 1e-6 then
            axw, ah = axw:normalized(), ah:normalized()
            local hq = Q[iW]
            local function cost(ph)
              local cp, sp = cos(ph * 0.5), sin(ph * 0.5)
              local fw_, fx, fy, fz = qmul(cp, axw.x * sp, axw.y * sp, axw.z * sp, Q[iE][1], Q[iE][2], Q[iE][3], Q[iE][4])
              local rw, rx, ry, rz = qmul(fw_, -fx, -fy, -fz, hq[1], hq[2], hq[3], hq[4])
              local th = 2 * atan2(rx * ah.x + ry * ah.y + rz * ah.z, rw)
              if th > pi then th = th - 2 * pi elseif th < -pi then th = th + 2 * pi end
              local E2 = S0 + qrot(cp, axw.x * sp, axw.y * sp, axw.z * sp, H[iE] - S0)
              local c = th * th + EMOTE_SWIVEL_KEEP * ph * ph
              if E2.z > S0.z + 0.03 then c = c + ((E2.z - S0.z - 0.03) * 20) ^ 2 end
              return c
            end
            local mx = rad(EMOTE_SWIVEL_MAX)
            local best, bc = 0, cost(0)
            for ph = -mx, mx + 1e-6, rad(5) do local c = cost(ph); if c < bc then best, bc = ph, c end end
            for ph = best - rad(5), best + rad(5) + 1e-6, rad(1) do if abs(ph) <= mx then local c = cost(ph); if c < bc then best, bc = ph, c end end end
            -- (eased from frame to frame - the hand's turn moves as he walks: the elbow mustn't jump)
            local mem = w.emSwivel or {}
            w.emSwivel = mem
            local prev = mem[sd] or 0
            local dtS = g.dt or 0.016
            local ph = prev + clampN(best - prev, -rad(240) * dtS, rad(240) * dtS)
            mem[sd] = ph
            ph = ph * k
            if abs(ph) > 1e-4 then
              local cp, sp = cos(ph * 0.5), sin(ph * 0.5)
              Q[iS] = qmulT(cp, axw.x * sp, axw.y * sp, axw.z * sp, Q[iS][1], Q[iS][2], Q[iS][3], Q[iS][4])
              Q[iE] = qmulT(cp, axw.x * sp, axw.y * sp, axw.z * sp, Q[iE][1], Q[iE][2], Q[iE][3], Q[iE][4])
              fk(iE)
              for _, bi in ipairs(B.desc[iW]) do fk(bi) end
            end
          end
        end
      end
    end
  end
  end
  -- THE PISTOL (34_pistol): his right hand on its grip where the gun's held in the view (the reload / the shot
  -- moving it as their frames have it), the left on it too - standing, or reloading - its palm turned to the
  -- grip, the fingers round it; drawing it: up out of the holster at his right hip
  if pistolTargets and w and w.gun and w.refPos and w.L and w.B and not w.rag and not w.ko and not w.climb and not BOT_NO_HANDS then
    local okT, pt = pcall(pistolTargets, w, B, H, Q, g)
    -- (his arms as they are, kept: anything gone wrong in the arms' work - a NaN - and they're put back, not
    -- handed to the skinned character: one NaN in a bone and the whole model vanishes)
    local snapQ, snapH
    if okT and pt then
      snapQ, snapH = w.pistolSnapQ or {}, w.pistolSnapH or {}
      w.pistolSnapQ, w.pistolSnapH = snapQ, snapH
      for bi = 1, B.n do
        local q = Q[bi]
        if q then local c = snapQ[bi] or {}; c[1], c[2], c[3], c[4] = q[1], q[2], q[3], q[4]; snapQ[bi] = c end
        snapH[bi] = H[bi]
      end
    end
    if okT and pt then
      local by0 = g.bodyYaw or 0
      local lw = vec3(cos(by0), sin(by0), 0)
      local function qpow(aw, ax, ay, az, k)       -- (a share k of a turn)
        aw = clampN(aw, -1, 1)
        local th = 2 * math.acos(aw)
        local s_ = sqrt(max(0, 1 - aw * aw))
        if s_ < 1e-6 then return 1, 0, 0, 0 end
        local h_ = th * k * 0.5
        local sn = sin(h_) / s_
        return cos(h_), ax * sn, ay * sn, az * sn
      end
      local function palmOf(sd)
        local iW, iM, iI, iP = B.idx[sd .. 'Hand'], B.idx[sd .. 'HandMiddle1'], B.idx[sd .. 'HandIndex1'], B.idx[sd .. 'HandPinky1']
        if not (iW and iM and iI and iP) then return nil end
        local a = (H[iM] - H[iW]):normalized()
        local b = H[iP] - H[iI]; b = (b - a * b:dot(a)):normalized()
        return a, b, a:cross(b), iW
      end
      for _, sd in ipairs({ 'Right', 'Left' }) do
        local T = pt[sd]
        if T and T.k > 0.001 then
          local k = smooth(T.k)
          local sg = sd == 'Left' and 1 or -1
          armTo(sd, T.o, k, lw * (0.7 * sg) + vec3(0, 0, -1))
          local a0, b0, _, iW = palmOf(sd)
          if a0 then
            -- (the palm: its wrist-to-knuckles way first, then rolled about it)
            local qw_, qx_, qy_, qz_ = qbetween(a0, T.a)
            turnAll(iW, qpow(qw_, qx_, qy_, qz_, k))
            local a1, b1 = palmOf(sd)
            local bT = T.b - a1 * T.b:dot(a1)
            if bT:length() > 1e-4 then
              bT = bT:normalized()
              local ang = atan2(a1:dot(b1:cross(bT)), b1:dot(bT)) * k
              turnAll(iW, cos(ang * 0.5), a1.x * sin(ang * 0.5), a1.y * sin(ang * 0.5), a1.z * sin(ang * 0.5))
            end
            -- (the fingers: each segment the way the animation has it - botHands, after its own curl)
          end
        end
        -- (the fingers round the grip once it's in his hand - the drawing animation's hand too)
        if T and T.f and (T.fk or T.k) > 0.001 then
          w.gunHands = w.gunHands or {}
          w.gunHands[sd] = { f = T.f, k = smooth(T.fk or T.k) }
        end
      end
      local bad = false
      for bi = 1, B.n do
        local q, h = Q[bi], H[bi]
        if (q and (q[1] ~= q[1] or q[2] ~= q[2] or q[3] ~= q[3] or q[4] ~= q[4])) or (h and (h.x ~= h.x or h.y ~= h.y or h.z ~= h.z)) then bad = true; break end
      end
      if bad then
        for bi = 1, B.n do
          local c = snapQ[bi]
          if c then Q[bi] = { c[1], c[2], c[3], c[4] } end
          H[bi] = snapH[bi]
        end
        w.gunHands = nil
        w.pistolNaN = (w.pistolNaN or 0) + 1
        if w.pistolNaN == 1 or w.pistolNaN % 120 == 0 then log('W', logTag, 'Pistol: the arms came out wrong (a NaN) - put back (' .. w.pistolNaN .. ' times)') end
      end
    end
  end
  -- REACHING OUT (44_use): his hand to a car's control he's working from outside - a door handle, the trunk
  if useHandTargets and w and w.reach and w.refPos and w.L and w.B and not w.rag and not w.ko and not BOT_NO_HANDS then
    local okT, ht = pcall(useHandTargets, w)
    if okT and ht then
      local snapQ, snapH = {}, {}
      for bi = 1, B.n do local q = Q[bi]; if q then snapQ[bi] = { q[1], q[2], q[3], q[4] } end; snapH[bi] = H[bi] end
      local by0 = g.bodyYaw or 0
      local lw = vec3(cos(by0), sin(by0), 0)
      local function part(aw, ax, ay, az, k)                       -- (a share k of a turn)
        aw = clampN(aw, -1, 1)
        local s_ = sqrt(max(0, 1 - aw * aw))
        if s_ < 1e-6 then return 1, 0, 0, 0 end
        local h_ = 2 * math.acos(aw) * k * 0.5
        local sn = sin(h_) / s_
        return cos(h_), ax * sn, ay * sn, az * sn
      end
      for _, sd in ipairs({ 'Left', 'Right' }) do
        local T = ht[sd]
        if T and T.k > 0.001 then
          local k = smooth(T.k)
          local sg = sd == 'Left' and 1 or -1
          armTo(sd, T.o, k, lw * (0.9 * sg) + vec3(0, 0, -0.6))
          local iW, iM, iI, iP = B.idx[sd .. 'Hand'], B.idx[sd .. 'HandMiddle1'], B.idx[sd .. 'HandIndex1'], B.idx[sd .. 'HandPinky1']
          if iW and iM then
            local a0 = (H[iM] - H[iW]):normalized()
            local tw_, tx_, ty_, tz_ = qbetween(a0, T.a)                  -- (all four - a call in the middle of the arguments gives only one)
            turnAll(iW, part(tw_, tx_, ty_, tz_, k))
            if iI and iP then
              local a1 = (H[iM] - H[iW]):normalized()
              local b1 = H[iP] - H[iI]; b1 = (b1 - a1 * b1:dot(a1)):normalized()
              local bT = T.b - a1 * T.b:dot(a1)
              if bT:length() > 1e-4 then
                bT = bT:normalized()
                local ang = atan2(a1:dot(b1:cross(bT)), b1:dot(bT)) * k
                turnAll(iW, cos(ang * 0.5), a1.x * sin(ang * 0.5), a1.y * sin(ang * 0.5), a1.z * sin(ang * 0.5))
              end
            end
          end
        end
      end
      -- (anything gone wrong - a NaN - and his arms are put back as the clips had them)
      for bi = 1, B.n do
        local q, h = Q[bi], H[bi]
        if (q and (q[1] ~= q[1] or q[2] ~= q[2] or q[3] ~= q[3] or q[4] ~= q[4])) or (h and (h.x ~= h.x or h.y ~= h.y or h.z ~= h.z)) then
          for bj = 1, B.n do local c = snapQ[bj]; if c then Q[bj] = { c[1], c[2], c[3], c[4] } end; H[bj] = snapH[bj] end
          break
        end
      end
    end
  end
  -- POINTING (22_emote's point): over the clip's own point, its arm aimed at what the camera's looking at -
  -- his chest and head turned toward it first, the arm almost straight from the shoulder to it, the index
  -- finger along it, the palm down; never round behind him (at most out to his side, as the finger)
  local pa = w and w.pointAim
  if pa and pa.P and w.refPos and w.L and w.B and not w.rag and not w.ko and not w.climb and not BOT_NO_HANDS then
    local by0 = g.bodyYaw or 0
    local lw = vec3(cos(by0), sin(by0), 0)
    local fw = vec3(sin(by0), -cos(by0), 0)
    local T = toLocal(pa.P)
    local kMax = max(pa.kL or 0, pa.kR or 0)
    -- (the chest, then the head, toward it - about the upright, within limits)
    local iC, iN = B.idx.Spine2, B.idx.Neck
    local function yawTo(from)
      local d = T - from; d = vec3(d.x, d.y, 0)
      if d:length() < 1e-3 then return 0 end
      d = d:normalized()
      return math.atan2(fw:cross(d).z, fw:dot(d))
    end
    if iC and kMax > 0.01 then
      local a0 = clampN(yawTo(H[iC]), -rad(100), rad(100))
      local ac = clampN(a0 * EMOTE_AIM_CHEST, -rad(35), rad(35)) * smooth(kMax)
      if abs(ac) > 1e-4 then turnAll(B.idx.Spine1 or iC, cos(ac * 0.5), 0, 0, sin(ac * 0.5)) end
      if iN then
        local ah = clampN((yawTo(H[iN]) - 0) * EMOTE_AIM_HEAD, -rad(60), rad(60)) * smooth(kMax)
        -- (and down / up at it)
        local dN = T - H[iN]
        local hz_ = vec3(dN.x, dN.y, 0):length()
        local pitch = clampN(math.atan2(dN.z, max(0.1, hz_)), -rad(35), rad(30)) * 0.6 * smooth(kMax)
        if abs(ah) > 1e-4 then turnAll(iN, cos(ah * 0.5), 0, 0, sin(ah * 0.5)) end
        if abs(pitch) > 1e-4 then
          local yawN = by0 + ah
          local lN = vec3(cos(yawN), sin(yawN), 0)
          turnAll(iN, cos(-pitch * 0.5), lN.x * sin(-pitch * 0.5), lN.y * sin(-pitch * 0.5), 0)
        end
      end
    end
    for _, sd in ipairs({ 'Left', 'Right' }) do
      local kS = sd == 'Left' and (pa.kL or 0) or (pa.kR or 0)
      local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
      if kS > 0.01 and iS and iE and iW then
        local k = smooth(kS)
        local sg = sd == 'Left' and 1 or -1
        local S = H[iS]
        local d = T - S
        if d:length() < 0.05 then d = fw end
        d = d:normalized()
        -- (never round behind him: at most out to his side)
        local ahead = d:dot(fw)
        if ahead < 0.1 then d = (d + fw * (0.1 - ahead)):normalized() end
        local reach = ((H[iE] - S):length() + (H[iW] - H[iE]):length()) * 0.96
        armTo(sd, S + d * reach, k, lw * (0.4 * sg) + vec3(0, 0, -1))
        -- (the hand on along the forearm, its fingers pointing the way, the palm turned down)
        local E, Wr = H[iE], H[iW]
        local fa = Wr - E
        if fa:length() > 1e-4 then fa = fa:normalized() end
        local q = Q[iW]
        local hx, hy, hz = qcols(q[1], q[2], q[3], q[4])
        local fingerNow = (hx * sg):normalized()
        local aw, ax2, ay2, az2 = qbetween(fingerNow, (fingerNow + (d - fingerNow) * k):normalized())
        for _, bi in ipairs(B.desc[iW]) do local qq = Q[bi]; Q[bi] = qmulT(aw, ax2, ay2, az2, qq[1], qq[2], qq[3], qq[4]) end
        for _, bi in ipairs(B.desc[iW]) do fk(bi) end
        q = Q[iW]
        hx, hy, hz = qcols(q[1], q[2], q[3], q[4])
        local ax = (hx * sg):normalized()
        local palm = hz * (EMOTE_PALM_SIGN or -1)
        local want = vec3(0, 0, -1)
        local pN, wN = palm - ax * palm:dot(ax), want - ax * want:dot(ax)
        if pN:length() > 1e-3 and wN:length() > 1e-3 then
          pN, wN = pN:normalized(), wN:normalized()
          local ang = math.atan2(ax:dot(pN:cross(wN)), pN:dot(wN)) * k
          local h_ = ang * 0.5
          local sn = math.sin(h_)
          local cw, cx2, cy2, cz2 = math.cos(h_), ax.x * sn, ax.y * sn, ax.z * sn
          for _, bi in ipairs(B.desc[iW]) do local qq = Q[bi]; Q[bi] = qmulT(cw, cx2, cy2, cz2, qq[1], qq[2], qq[3], qq[4]) end
          for _, bi in ipairs(B.desc[iW]) do fk(bi) end
        end
      end
    end
  end
  -- THE CAMERA DIVE (25_sdive): both arms out toward where the camera looks, the head turned to it
  if w and w.sdPose and sdiveAim and not BOT_NO_HANDS then
    local okA, eA = pcall(sdiveAim, B, H, Q, w, g, fk, armTo, turnAll)
    if not okA and (w.sdAimErrT or -9) < (w.clock or 0) - 5 then w.sdAimErrT = w.clock or 0; log('W', logTag, 'Camera dive arms: ' .. tostring(eA)) end
  end
  -- LIMPING (botLimpUpdate): leaning over the hurt side, dipping when that foot takes his weight, a hand
  -- held on that hip - wearing off
  local lp = w and w.limp
  if lp and (lp.k or 0) > 0.01 and w.refPos and w.L and w.B and not w.rag and not w.ko then
    -- (eased in as it starts - the get-up's end: the hand went to the hip in one frame, the arm snapping)
    local k = lp.k * smooth(clampN((lp.t or 0) / BOT_LIMP_IN, 0, 1))
    local by0 = g.bodyYaw or 0
    local lw = vec3(cos(by0), sin(by0), 0)
    local fw = vec3(sin(by0), -cos(by0), 0)
    local sgn = lp.side == 'l' and 1 or -1                           -- (+: the hurt side is his left)
    -- (that foot down: phase 0..0.5 the left)
    local ph = (w.phase or 0) % 1
    local onIt = (lp.side == 'l') == (ph < 0.5)
    local within = (ph % 0.5) / 0.5
    local dip = onIt and sin(within * pi) or 0
    local roll = rad(4 + 7 * dip) * k * sgn                          -- (over to the hurt side)
    local fwd = rad(5 + 4 * dip) * k                                 -- (a little hunched)
    local iSp = B.idx.Spine or B.idx.Spine1
    if iSp then
      -- (roll: about his front axis, lowering the hurt side; hunch: about his left axis)
      turnAll(iSp, cos(-roll * 0.5), fw.x * sin(-roll * 0.5), fw.y * sin(-roll * 0.5), 0)
      turnAll(iSp, cos(fwd * 0.5), lw.x * sin(fwd * 0.5), lw.y * sin(fwd * 0.5), 0)
    end
    -- (a hand on that hip)
    local sd = lp.side == 'l' and 'Left' or 'Right'
    local iU = B.idx[sd .. 'UpLeg']
    if iU and not BOT_NO_HANDS then
      local T0 = H[iU] + lw * (0.1 * sgn) + fw * 0.04 + vec3(0, 0, 0.02)
      armTo(sd, T0, smooth(clampN(k * 1.6, 0, 1)) * 0.85, lw * (0.6 * sgn) + fw * -0.4)
    end
  end
  -- getting into / out of a car (19_car): one hand on the real door - its handle, then pushing /
  -- pulling it shut - wherever the car's door actually is (the clip only has it about there)
  local clc = w and w.climb
  if clc and clc.phase == 'car' and clc.handTgt and (clc.handW or 0) > 0.01 and w.refPos and w.L and w.B and not BOT_NO_HANDS then
    local up = w.U or vec3(0, 0, 1)
    local d0 = clc.handTgt - w.refPos
    local tl = vec3(d0:dot(w.L), d0:dot(w.B), d0:dot(up))
    local sd = clc.handSide or 'Left'
    local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
    if iS and iE and iW then
      local S, E, W = H[iS], H[iE], H[iW]
      -- (where the animation has the hand - the door is pushed / pulled after it, 19_car)
      clc.handAnimW = w.refPos + w.L * W.x + w.B * W.y + up * W.z
      local l1, l2 = (E - S):length(), (W - E):length()
      -- (the door swung out of his reach: the hand lets it go rather than the arm stretching after it)
      local far = (tl - S):length() - (l1 + l2)
      local hw_ = clc.handW * clampN(1 - far / 0.2, 0, 1)
      local T = W + (tl - W) * hw_
      local dT = T - S
      local dl = dT:length()
      if dl > (l1 + l2) * 0.98 then T = S + dT * ((l1 + l2) * 0.98 / dl) end   -- (out of reach: the arm straight toward it)
      local E2, W2 = solveIK(S, T, l1, l2, E - (S + W) * 0.5, vec3(0, 0, -1))
      if E2 and W2 then
        local aw, ax, ay, az = qbetween(E - S, E2 - S)
        for _, bi in ipairs(B.desc[iS]) do local q = Q[bi]; Q[bi] = qmulT(aw, ax, ay, az, q[1], q[2], q[3], q[4]) end
        for _, bi in ipairs(B.desc[iS]) do fk(bi) end
        local E3, W3 = H[iE], H[iW]
        local bw, bx, by2, bz = qbetween(W3 - E3, W2 - E2)
        for _, bi in ipairs(B.desc[iE]) do local q = Q[bi]; Q[bi] = qmulT(bw, bx, by2, bz, q[1], q[2], q[3], q[4]) end
        for _, bi in ipairs(B.desc[iE]) do fk(bi) end
      end
      -- (the hand flat on the door, not through it: fingers that would go in turned back along its face)
      local iF = B.idx[sd .. 'HandMiddle2'] or B.idx[sd .. 'HandMiddle1']
      if iF and clc.handSurf and clc.handN and hw_ > 0.05 then
        local dS = clc.handSurf - w.refPos
        local sl = vec3(dS:dot(w.L), dS:dot(w.B), dS:dot(up))
        local nl = vec3(clc.handN:dot(w.L), clc.handN:dot(w.B), clc.handN:dot(up))
        local Wp, Fp = H[iW], H[iF]
        local fd = Fp - Wp
        local fl = fd:length()
        local pen = 0.015 - (Fp - sl):dot(nl)
        if fl > 1e-3 and pen > 0 then
          local fd2 = (fd + nl * pen * hw_)
          fd2 = fd2:normalized() * fl
          local rw, rx, ry, rz = qbetween(fd, fd2)
          for _, bi in ipairs(B.desc[iW]) do local q = Q[bi]; Q[bi] = qmulT(rw, rx, ry, rz, q[1], q[2], q[3], q[4]) end
          for _, bi in ipairs(B.desc[iW]) do fk(bi) end
        end
      end
    end
  end
  -- getting in / out: neither hand through the car's door - each kept on his side of it (its inside
  -- face, or its outside skin, by which side his shoulder is), wherever the animation would take it
  -- through; the fingers turned back along the face
  local cdr = clc and clc.phase == 'car' and clc.door
  if cdr and w.refPos and w.L and w.B and not BOT_NO_HANDS then
    local up = w.U or vec3(0, 0, 1)
    local function toL(v) return vec3(v:dot(w.L), v:dot(w.B), v:dot(up)) end
    local function toWp(h) return w.refPos + w.L * h.x + w.B * h.y + up * h.z end
    local len = CAR_DOOR_LEN or 1.05
    local dt_ = g.dt or 0.016
    clc.doorPush = clc.doorPush or {}
    for _, sd in ipairs({ 'Left', 'Right' }) do
      local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
      local iF = B.idx[sd .. 'HandMiddle3'] or B.idx[sd .. 'HandMiddle2']
      if iS and iE and iW then
        local outside = (toWp(H[iS]) - cdr.o):dot(cdr.n) > cdr.thick * 0.5
        local faceW = outside and (cdr.o + cdr.n * cdr.thick) or cdr.o      -- (the face on his side)
        local nW = outside and cdr.n or (cdr.n * -1)                       -- (out of it, toward him)
        -- (how far a point is in past that face - only where the door is)
        local function depth(bi, m)
          local h = bi and H[bi]
          if not h then return 0 end
          local p = toWp(h)
          local a = (p - cdr.latch):dot(cdr.u * -1)
          if a < -0.03 or a > len or p.z < cdr.zlo or p.z > cdr.zhi then return 0 end
          local sIn = -(p - faceW):dot(nW)
          if sIn < -m or sIn > cdr.thick + 0.08 then return 0 end
          return sIn + m
        end
        local need = max(0, depth(iW, CAR_DOOR_HAND_M or 0.04), depth(iF, CAR_DOOR_FING_M or 0.015))
        local cur = clc.doorPush[sd] or 0
        if need >= cur then cur = need else cur = cur + (need - cur) * (1 - math.exp(-dt_ / 0.12)) end   -- (out at once; let go easily)
        clc.doorPush[sd] = cur
        if cur > 0.003 then
          local nl = toL(nW)
          local S_, E, W = H[iS], H[iE], H[iW]
          local l1, l2 = (E - S_):length(), (W - E):length()
          local T = W + nl * cur
          local dT = T - S_
          local dl = dT:length()
          if dl > (l1 + l2) * 0.98 then T = S_ + dT * ((l1 + l2) * 0.98 / dl) end
          local E2, W2 = solveIK(S_, T, l1, l2, E - (S_ + W) * 0.5, vec3(0, 0, -1))
          if E2 and W2 then
            local aw, ax, ay, az = qbetween(E - S_, E2 - S_)
            for _, bi in ipairs(B.desc[iS]) do local q = Q[bi]; Q[bi] = qmulT(aw, ax, ay, az, q[1], q[2], q[3], q[4]) end
            for _, bi in ipairs(B.desc[iS]) do fk(bi) end
            local E3, W3 = H[iE], H[iW]
            local bw, bx, by2, bz = qbetween(W3 - E3, W2 - E2)
            for _, bi in ipairs(B.desc[iE]) do local q = Q[bi]; Q[bi] = qmulT(bw, bx, by2, bz, q[1], q[2], q[3], q[4]) end
            for _, bi in ipairs(B.desc[iE]) do fk(bi) end
          end
          -- (fingers still in: the hand turned back along the face)
          if iF and H[iF] then
            local fl_ = toL(faceW - w.refPos)
            local Wp, Fp = H[iW], H[iF]
            local fd = Fp - Wp
            local fln = fd:length()
            local pen = (CAR_DOOR_FING_M or 0.015) - (Fp - fl_):dot(nl)
            if fln > 1e-3 and pen > 0 and pen < 0.25 then
              local fd2 = (fd + nl * pen):normalized() * fln
              local rw, rx, ry, rz = qbetween(fd, fd2)
              for _, bi in ipairs(B.desc[iW]) do local q = Q[bi]; Q[bi] = qmulT(rw, rx, ry, rz, q[1], q[2], q[3], q[4]) end
              for _, bi in ipairs(B.desc[iW]) do fk(bi) end
            end
          end
        end
      end
    end
  end
  -- getting in / out: a foot outside the car kept on the ground - the seat-height warp lowers him as he
  -- rises out of the seat, which took a planted foot down through it; the leg bent up to it instead, the
  -- foot as the animation turns it
  if clc and clc.phase == 'car' and clc.S and w.refPos and w.L and w.B then
    local S_ = clc.S
    local up = w.U or vec3(0, 0, 1)
    local function toWp(h) return w.refPos + w.L * h.x + w.B * h.y + up * h.z end
    local upL = vec3(up:dot(w.L), up:dot(w.B), up:dot(up))
    for _, sd in ipairs({ 'Left', 'Right' }) do
      local iU, iK, iA, iT = B.idx[sd .. 'UpLeg'], B.idx[sd .. 'Leg'], B.idx[sd .. 'Foot'], B.idx[sd .. 'ToeBase']
      if iU and iK and iA and iT then
        local toeW, ankW = toWp(H[iT]), toWp(H[iA])
        if (toeW - S_.hips):dot(S_.side) > (CAR_FOOT_OUT or 0.45) then
          local need = (S_.ground + 0.033) - min(toeW.z, ankW.z - 0.06)
          if need > 0.002 then
            local Hp, Kn, An = H[iU], H[iK], H[iA]
            local l1, l2 = (Kn - Hp):length(), (An - Kn):length()
            local T = An + upL * need
            local dT = T - Hp
            local dl = dT:length()
            if dl > (l1 + l2) * 0.995 then T = Hp + dT * ((l1 + l2) * 0.995 / dl) end
            -- (the foot's own turn kept: its and its toes' as they are now)
            local keep = {}
            for _, bi in ipairs(B.desc[iA]) do local q = Q[bi]; keep[bi] = { q[1], q[2], q[3], q[4] } end
            local K2, A2 = solveIK(Hp, T, l1, l2, Kn - (Hp + An) * 0.5, vec3(0, -1, 0))
            if K2 and A2 then
              local aw, ax, ay, az = qbetween(Kn - Hp, K2 - Hp)
              for _, bi in ipairs(B.desc[iU]) do local q = Q[bi]; Q[bi] = qmulT(aw, ax, ay, az, q[1], q[2], q[3], q[4]) end
              for _, bi in ipairs(B.desc[iU]) do fk(bi) end
              local K3, A3 = H[iK], H[iA]
              local bw, bx, by2, bz = qbetween(A3 - K3, A2 - K2)
              for _, bi in ipairs(B.desc[iK]) do local q = Q[bi]; Q[bi] = qmulT(bw, bx, by2, bz, q[1], q[2], q[3], q[4]) end
              for _, bi in ipairs(B.desc[iK]) do fk(bi) end
              for bi, q in pairs(keep) do Q[bi] = q end
              for _, bi in ipairs(B.desc[iA]) do fk(bi) end
            end
          end
        end
      end
    end
  end
  -- hanging and looking round: the arm on that side off the edge, reaching out the camera's way
  -- (14_climb's cl.reach); the head turned with it
  local hr = cl and (cl.phase == 'hang' or cl.phase == 'wallup' or cl.phase == 'wallup2') and cl.reach
  if hr and hr.w > 0.01 and hr.dir and hr.side and w.refPos and w.L and w.B then
    local up = w.U or vec3(0, 0, 1)
    local dl = vec3(hr.dir:dot(w.L), hr.dir:dot(w.B), hr.dir:dot(up))
    local k = smooth(clampN(hr.w, 0, 1))
    local sd = hr.side
    local iS, iE, iW = B.idx[sd .. 'Arm'], B.idx[sd .. 'ForeArm'], B.idx[sd .. 'Hand']
    if iS and iE and iW then
      local S, E, W = H[iS], H[iE], H[iW]
      local l1, l2 = (E - S):length(), (W - E):length()
      local T0 = S + dl * ((l1 + l2) * 0.93)
      local T = W + (T0 - W) * k
      local E2, W2 = solveIK(S, T, l1, l2, (E - (S + W) * 0.5) + vec3(0, 0, -0.05), vec3(0, 0, -1))
      if E2 and W2 then
        local q1 = Q[iS]
        local aw, ax, ay, az = qbetween(E - S, E2 - S)
        Q[iS] = qmulT(aw, ax, ay, az, q1[1], q1[2], q1[3], q1[4])
        for _, bi in ipairs(B.desc[iS]) do if bi ~= iS then local q = Q[bi]; Q[bi] = qmulT(aw, ax, ay, az, q[1], q[2], q[3], q[4]) end end
        for _, bi in ipairs(B.desc[iS]) do fk(bi) end
        local E3, W3 = H[iE], H[iW]
        local bw, bx, by2, bz = qbetween(W3 - E3, W2 - E2)
        for _, bi in ipairs(B.desc[iE]) do local q = Q[bi]; Q[bi] = qmulT(bw, bx, by2, bz, q[1], q[2], q[3], q[4]) end
        for _, bi in ipairs(B.desc[iE]) do fk(bi) end
      end
    end
    -- (the head looks that way too - up to ~70 deg round, about the vertical)
    local iN, iHd = B.idx.Neck, B.idx.Head
    if iN and iHd then
      local fw = H[iHd] - H[iN]
      local hy = atan2(dl.x, -dl.y) - (g.bodyYaw or 0)
      while hy > pi do hy = hy - 2 * pi end
      while hy < -pi do hy = hy + 2 * pi end
      local a = clampN(hy, -rad(70), rad(70)) * k
      for _, e in ipairs({ { iN, 0.4 }, { iHd, 0.6 } }) do
        local hw, hs = cos(a * e[2] * 0.5), sin(a * e[2] * 0.5)
        for _, bi in ipairs(B.desc[e[1]]) do local q = Q[bi]; Q[bi] = qmulT(hw, 0, 0, hs, q[1], q[2], q[3], q[4]) end
      end
      for _, bi in ipairs(B.desc[iN]) do fk(bi) end
    end
  end
  if perfAdd then perfAdd('pose: arms, hands, hang', _pt5) end
  local _pt6 = perfT and perfT() or os.clock()
  -- feet: held on the ground while down - where they stand and which way they point - carried
  -- back as the walker moves / turns; the legs bend to reach. Standing (stepFree), a foot that's
  -- twisted (> 25 deg) or pulled too far from where the pose wants it lifts and steps over (one
  -- foot at a time), instead of twisting and snapping
  local function footYaw(iA, iT) local d = H[iT] - H[iA]; return atan2(d.y, d.x) end
  -- (sliding: the slide's own feet, gliding along - held on the ground they were dragged back into a stride)
  local ownFeet = w and (w.ko or w.climb or w.rest or (w.react and w.react.clipOn) or (w.slide and w.slide.g))
  if g.lock and ownFeet then                                        -- (lying / getting up / hit clip: the clip's own feet)
    g.lock[1], g.lock[2] = nil, nil
  end
  if g.lock and not ownFeet then
    local dt = g.dt or 0
    -- (re-planted below this frame; then done)
    local replantNow = w and w.replant
    if replantNow then w.replantDone = true end
    local stepping = (g.lock[1] and g.lock[1].step) or (g.lock[2] and g.lock[2].step)
    for si, sd in ipairs({ 'Left', 'Right' }) do
      local iU, iK, iA, iT = B.idx[sd .. 'UpLeg'], B.idx[sd .. 'Leg'], B.idx[sd .. 'Foot'], B.idx[sd .. 'ToeBase']
      if iU and iK and iA and iT then
        local Lk = g.lock[si] or { off = vec3(0, 0, 0), yawOff = 0 }
        g.lock[si] = Lk
        Lk.yawOff = Lk.yawOff or 0
        local toe = H[iT]
        Lk.sfxPrev, Lk.sfxNow = Lk.sfxNow, vec3(toe.x, toe.y, toe.z)
        local cy = footYaw(iA, iT)                                    -- where the pose points this foot
        -- (the hips let down for uneven ground don't make a foot count as down)
        local down = (not g.airborne) and (toe.z + (feetDz and feetDz.hip or 0) - g.groundZ) < 0.05 and ((g.moving or 0) > 0.05 or g.stepFree)
        local lift = 0
        -- (a new animation: a held foot well off where it has this foot planted afresh there - not
        -- held at the old one's spot and slid over to it afterwards)
        if w and w.replant and Lk.p and vec3(Lk.p.x - toe.x, Lk.p.y - toe.y, 0):length() > 0.06 then
          Lk.p, Lk.step = nil, nil
          Lk.off, Lk.yawOff = vec3(0, 0, 0), 0
        end
        if down then
          if not Lk.p then
            Lk.p, Lk.yaw = vec3(toe.x, toe.y, 0), cy
            -- (the foot put down after it was up a moment: its step heard once it's come to rest on the ground -
            -- not a toe flickering at the ground, nor one brushing past low mid-stride)
            if (Lk.upT or 1) > 0.15 then Lk.sfxPend = 0.15 end
            Lk.upT = 0
          else
            local mv = (g.v or vec3(0, 0, 0)) * dt
            local ar = g.dyaw or ((g.turn or 0) * dt)                -- (the walker's exact turn this frame)
            local px, py = Lk.p.x - mv.x, Lk.p.y - mv.y
            Lk.p = vec3(px * cos(ar) - py * sin(ar), px * sin(ar) + py * cos(ar), 0)
            Lk.yaw = wrapPi(Lk.yaw + ar)
          end
          if Lk.sfxPend then
            -- (the foot's speed over the ground: its move in the pose plus the walker's own)
            local pt = Lk.sfxPrev
            if pt and dt > 0 then
              local gv = g.v or vec3(0, 0, 0)
              local fx, fy = (toe.x - pt.x) / dt + gv.x, (toe.y - pt.y) / dt + gv.y
              local gs = math.sqrt(gv.x * gv.x + gv.y * gv.y)
              if fx * fx + fy * fy < (0.7 + 0.45 * gs) ^ 2 then
                Lk.sfxPend = nil
                if w and sfxFoot then pcall(sfxFoot, w, si) end
              end
            end
            if Lk.sfxPend then Lk.sfxPend = Lk.sfxPend - dt; if Lk.sfxPend <= 0 then Lk.sfxPend = nil end end
          end
          local st = Lk.step
          if g.stepFree then
            local dpos = vec3(Lk.p.x - toe.x, Lk.p.y - toe.y, 0):length()
            local dyw = abs(wrapPi(Lk.yaw - cy))
            if not st and not stepping and (dyw > rad(25) or dpos > 0.13) then
              st = { t = 0, p0 = Lk.p, y0 = Lk.yaw }; Lk.step = st; stepping = true
            end
          end
          if st then
            st.t = st.t + dt / 0.3
            local u = smooth(clampN(st.t, 0, 1))
            Lk.p = vec3(st.p0.x + (toe.x - st.p0.x) * u, st.p0.y + (toe.y - st.p0.y) * u, 0)
            Lk.yaw = st.y0 + wrapPi(cy - st.y0) * u
            lift = 0.08 * sin(pi * clampN(st.t, 0, 1))
            if st.t >= 1 then Lk.step = nil; if w and sfxFoot then pcall(sfxFoot, w, si, 'shuffle') end end
          elseif not g.stepFree then
            -- walking: the held spot may lag the pose's foot so far, then slides along (no snapping)
            local d = vec3(Lk.p.x - toe.x, Lk.p.y - toe.y, 0)
            local dl = d:length()
            local cap = g.hold and 0.12 or 0.22
            if dl > cap then d = d * (cap / dl); Lk.p = vec3(toe.x + d.x, toe.y + d.y, 0) end
            local yc = wrapPi(Lk.yaw - cy)
            if abs(yc) > rad(35) then Lk.yaw = cy + (yc > 0 and rad(35) or -rad(35)) end
          end
          Lk.yawOff = wrapPi(Lk.yaw - cy)
          Lk.off = vec3(Lk.p.x - toe.x, Lk.p.y - toe.y, 0)
        else
          Lk.p, Lk.step = nil, nil
          Lk.upT = (Lk.upT or 0) + dt
          Lk.off = Lk.off * max(0, 1 - dt * 9)
          Lk.yawOff = Lk.yawOff * max(0, 1 - dt * 9)
        end
        local d, yo = Lk.off, Lk.yawOff
        if d:length() > 1e-4 or abs(yo) > 1e-4 or lift > 0 then
          -- the foot turned (about the ankle) to its held direction, the ankle moved so the ball of the
          -- foot is on its held spot (lifted while stepping)
          local Hp, K, A = H[iU], H[iK], H[iA]
          local zw, zz = cos(yo * 0.5), sin(yo * 0.5)
          local qa, qt = Q[iA], Q[iT]
          Q[iA] = qmulT(zw, 0, 0, zz, qa[1], qa[2], qa[3], qa[4])
          Q[iT] = qmulT(zw, 0, 0, zz, qt[1], qt[2], qt[3], qt[4])
          local toeOff = toe - A
          local c0, s0 = cos(yo), sin(yo)
          local rOff = vec3(toeOff.x * c0 - toeOff.y * s0, toeOff.x * s0 + toeOff.y * c0, toeOff.z)
          local want = toe + d                                        -- where the ball of the foot goes
          local A2 = vec3(want.x - rOff.x, want.y - rOff.y, A.z + lift)
          local l1, l2 = B.off[iK]:length(), B.off[iA]:length()
          local mid = (Hp + A) * 0.5
          local pole = K - mid
          if pole:length() < 1e-4 then pole = vec3(0, -1, 0) end
          local K2 = solveIK(Hp, A2, l1, l2, pole:normalized(), vec3(si == 1 and 1 or -1, 0, 0))
          if K2 then
            local q1 = Q[iU]
            local aw, ax, ay, az = qbetween(K - Hp, K2 - Hp)
            Q[iU] = qmulT(aw, ax, ay, az, q1[1], q1[2], q1[3], q1[4])
            local q2 = Q[iK]
            local bw, bx, by2, bz = qbetween(A - K, A2 - K2)
            Q[iK] = qmulT(bw, bx, by2, bz, q2[1], q2[2], q2[3], q2[4])
          end
          fk(iK); fk(iA); fk(iT)
        end
      end
    end
  end
  -- (uneven ground, above: each leg bent so its foot is on its own ground)
  if feetDz then
    for si, sd in ipairs({ 'Left', 'Right' }) do
      local up_ = feetDz[si] + feetDz.hip
      local iU, iK, iA, iT = B.idx[sd .. 'UpLeg'], B.idx[sd .. 'Leg'], B.idx[sd .. 'Foot'], B.idx[sd .. 'ToeBase']
      if iU and iK and iA and abs(up_) > 0.015 then
        local Hp, K, A = H[iU], H[iK], H[iA]
        local A2 = vec3(A.x, A.y, A.z + up_)
        local l1, l2 = B.off[iK]:length(), B.off[iA]:length()
        -- (the knee bends the way it already does - or, the leg near straight, forward: never
        -- sideways, nor flipping between frames)
        local byy = g.bodyYaw or 0
        local fwd = vec3(sin(byy), -cos(byy), 0)
        local pole = K - (Hp + A) * 0.5
        if pole:length() < 0.03 then pole = fwd end
        local K2 = solveIK(Hp, A2, l1, l2, pole:normalized(), fwd)
        if K2 then
          local q1 = Q[iU]
          local aw, ax, ay, az = qbetween(K - Hp, K2 - Hp)
          Q[iU] = qmulT(aw, ax, ay, az, q1[1], q1[2], q1[3], q1[4])
          local q2 = Q[iK]
          local bw, bx, by2, bz = qbetween(A - K, A2 - K2)
          Q[iK] = qmulT(bw, bx, by2, bz, q2[1], q2[2], q2[3], q2[4])
          fk(iK); fk(iA); if iT then fk(iT) end
        end
      end
    end
  end
  -- (the feet turned flat on their ground - about the ankle, as much as the foot is down on it:
  -- a foot lifting through a step leaves the slope's tilt behind)
  if w and w.footNS and BOT_FOOT_ALIGN then
    for si, sd in ipairs({ 'Left', 'Right' }) do
      local n = w.footNS[si]
      local iA, iT = B.idx[sd .. 'Foot'], B.idx[sd .. 'ToeBase']
      if n and iA and iT and n.z < 0.9995 then
        local base = g.groundZ + (feetDz and feetDz[si] or 0)
        local hgt = min(H[iT].z, H[iA].z - 0.07) - base
        local wt = 1 - clampN((hgt - 0.03) / 0.12, 0, 1)
        if wt > 0.01 then
          local qw, qx, qy, qz = qbetween(vec3(0, 0, 1), n)
          -- (part of the way: the turn's angle scaled)
          local ang = 2 * math.acos(clampN(qw, -1, 1)) * wt
          local sl = sqrt(qx * qx + qy * qy + qz * qz)
          if sl > 1e-6 then
            local hw, hs = cos(ang * 0.5), sin(ang * 0.5) / sl
            local rw, rx, ry, rz = hw, qx * hs, qy * hs, qz * hs
            for _, bi in ipairs({ iA, iT }) do
              local q = Q[bi]
              Q[bi] = qmulT(rw, rx, ry, rz, q[1], q[2], q[3], q[4])
            end
            fk(iT)
          end
        end
      end
    end
  end
  -- (hit by a bullet: the hit part kicked the way it went - 35_health)
  if w and w.hitKicks and healthKickPose then pcall(healthKickPose, w, B, Q, H, fk, g.dt or 0.016) end
  -- (where his feet are, world - next frame's ground under each)
  if w and w.refPos and w.L and w.B then
    local up = w.U or vec3(0, 0, 1)
    w.footW = w.footW or {}
    w.toeW = w.toeW or {}
    for si, sd in ipairs({ 'Left', 'Right' }) do
      local iA, iT = B.idx[sd .. 'Foot'], B.idx[sd .. 'ToeBase']
      if iA and H[iA] then local a = H[iA]; w.footW[si] = w.refPos + w.L * a.x + w.B * a.y + up * a.z end
      if iT and H[iT] then local a = H[iT]; w.toeW[si] = w.refPos + w.L * a.x + w.B * a.y + up * a.z end
    end
  end
  if w then w.poseH = H end                                         -- (where he is - a ragdoll starts from it)
  if perfAdd then perfAdd('pose: feet, legs IK', _pt6) end
  local _ptE = perfT and perfT() or os.clock()
  botHandOvr = w and w.gunHands                                     -- (the pistol's fingers - 34_pistol)
  local _fr = botFrames(B, H, Q, w and w.fingerCurl, w and w.handGrip, w and w.handShape)
  botHandOvr = nil
  if w then w.gunHands = nil end
  -- (the pistol in his hand: its bones, from his hand as it is now - 34_pistol)
  if pistolBones and w and w.gun and _fr and _fr.bot then pcall(pistolBones, w, _fr.bot) end
  if w then w.mpGrip = w.handGrip; w.handGrip = nil end            -- (the grip: set again each frame it's on; kept for the other players - 24_mp)
  if perfAdd then perfAdd('pose: frames out', _ptE) end
  do return _fr end
end

-- the walker's pieces (the "anim" the prop code works with)
function botAnim()
  local B = botData()
  return B and B.anim or nil
end


-- the walker reset by the game (in place / home): whatever he was in the middle of dropped - a ragdoll,
-- a climb, a jump, a slide, getting in / out - his feet and blends started over, his sounds stopped; and
-- a moment's grace before a fall can set him off (the reset's own drop on to the ground)
function botOnReset(w)
  if not w then return end
  -- (just put by the car's door to get out / just starting to: the game's own placing - not a reset to
  -- drop that for; only his sounds started over)
  local carNow = (carPendingOf and carPendingOf(w.player or 0)) or (w.car and (w.car.t or 0) < 1.0)
  if carNow then
    w.sfxLoops, w.sfxWindK, w.sfxScr = {}, 0, nil
    return
  end
  local rg = w.rag
  if rg and rg.mj and mjRagEnd then pcall(mjRagEnd, rg, w) end
  if w.car and carCancel then pcall(carCancel, w, 'reset') end
  w.rag, w.ko, w.climb, w.climbWant, w.climbRoot, w.climbTilt = nil, nil, nil, nil, nil, nil
  w.jump, w.tc, w.landC, w.stopC, w.react, w.slide, w.slideOut, w.rest = nil, nil, nil, nil, nil, nil, nil, nil
  w.ledgeDrop, w.diveRollT, w.diveAirT, w.inAir, w.hAbove, w.limp, w.limpPending = nil, nil, 0, nil, 0, nil, nil
  w.lockS, w.blendOff, w.feetRC, w.feetDzS, w.exitBlend = nil, nil, {}, { 0, 0 }, nil
  w.sdive, w.sdPose, w.sdTap = nil, nil, nil                       -- (the camera dive - 25_sdive)
  w.resetT = w.clock or 0
  w.resetSafe = true                                              -- (the drop the reset may put him to: not a fall that hurts)
  pcall(botFreeze, w, false)
  if climbGhost then pcall(climbGhost, w, false) end
  -- (the sounds: every loop off, all of their state from scratch)
  if w.sfxLoops then
    for name in pairs(w.sfxLoops) do
      pcall(function()
        local v = scenetree.findObjectById(w.vid)
        v:queueLuaCommand(string.format('local s = extensions.driverArmsSender; if s and s.sfxLoop then s.sfxLoop(%q, 0) end', name))
      end)
    end
  end
  w.sfxLoops, w.sfxWindK, w.sfxBreathK, w.sfxExert, w.sfxScr, w.sfxScreamed = {}, 0, 0, 0, nil, nil
  w.sfxSlideK, w.sfxWrunK, w.sfxFallV, w.sfxWasAir, w.sfxRag, w.sfxRagV, w.sfxPh, w.sfxCl = 0, 0, 0, nil, nil, nil, nil, nil
  if healthReset then pcall(healthReset, w) end                   -- (full health, up again - 35_health)
  log('I', logTag, 'Walker: reset - whatever he was doing dropped, his sounds stopped')
end


-- OUT OF A LANDING ROLL TO A STOP (no keys held): the roll's own end is running strides - played with him
-- stopping, he ran on the spot. At the bottom of the roll: still going (BOT_ROLL_BRAKE_V) - once he's back on
-- his feet, the run's stop (braking to a halt off the roll's way on); barely moving - straight up out of
-- the roll (the ragdoll's roll get-up). Each crossed into at its frame most like him there.
BOT_GROUND_GAP_AIR = 0.35                -- the ground this far under the walker's ball bottom (m): his body drawn with the walker, not on it
BOT_LDROP_MISS_T = 0.35                  -- dropping to a lower ledge: on the ground before it only counts as a miss after this (s) ...
BOT_LDROP_GROUND_T = 0.15                -- ... and on the ground this long without a break (s)
BOT_RESET_SAFE_T = 10.0                  -- after a reset, falls don't ragdoll / hurt him till he's on the ground again - at most this long (s)
BOT_ROLL_OUT = true
BOT_ROLL_BRAKE_V = 2.0                   -- at the bottom of the roll faster than this (m/s): braking to a stop, else standing up
BOT_ROLL_OUT_X = 0.25                    -- crossed over this long (s)
local function rollMarks(clip)
  if clip._rollMarks then return clip._rollMarks end
  local lo, bottom = 9, nil
  local from = clip.land or 0
  for f = from, clip.n - 1 do
    local h = clip.frames[f + 1][3]
    if h < lo then lo, bottom = h, f end
  end
  local stand
  if bottom then
    for f = bottom, clip.n - 1 do if clip.frames[f + 1][3] > 0.85 then stand = f; break end end
  end
  clip._rollMarks = { bottom = bottom, stand = stand }
  return clip._rollMarks
end
-- (how alike two frames are: the hips' height, the feet, head and chest about the hips)
local POSE_CMP = { 'LeftFoot', 'RightFoot', 'LeftToeBase', 'RightToeBase', 'Head', 'Spine2', 'LeftHand', 'RightHand' }
local function poseAt(B, clip, f)
  local H = botClipFK(B, clip, f, false)
  local o = {}
  for i, nm in ipairs(POSE_CMP) do o[i] = H[B.idx[nm]] end
  o.h = clip.frames[math.floor(f) + 1][3]
  return o
end
local function poseCost(a, b)
  local c = 3 * math.abs(a.h - b.h)
  for i = 1, #POSE_CMP do if a[i] and b[i] then c = c + (a[i] - b[i]):length() * (i <= 4 and 1.5 or 1) end end
  return c
end
local function bestFrame(B, pose, names, f0, f1)
  local C = botClips()
  local best, bc, bf
  for _, nm in ipairs(names) do
    local c = C[nm]
    if c then
      for f = f0, math.min(f1, c.n - 2) do
        local k = poseCost(pose, poseAt(B, c, f))
        if not bc or k < bc then best, bc, bf = c, k, f end
      end
    end
  end
  return best, bf, bc
end
function botRollOut(C, w, lc)
  if not BOT_ROLL_OUT then return nil end
  local inp = walkerInput[w.vid] or {}
  if abs(inp.x or 0) + abs(inp.y or 0) > 0.2 then return nil end      -- (keys: he runs on out of it, as ever)
  local m = rollMarks(lc.clip)
  if not m.bottom or lc.f < m.bottom then return nil end
  local B = botData()
  if not lc.outDecided then
    lc.outDecided = true
    local hv = w.vWorld and math.sqrt(w.vWorld.x ^ 2 + w.vWorld.y ^ 2) or 0
    lc.brake = hv > BOT_ROLL_BRAKE_V and m.stand
    log('I', logTag, string.format('Landing roll, no keys: %s (%.1f m/s at the bottom of it)', lc.brake and 'braking to a stop once up' or 'standing up out of it', hv))
  end
  local clip, f
  if lc.brake then
    if lc.f < lc.brake then return nil end
    clip, f = bestFrame(B, poseAt(B, lc.clip, lc.f), { 'mm_run_stop_f_lfoot', 'mm_run_stop_f_rfoot' }, 0, 14)
  else
    clip, f = bestFrame(B, poseAt(B, lc.clip, lc.f), { 'rag_getup_roll_l', 'rag_getup_roll_r' }, 2, 16)
  end
  if not clip then lc.brake, lc.outDecided = nil, true; return nil end
  log('I', logTag, string.format('Landing roll: into %s from its frame %d', clip.name, f))
  return { clip = clip, f = f, from = { clip = lc.clip, f = lc.f }, xT = 0, steps = true, endF = lc.brake and 30 or 26 }
end


-- WHERE HE'LL LAND: his flight followed (where he is, how fast, gravity) a step at a time; at each, the
-- ground under it looked for - the static world, and the cars / props near him - till his feet reach it
RAG_FALL_BLIND_V = 9.0                   -- no ground found anywhere ahead or below: a ragdoll only once falling this fast (m/s)
function botPredictLanding(w, tMax)
  if not (w.refPos and w.vWorld) then return nil end
  local foot = w.footOff or WALK_GROUND
  local p0, v = w.refPos, w.vWorld
  local feet0 = p0.z + foot
  local near = {}
  if vehMeshRay and getAllVehicles then
    for _, veh in ipairs(getAllVehicles()) do
      local id = veh:getId()
      if id ~= w.vid then
        local okP, vp = pcall(function() return vec3(veh:getPositionXYZ()) end)
        if okP and vp and (vp - p0):length() < 25 then near[#near + 1] = id end
      end
    end
  end
  local t = 0.1
  while t <= (tMax or 1.5) + 1e-6 do
    local p = vec3(p0.x + v.x * t, p0.y + v.y * t, p0.z + v.z * t - 4.905 * t * t)
    local fz = p.z + foot
    local o = vec3(p.x, p.y, fz + 1.2)
    local gz
    local okR, hit = pcall(castRayStatic, o, vec3(0, 0, -1), 2.0)
    if okR and type(hit) == 'number' and hit < 1.99 then gz = o.z - hit end
    for _, id in ipairs(near) do
      local okV, hv = pcall(vehMeshRay, id, o, vec3(0, 0, -1), 2.0)
      if okV and type(hv) == 'number' and hv < 1.99 then
        local z = o.z - hv
        if not gz or z > gz then gz = z end
      end
    end
    if gz and fz <= gz + 0.05 then
      return { t = t, gz = gz, vz = v.z - 9.81 * t, drop = feet0 - gz, p = p }
    end
    t = t + 0.1
  end
  return nil
end

-- OFF A WALL RUN, A DROP AHEAD: a quarter second after he kicks off the wall - not caught by the next wall
-- (wall to wall, wall run to wall run: as ever) - with his landing 1.8 m or more below, he dives into it
-- (the dive's flight, landing on his hands into the roll) or drops feet first into the landing roll, either
-- at random; the roll then out to a stop / on running as ever
BOT_WALL_DIVE = true
BOT_WALL_DIVE_DROP = 1.8                 -- the landing at least this far below his feet (m)
BOT_WALL_DIVE_T = 0.25                   -- decided this long after the kick-off (s)
BOT_WALL_DIVE_F = { 18, 35 }             -- the dive's flight from this frame (stretching out) - at this one (hands down) as he lands
BOT_WALL_DIVE_IN = 0.5                   -- the dive's pose eased in over this long (s)
function botWallDiveTick(w, C, jw)
  local wk = jw.wallKick
  if wk.done or not BOT_WALL_DIVE then return end
  if w.climb or w.rag or jw.phase ~= 'air' then wk.done = true; return end
  if (jw.t or 0) < BOT_WALL_DIVE_T then return end
  wk.done = true
  local L = botPredictLanding(w, 2.0)
  if not L or L.drop < BOT_WALL_DIVE_DROP or -L.vz >= (RAG_FALL_IMPACT or 12.5) then
    log('I', logTag, string.format('Wall run jump-off: no dive (%s)', L and string.format('landing %.1f m down', L.drop) or 'no landing found ahead'))
    return
  end
  if math.random() < 0.5 then
    local dc = jmpDiveClip and jmpDiveClip()
    if dc then
      -- (from the dive stretching out off the wall - not already head down - eased in, and paced to his
      -- flight: his hands only reaching down for the ground as he comes to it)
      local f0, f1 = BOT_WALL_DIVE_F[1], BOT_WALL_DIVE_F[2]
      local rate = math.min(dc.fps or 30, (f1 - f0) / math.max(0.25, L.t - 0.08))
      jw.ds = { clip = dc, f = f0, hold = JMP_DIVE_END or 36, tIn = 0, tInT = BOT_WALL_DIVE_IN, rate = rate }
      jw.dive, jw.roll, jw.gasp, jw.wallDive = { h = 0, need = 0 }, true, true, 'dive'
      log('I', logTag, string.format('Wall run jump-off: diving into a %.1f m drop - on to his hands, into the roll', L.drop))
      return
    end
  end
  jw.roll, jw.gasp, jw.wallDive = true, true, 'feet'
  log('I', logTag, string.format('Wall run jump-off: dropping %.1f m feet first - into the landing roll', L.drop))
end

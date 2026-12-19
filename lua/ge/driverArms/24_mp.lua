-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms part: MULTIPLAYER (BeamMP). What's known of the other players from BeamMP itself:
-- whose car is whose, and which car each player is in. Nothing sent of our own for this.
--   * another player's car: his driver as an AI driver's is (from the car's own steering, pedals, speed) -
--     but never reacting by himself (no anger, no gestures, no horn - he's a person)
--   * his car while he isn't in it (on foot, in another car): empty - no driver
local M = M

-- in a BeamMP session?
function mpOn()
  if not MPVehicleGE then return false end
  local ok, on = pcall(function()
    if MPCoreNetwork and MPCoreNetwork.isMPSession then return MPCoreNetwork.isMPSession() end
    return true
  end)
  return ok and on and true or false
end

-- BeamMP's own record of a game vehicle (nil: not one of the session's)
local function mpVeh(vid)
  if not mpOn() then return nil end
  local ok, v = pcall(MPVehicleGE.getVehicleByGameID, vid)
  return ok and v or nil
end

-- another player's vehicle
function mpRemote(vid)
  local v = mpVeh(vid)
  if not v then return false end
  if v.isLocal ~= nil then return not v.isLocal end
  local ok, own = pcall(MPVehicleGE.isOwn, vid)
  return ok and not own
end

-- another player's car (not his walker)
function mpRemotePlayerCar(vid)
  local v = mpVeh(vid)
  return v ~= nil and v.isLocal == false and tostring(v.jbeam or '') ~= 'unicycle'
end

-- the player who owns it - and whether he's in it now
local function owner(v)
  local okP, players = pcall(MPVehicleGE.getPlayers)
  return okP and type(players) == 'table' and v.ownerID ~= nil and players[v.ownerID] or nil
end
local function ownerOnFoot(v)
  -- (a walker of his in the session: he's on foot - BeamMP removes it when he gets back in a car)
  local okV, all = pcall(MPVehicleGE.getVehicles)
  if not (okV and type(all) == 'table') then return false end
  for _, o in pairs(all) do
    if o ~= v and o.ownerID == v.ownerID and tostring(o.jbeam or '') == 'unicycle' and (o.isSpawned ~= false) then return true end
  end
  return false
end
function mpCarEmpty(vid)
  local v = mpVeh(vid)
  if not v or v.isLocal ~= false then return false end
  if tostring(v.jbeam or '') == 'unicycle' then return false end
  local p = owner(v)
  if p and p.activeVehicleID ~= nil then
    return tostring(p.activeVehicleID) ~= tostring(v.serverVehicleString)
  end
  return ownerOnFoot(v)
end

-- (the state of each other player's car, logged when it changes - what's believed about him)
local mpLast = {}
function mpTick()
  if not mpOn() then if next(mpLast) then mpLast = {} end; return end
  local okV, all = pcall(MPVehicleGE.getVehicles)
  if not (okV and type(all) == 'table') then return end
  for _, o in pairs(all) do
    local vid = o.gameVehicleID
    if vid and o.isLocal == false and tostring(o.jbeam or '') ~= 'unicycle' then
      local st = mpCarEmpty(vid) and 'empty' or 'driven'
      if mpLast[vid] ~= st then
        mpLast[vid] = st
        log('I', logTag, string.format('Multiplayer: %s\'s %s (%s) - %s', tostring(o.ownerName), tostring(o.jbeam), tostring(vid),
          st == 'empty' and 'he isn\'t in it: no driver' or 'he\'s in it: his driver shown'))
      end
    end
  end
end
mpTickAt = -9

-------------------------------------------------------------------------------
-- THE WALKING CHARACTER, SHARED. On foot, each player's game sends its character's pose (where his hips are
-- and how each of his 26 bones is turned - the rest follows from those - and his hands' curl / grip / shape)
-- MP_POSE_HZ times a second, through the server's plugin (Resources/Server/driverArms) to the others. Theirs
-- puts it on that player's walker as it is there (BeamMP moves the walker itself): everything he does - his
-- walking, climbs, slides, emotes, a ragdoll - shown as he does it, a moment behind.
-------------------------------------------------------------------------------
MP_POSE_HZ = 20
MP_POSE_DELAY = 0.09                    -- (shown this far behind the newest pose: always two to go between)
MP_POSE_STALE = 2.0                     -- (none for this long: his character no longer shown)
MP_POSE_EVENT = 'driverArmsPose'

local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local B64I = {}
for i = 1, 64 do B64I[B64:byte(i)] = i - 1 end
local OFF = 131072                       -- (18 bits, signed: +-131071)
local floor = math.floor
local function enc(buf, v)
  local n = floor(v + 0.5) + OFF
  if n < 0 then n = 0 elseif n > 262143 then n = 262143 end
  buf[#buf + 1] = string.char(B64:byte(floor(n / 4096) + 1), B64:byte(floor(n / 64) % 64 + 1), B64:byte(n % 64 + 1))
end
local function dec(s, i)
  local a, b, c = B64I[s:byte(i)], B64I[s:byte(i + 1)], B64I[s:byte(i + 2)]
  if not (a and b and c) then return nil end
  return a * 4096 + b * 64 + c - OFF
end
local QS = 32000                         -- (a turn's parts, scaled)

-- the hand shapes by number (both ends sort them the same way)
local shapeNames
local function shapes()
  if not shapeNames then
    shapeNames = {}
    for k in pairs(HAND_SHAPES or {}) do shapeNames[#shapeNames + 1] = k end
    table.sort(shapeNames)
  end
  return shapeNames
end

-- a turn from a frame's columns
local function qCols(x, y, z)
  local m00, m01, m02 = x.x, y.x, z.x
  local m10, m11, m12 = x.y, y.y, z.y
  local m20, m21, m22 = x.z, y.z, z.z
  local tr = m00 + m11 + m22
  local qw, qx, qy, qz
  if tr > 0 then
    local s = math.sqrt(tr + 1) * 2
    qw, qx, qy, qz = 0.25 * s, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s
  elseif m00 > m11 and m00 > m22 then
    local s = math.sqrt(1 + m00 - m11 - m22) * 2
    qw, qx, qy, qz = (m21 - m12) / s, 0.25 * s, (m01 + m10) / s, (m02 + m20) / s
  elseif m11 > m22 then
    local s = math.sqrt(1 + m11 - m00 - m22) * 2
    qw, qx, qy, qz = (m02 - m20) / s, (m01 + m10) / s, 0.25 * s, (m12 + m21) / s
  else
    local s = math.sqrt(1 + m22 - m00 - m11) * 2
    qw, qx, qy, qz = (m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, 0.25 * s
  end
  local l = math.sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
  if qw < 0 then l = -l end                                       -- (w kept positive: the same turn, smaller numbers)
  return qw / l, qx / l, qy / l, qz / l
end

-- the pose, as text: hips (mm), the animated bones' turns, the hands
function mpPoseEncode(Bd, pose, w)
  local F = pose and pose.bot
  if not (F and F.Hips and Bd) then return nil end
  local buf = {}
  local h = F.Hips.o
  enc(buf, h.x * 1000); enc(buf, h.y * 1000); enc(buf, h.z * 1000)
  for i = 1, Bd.nAnim do
    local f = F[Bd.names[i]]
    if not f then return nil end
    local qw, qx, qy, qz = qCols(f.x, f.y, f.z)
    enc(buf, qw * QS); enc(buf, qx * QS); enc(buf, qy * QS); enc(buf, qz * QS)
  end
  local fc, hg, hs = w and w.fingerCurl, w and w.mpGrip, w and w.handShape
  enc(buf, (fc and fc.Left or 0) * 4095); enc(buf, (fc and fc.Right or 0) * 4095)
  enc(buf, (hg and hg.Left or 0) * 4095); enc(buf, (hg and hg.Right or 0) * 4095)
  local si = 0
  if hs and hs.shape then for k, n in ipairs(shapes()) do if n == hs.shape then si = k end end end
  enc(buf, si); enc(buf, (hs and hs.Left or 0) * 4095); enc(buf, (hs and hs.Right or 0) * 4095)
  return table.concat(buf)
end

function mpPoseDecode(Bd, s)
  local n = 3 + Bd.nAnim * 4 + 7
  if #s < n * 3 then return nil end
  local i = 1
  local function nx() local v = dec(s, i); i = i + 3; return v end
  local hx, hy, hz = nx(), nx(), nx()
  if not (hx and hy and hz) then return nil end
  local Q = {}
  for b = 1, Bd.nAnim do
    local qw, qx, qy, qz = nx(), nx(), nx(), nx()
    if not (qw and qx and qy and qz) then return nil end
    Q[b] = { qw / QS, qx / QS, qy / QS, qz / QS }
  end
  local cL, cR, gL, gR, si, sL, sR = nx(), nx(), nx(), nx(), nx(), nx(), nx()
  if not sR then return nil end
  local hand = { curl = { Left = cL / 4095, Right = cR / 4095 }, grip = { Left = gL / 4095, Right = gR / 4095 } }
  local nm = si > 0 and shapes()[si]
  if nm then hand.shape = { shape = nm, Left = sL / 4095, Right = sR / 4095 } end
  return { hips = vec3(hx / 1000, hy / 1000, hz / 1000), Q = Q, hand = hand }
end

-- ON FOOT HERE: sent, so many a second (walkerFrame, after the pieces are placed). One timer per walker: in local
-- multiseat every player on foot sends his own character (and in real multiplayer there is no 4-player limit).
local sendAcc = {}
function mpPoseSend(veh, pose, w, dt)
  if not mpOn() then return end
  if not TriggerServerEvent then mpWhy('no TriggerServerEvent (BeamMP\'s networking not loaded)'); return end
  local vid = veh:getId()
  local acc = (sendAcc[vid] or 0) + (dt or 0)
  if acc < 1 / MP_POSE_HZ then sendAcc[vid] = acc; return end
  -- (the time over carried on, not dropped: at 30 fps a pose every 2 frames is 15 a second, not 20; a long
  -- frame or a pause not made up for in a burst)
  acc = acc - 1 / MP_POSE_HZ
  if acc > 1 / MP_POSE_HZ then acc = 0 end
  sendAcc[vid] = acc
  local v = MPVehicleGE.getVehicleByGameID(vid)
  if not v then mpWhy('BeamMP doesn\'t know this walker (' .. tostring(vid) .. ') yet'); return end
  if v.isLocal == false then mpWhy('this walker (' .. tostring(vid) .. ') is someone else\'s'); return end
  if not v.serverVehicleString then mpWhy('this walker (' .. tostring(vid) .. ') has no server id yet'); return end
  local Bd = botData and botData()
  local body = Bd and mpPoseEncode(Bd, pose, w)
  if not body then return end
  -- (where his walker's frame is in the world - his character is put there, not on the walker as it sits in
  -- the others' games: there it wobbles on its ball under BeamMP's corrections, and he shook with it)
  local R = w and w.refPos
  local L, B, U = w and w.L, w and w.B, w and w.U
  if not (R and L and B and U) then return end
  local qw, qx, qy, qz = qCols(L, B, U)
  -- (getting into / out of a car: which one - the others let him have its door: 24_mp mpDoorGhost)
  local car = '-'
  local cS = w.car and w.car.S
  if cS and cS.vid then
    local okC, cv = pcall(MPVehicleGE.getVehicleByGameID, cS.vid)
    if okC and cv and cv.serverVehicleString then car = cv.serverVehicleString end
  end
  -- (who, when (ms, this computer's clock - it never stops), where, the car he's at, the pose)
  -- (and his health - 35_health: the others show it over his head; -1: down)
  local hp = (w.dead and -1) or floor((w.hp or 100) + 0.5)
  TriggerServerEvent(MP_POSE_EVENT, string.format('4|%s|%d|%.3f,%.3f,%.3f,%.5f,%.5f,%.5f,%.5f|%s|%d|%s', v.serverVehicleString,
    floor(os.clock() * 1000) % 2000000000, R.x, R.y, R.z, qw, qx, qy, qz, car, hp, body))
  mpStats.sent = (mpStats.sent or 0) + 1
  if not mpStats.sentLogged then mpStats.sentLogged = true; log('I', logTag, string.format('Multiplayer: sending my walking character to the others (walker %s, %d characters a pose)', v.serverVehicleString, #body)) end
end
-- (why nothing's being sent - logged once per reason)
local whyLogged = {}
function mpWhy(msg)
  if whyLogged[msg] then return end
  whyLogged[msg] = true
  log('W', logTag, 'Multiplayer: not sending my walking character - ' .. msg)
end
mpStats = mpStats or {}

-- FROM THE OTHERS: kept by walker, the last few
mpPoses = mpPoses or {}                  -- game vehicle id -> { snaps = {...}, off = clock offset }
local function onPose(data)
  if type(data) ~= 'string' then return end
  -- (the server's plugin puts the sender's player id in front: "<id>|2|<vehicle>|<ms>|<frame>|<pose>")
  local pidS, ver, svs, ms, fr, car, hpS, body = data:match('^(%d+)|(4)|([%d%-]+)|(%d+)|([^|]+)|([%d%-]+)|(%-?%d+)|(.+)$')
  if not body then pidS, ver, svs, ms, fr, car, body = data:match('^(%d+)|(3)|([%d%-]+)|(%d+)|([^|]+)|([%d%-]+)|(.+)$') end
  if not body then return end
  mpStats.got = (mpStats.got or 0) + 1
  if not mpStats.gotLogged then mpStats.gotLogged = true; log('I', logTag, 'Multiplayer: the first walking-character pose from another player came in (walker ' .. tostring(svs) .. ')') end
  local okV, v = pcall(MPVehicleGE.getVehicleByServerID, svs)
  if not (okV and v and v.gameVehicleID) then mpStats.noVeh = (mpStats.noVeh or 0) + 1; return end
  if v.isLocal then return end
  local Bd = botData and botData()
  local p = Bd and mpPoseDecode(Bd, body)
  if not p then return end
  local f = {}
  for x in fr:gmatch('[^,]+') do f[#f + 1] = tonumber(x) end
  if #f < 7 then return end
  p.R = vec3(f[1], f[2], f[3]); p.Rq = { f[4], f[5], f[6], f[7] }
  local vid = v.gameVehicleID
  local e = mpPoses[vid] or { snaps = {}, gaps = {}, pool = {} }
  mpPoses[vid] = e
  e.name = v.ownerName
  -- (his health, as his game has it - 35_health: the bar over his head)
  local hpN = hpS and tonumber(hpS)
  if hpN then
    local dead = hpN < 0
    local hpNew = dead and 0 or hpN
    if hpNew < (e.hp or 100) - 0.5 or dead ~= (e.dead == true) then e.hpShowT = os.clock() end
    e.hp, e.dead = hpNew, dead
  end
  p.t = tonumber(ms) / 1000
  e.car = (car ~= '-') and car or nil
  e.carAt = os.clock()
  -- (his clock against ours: the smallest gap of the last few seconds - the quickest arrivals; a gap that
  -- only grows - he paused, went in a car - followed, not held to an old best)
  local now = os.clock()
  local gap = now - p.t
  local G = e.gaps
  G[#G + 1] = gap
  while #G > MP_POSE_HZ * 3 do table.remove(G, 1) end
  local mn = gap
  for i = 1, #G do if G[i] < mn then mn = G[i] end end
  e.off = mn
  -- (how late his poses come in: each one against the quickest ever from him - the two computers' clocks
  -- don't agree, but their difference holds; what's above the quickest is the network's (and the server's)
  -- delay grown since. And the longest wait between two of them)
  -- (kept by player, not by walker: his walker is a new one every time he gets out of a car; a jump of
  -- seconds is his game restarted - its clock with it - so started over)
  mpGapBest = mpGapBest or {}
  local nmK = tostring(e.name)
  local best = mpGapBest[nmK]
  if not best or gap < best or gap - best > 5 then best = gap; mpGapBest[nmK] = gap end
  local late = (gap - best) * 1000
  e.lateSum, e.lateN = (e.lateSum or 0) + late, (e.lateN or 0) + 1
  -- (the last few seconds of them, for how far behind he's shown: mpShowDelay)
  local LR = e.lateRing or {}
  e.lateRing = LR
  e.lateI = ((e.lateI or 0) % MP_JIT_N) + 1
  LR[e.lateI] = late / 1000
  if late > (e.lateMax or 0) then e.lateMax = late end
  if e.recvAt then local w_ = (now - e.recvAt) * 1000; if w_ > (e.waitMax or 0) then e.waitMax = w_ end end
  e.recvAt = now
  local S = e.snaps
  if #S > 0 and p.t <= S[#S].t then
    if p.t < S[#S].t - 2 then for i = #S, 1, -1 do S[i] = nil end else return end   -- (his clock went back: started over)
  end
  S[#S + 1] = p
  while #S > 16 do table.remove(S, 1) end   -- (0.8 s of them: enough to be shown up to MP_JIT_MAX behind)
  mpStats.recv = (mpStats.recv or 0) + 1
end
-- BULLETS BETWEEN PLAYERS (35_health): ours into another player's character here - sent him (through the
-- server's plugin), his game takes it: his health, the hit's reaction, going down; his into ours - taken here
MP_HIT_EVENT = 'driverArmsHit'
-- (the other players' characters shown here now - their hit zones)
function mpHitBodies()
  local out = {}
  if not mpOn() then return out end
  local now = os.clock()
  for _, e in pairs(mpPoses or {}) do
    if e.hitFr and e.hitFr.F and e.shownT and now - e.shownT < 0.5 then out[#out + 1] = e end
  end
  return out
end
function mpSendHit(e, kind, side, p, d, dmg, k)
  if not (mpOn() and TriggerServerEvent and e and e.vid) then return end
  local okV, v = pcall(MPVehicleGE.getVehicleByGameID, e.vid)
  if not (okV and v and v.ownerID ~= nil and v.serverVehicleString) then return end
  TriggerServerEvent(MP_HIT_EVENT, string.format('%s|%s|%s|%s|%.1f|%.3f|%.3f,%.3f,%.3f|%.4f,%.4f,%.4f', tostring(v.ownerID),
    v.serverVehicleString, kind, side or '-', dmg, k, p.x, p.y, p.z, d.x, d.y, d.z))
  e.hpShowT = os.clock()
end
local function onHit(data)
  if type(data) ~= 'string' then return end
  -- ("<shooter's id>|<the walker hit>|part|side|damage|share|x,y,z|dx,dy,dz" - the server's plugin put the shooter in front)
  local shooter, svs, kind, side, dmg, k, ps, ds = data:match('^(%d+)|([%d%-]+)|(%a+)|([%a%-]+)|([%d%.]+)|([%d%.]+)|([^|]+)|([^|]+)$')
  if not ds then return end
  local okV, v = pcall(MPVehicleGE.getVehicleByServerID, svs)
  if not (okV and v and v.gameVehicleID and v.isLocal ~= false) then return end
  local w = walkers and walkers[v.gameVehicleID]
  if not w then return end
  local p, d = {}, {}
  for x in ps:gmatch('[^,]+') do p[#p + 1] = tonumber(x) end
  for x in ds:gmatch('[^,]+') do d[#d + 1] = tonumber(x) end
  if #p < 3 or #d < 3 or not healthHitFrom then return end
  healthHitFrom(w, kind, side, vec3(p[1], p[2], p[3]), vec3(d[1], d[2], d[3]), tonumber(dmg) or 0, tonumber(k) or 1)
end
local handlerOn = false
local function hookEvents()
  if handlerOn or not AddEventHandler then return end
  local ok = pcall(AddEventHandler, MP_POSE_EVENT, function(d) local okH, err = pcall(onPose, d); if not okH then log('W', logTag, 'Multiplayer pose: ' .. tostring(err)) end end, 'driverArms')
  if ok then pcall(AddEventHandler, MP_HIT_EVENT, function(d) local okH, err = pcall(onHit, d); if not okH then log('W', logTag, 'Multiplayer hit: ' .. tostring(err)) end end, 'driverArmsHit') end
  if ok then handlerOn = true; log('I', logTag, 'Multiplayer: listening for the other players\' walking characters') end
end

-- HOW FAR BEHIND HE'S SHOWN: far enough that the pose to show is nearly always here already. His poses don't
-- come in evenly - over the internet and through the server some are 200 ms later than the quickest - and a
-- pose shown before the next has come in is held, then jumps: the jitter. So: behind the quickest ever by as
-- much as all but the latest few of the last few seconds' were late, and a little more. Grown quickly when they
-- start coming in later, eased back slowly (each change is him playing a touch slower or faster for a moment)
MP_JIT_N = 100                           -- (poses looked back over: 5 s at 20 a second)
MP_JIT_PCT = 0.95                        -- (this share of them here in time)
MP_JIT_PAD = 0.03                        -- (s, and this much more)
MP_JIT_MIN = MP_POSE_DELAY               -- (s: never less - two poses to go between)
MP_JIT_MAX = 0.5                         -- (s: never more)
MP_JIT_UP = 0.5                          -- (s a second: how fast it grows ...)
MP_JIT_DOWN = 0.05                       -- (... and eases back)
local jitSort = {}
function mpShowAt(e, dt)
  local best = (mpGapBest or {})[tostring(e.name)] or e.off or 0
  e.jitT = (e.jitT or 0) - (dt or 0)
  if e.jitT <= 0 and e.lateRing and #e.lateRing >= 10 then
    e.jitT = 0.25
    local n = #e.lateRing
    for i = 1, n do jitSort[i] = e.lateRing[i] end
    for i = n + 1, #jitSort do jitSort[i] = nil end
    table.sort(jitSort)
    local q = jitSort[math.max(1, math.min(n, math.ceil(n * MP_JIT_PCT)))]
    e.jitWant = math.max(MP_JIT_MIN, math.min(MP_JIT_MAX, q + MP_JIT_PAD))
  end
  local want = e.jitWant or MP_POSE_DELAY
  local cur = e.jitCur or want
  if want > cur then cur = math.min(want, cur + MP_JIT_UP * (dt or 0))
  else cur = math.max(want, cur - MP_JIT_DOWN * (dt or 0)) end
  e.jitCur = cur
  return best + cur
end

-- the pose between two, at time t
function nlerpQ(a, b, k)
  local d = a[1] * b[1] + a[2] * b[2] + a[3] * b[3] + a[4] * b[4]
  local s = d < 0 and -1 or 1
  local w_, x, y, z = a[1] + (b[1] * s - a[1]) * k, a[2] + (b[2] * s - a[2]) * k, a[3] + (b[3] * s - a[3]) * k, a[4] + (b[4] * s - a[4]) * k
  local l = math.sqrt(w_ * w_ + x * x + y * y + z * z)
  return { w_ / l, x / l, y / l, z / l }
end
function qrot4v(q, v)
  local w_, x, y, z = q[1], q[2], q[3], q[4]
  local tx, ty, tz = 2 * (y * v.z - z * v.y), 2 * (z * v.x - x * v.z), 2 * (x * v.y - y * v.x)
  return vec3(v.x + w_ * tx + (y * tz - z * ty), v.y + w_ * ty + (z * tx - x * tz), v.z + w_ * tz + (x * ty - y * tx))
end
ID_Q = { 1, 0, 0, 0 }
-- (into an existing vector / table: d = add + q turning v; d = a * b)
function qrotInto(d, q, v, add)
  d = d or vec3(0, 0, 0)
  local w_, x, y, z = q[1], q[2], q[3], q[4]
  local vx, vy, vz = v.x, v.y, v.z
  local tx, ty, tz = 2 * (y * vz - z * vy), 2 * (z * vx - x * vz), 2 * (x * vy - y * vx)
  local ax, ay, az = 0, 0, 0
  if add then ax, ay, az = add.x, add.y, add.z end
  d.x, d.y, d.z = ax + vx + w_ * tx + (y * tz - z * ty), ay + vy + w_ * ty + (z * tx - x * tz), az + vz + w_ * tz + (x * ty - y * tx)
  return d
end
function qmulInto(d, a, b)
  d = d or { 1, 0, 0, 0 }
  local aw, ax, ay, az, bw, bx, by, bz = a[1], a[2], a[3], a[4], b[1], b[2], b[3], b[4]
  d[1], d[2], d[3], d[4] = aw * bw - ax * bx - ay * by - az * bz, aw * bx + ax * bw + ay * bz - az * by,
                           aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw
  return d
end
function qmul4(a, b)
  local aw, ax, ay, az, bw, bx, by, bz = a[1], a[2], a[3], a[4], b[1], b[2], b[3], b[4]
  return { aw * bw - ax * bx - ay * by - az * bz, aw * bx + ax * bw + ay * bz - az * by,
           aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw }
end
local function poseAt(Bd, S, t)
  local a, b = S[1], S[1]
  for i = 1, #S - 1 do
    if S[i].t <= t and S[i + 1].t >= t then a, b = S[i], S[i + 1] break end
    if S[i + 1].t < t then a, b = S[i + 1], S[i + 1] end
  end
  if t < S[1].t then a, b = S[1], S[1] end
  local k = (b.t > a.t) and math.min(1, math.max(0, (t - a.t) / (b.t - a.t))) or 0
  local Q = {}
  for i = 1, Bd.nAnim do Q[i] = (k > 0) and nlerpQ(a.Q[i], b.Q[i], k) or a.Q[i] end
  local H = {}
  for i = 1, Bd.nAnim do
    local p = Bd.parent[i]
    if p == 0 then H[i] = a.hips + (b.hips - a.hips) * k
    else H[i] = H[p] + qrot4v(Q[p], Bd.off[i]) end
  end
  -- (the fingers: their bones filled in from the hand's - botHands, in botFrames)
  for i = Bd.nAnim + 1, Bd.n do
    local p = Bd.parent[i]
    Q[i] = Q[p] or { 1, 0, 0, 0 }
    H[i] = (H[p] or vec3(0, 0, 0)) + qrot4v(Q[i], Bd.off[i])
  end
  local hd = (k < 0.5) and a.hand or b.hand
  local R = a.R + (b.R - a.R) * k
  local Rq = (k > 0) and nlerpQ(a.Rq, b.Rq, k) or a.Rq
  return H, Q, hd, R, Rq
end

-- each frame: every other player on foot, his character where his walker is
local statT = 0
function mpPoseFrame(dt)
  if not mpOn() then return end
  hookEvents()
  statT = statT + (dt or 0)
  if statT > 30 then
    statT = 0
    local names = {}
    local lates = {}
    for _, e in pairs(mpPoses) do
      names[#names + 1] = tostring(e.name)
      if (e.lateN or 0) > 0 then
        local ping = -1
        pcall(function()
          local pl = MPVehicleGE.getPlayerByName and MPVehicleGE.getPlayerByName(e.name)
          if pl and pl.ping then ping = pl.ping end
        end)
        lates[#lates + 1] = string.format('%s: %.0f ms later than his quickest on average (at worst %.0f), the longest wait between two %.0f ms, BeamMP ping %s ms, shown %.0f ms behind his quickest',
          tostring(e.name), e.lateSum / e.lateN, e.lateMax or 0, e.waitMax or 0, tostring(ping),
          (e.jitCur or MP_POSE_DELAY) * 1000)
        e.lateSum, e.lateN, e.lateMax, e.waitMax = 0, 0, 0, 0
      end
    end
    log('I', logTag, string.format('Multiplayer (last 30 s): poses sent %d, came in %d (%d for a walker not known here), showing %s%s',
      mpStats.sent or 0, mpStats.got or 0, mpStats.noVeh or 0, #names > 0 and table.concat(names, ', ') or 'nobody',
      #lates > 0 and (' | ' .. table.concat(lates, ' | ')) or ''))
    mpStats.sent, mpStats.got, mpStats.noVeh = 0, 0, 0
  end
  local Bd = botData and botData()
  if not Bd or not Bd.anim then return end
  for vid, e in pairs(mpPoses) do
    local veh = scenetree.findObjectById(vid)
    local stale = (os.clock() - (e.recvAt or -99)) > MP_POSE_STALE
    local c = ctxFor(vid, veh ~= nil)
    if not veh then
      mpPoses[vid] = nil
      if c then ctxs[vid] = nil end
    elseif c then
      local prev = current
      saveCtx(prev); useCtx(c)
      c.mpWalker = true
      local ok, err = pcall(function()
        if stale then
          if props.visible then propsSendVisible(veh, false) end
          return
        end
        -- (his walker set up as ours is - its frame's nodes, the pieces on it)
        if state.vid ~= vid or not state.walker then
          state.vid, state.walker, state.isAI, state.model = vid, true, false, 'unicycle'
          local vmd = core_vehicle_manager and core_vehicle_manager.getVehicleData(vid)
          local rn = vmd and vmd.vdata and vmd.vdata.refNodes and vmd.vdata.refNodes[0]
          if not rn then return end
          state.refId, state.leftId, state.backId = rn.ref, rn.left, rn.back
          state.ok = true
          propsReset()
          requestSender(veh)
          log('I', logTag, string.format('Multiplayer: %s on foot - his walking character shown (%s)', tostring(e.name), tostring(vid)))
        end
        state.time = (state.time or 0) + dt
        walkerHideSnowman(veh)
        if not ensureProps(veh, Bd.anim) or props.stage ~= 'ready' then return end
        local S = e.snaps
        if #S == 0 then return end
        local H, Q, hand, R, Rq = poseAt(Bd, S, os.clock() - mpShowAt(e, dt))
        -- (his pose in the world: from his walker's frame as it was in his game)
        -- (its tables and vectors kept from frame to frame and filled in place - not ~400 new ones a frame for
        -- the garbage collector: the frame rate sank over time with another player about)
        local Hw, Qw = e.Hw or {}, e.Qw or {}
        e.Hw, e.Qw = Hw, Qw
        for i = 1, Bd.nAnim do
          Hw[i] = qrotInto(Hw[i], Rq, H[i], R)
          Qw[i] = qmulInto(Qw[i], Rq, Q[i])
        end
        -- (how fast he's going: his walker's frame, frame to frame)
        if e.prevR and dt > 1e-4 then
          local v = (R - e.prevR) * (1 / dt)
          if v:length() < 40 then e.vR = e.vR and (e.vR + (v - e.vR) * math.min(1, dt * 10)) or v end
        end
        e.prevR = R
        -- HIT BY A CAR HERE: his body thrown by it here and now (not seconds later when his own game's ragdoll
        -- came back - by then the car was through him), then given back to his own pose once he's down
        if not e.rag then pcall(mpHitCheck, e, vid, Bd, Hw, dt) end
        if e.rag then
          local w = e.w
          w.clock = (w.clock or 0) + dt
          e.ragT = e.ragT + dt
          pcall(ragdollStep, w, dt)
          local rg = w.rag
          local Hr, Qr
          if rg then
            local Pn = {}
            for _, pt in ipairs(rg.pts) do Pn[pt.name] = pt.p end
            local okR, h_, q_ = pcall(botRagPose, Bd, Pn)
            if okR and h_ then Hr, Qr = h_, q_ end
          end
          if not e.backT and (not rg or (e.ragT > MP_RAG_MIN and (rg.comV == nil or rg.comV:length() < MP_RAG_REST_V)) or e.ragT > MP_RAG_MAX) then
            e.backT = 0
            log('I', logTag, string.format('Multiplayer: %s - down after %.1f s here: back to his own pose', tostring(e.name), e.ragT))
          end
          if e.backT then e.backT = e.backT + dt end
          local k = e.backT and math.min(1, e.backT / MP_RAG_BACK) or 0
          if Hr then
            for i = 1, Bd.nAnim do
              if Hr[i] and Qr[i] then
                local hw, hr = Hw[i], Hr[i]
                hw.x, hw.y, hw.z = hr.x + (hw.x - hr.x) * k, hr.y + (hw.y - hr.y) * k, hr.z + (hw.z - hr.z) * k
                local qn = (k > 0) and nlerpQ(Qr[i], Qw[i], k) or Qr[i]
                local qw_ = Qw[i]
                qw_[1], qw_[2], qw_[3], qw_[4] = qn[1], qn[2], qn[3], qn[4]
              end
            end
          end
          if k >= 1 or not rg then
            if rg and rg.mj and mjRagEnd then pcall(mjRagEnd, rg, w) end
            w.rag = nil
            e.rag, e.w, e.backT = nil, nil, nil
          end
        end
        for i = Bd.nAnim + 1, Bd.n do
          local p = Bd.parent[i]
          local qp = Qw[p] or ID_Q
          local q = Qw[i]
          if not q or q == qp then q = { 1, 0, 0, 0 } end
          q[1], q[2], q[3], q[4] = qp[1], qp[2], qp[3], qp[4]
          Qw[i] = q
          Hw[i] = qrotInto(Hw[i], q, Bd.off[i], Hw[p])
        end
        local pose = botFrames(Bd, Hw, Qw, hand and hand.curl, hand and hand.grip, hand and hand.shape, e.pool)
        -- (his body as shown here, in the world: a bullet from us finds him there - 35_health)
        local hf = e.hitFr or { ref = vec3(0, 0, 0), L = vec3(1, 0, 0), B = vec3(0, 1, 0), U = vec3(0, 0, 1) }
        e.hitFr, hf.F = hf, pose.bot
        local hp_ = Hw[Bd.idx.Hips]
        e.refPos = hp_ and vec3(hp_.x, hp_.y, hp_.z) or e.refPos
        e.remote, e.vid, e.shownT = true, vid, os.clock()
        -- (into his walker's frame here, as it is now: the pieces ride on it)
        local vpos = vec3(veh:getPositionXYZ())
        local ref = vpos + vec3(veh:getNodePositionXYZ(state.refId))
        local L, Bv, U = basisFrom(ref, vpos + vec3(veh:getNodePositionXYZ(state.leftId)), vpos + vec3(veh:getNodePositionXYZ(state.backId)))
        local F2 = e.F2 or { _joints = {} }
        e.F2 = F2
        local rx, ry, rz = ref.x, ref.y, ref.z
        local function intoP(d, p)
          d = d or vec3(0, 0, 0)
          local x, y, z = p.x - rx, p.y - ry, p.z - rz
          d.x, d.y, d.z = x * L.x + y * L.y + z * L.z, x * Bv.x + y * Bv.y + z * Bv.z, x * U.x + y * U.y + z * U.z
          return d
        end
        local function intoV(d, v)
          d = d or vec3(0, 0, 0)
          d.x, d.y, d.z = v.x * L.x + v.y * L.y + v.z * L.z, v.x * Bv.x + v.y * Bv.y + v.z * Bv.z, v.x * U.x + v.y * U.y + v.z * U.z
          return d
        end
        for nm, f in pairs(pose.bot) do
          if nm == '_joints' then for j, p in pairs(f) do F2._joints[j] = intoP(F2._joints[j], p) end
          else
            local g = F2[nm]
            if not g then g = {}; F2[nm] = g end
            g.o, g.x, g.y, g.z = intoP(g.o, f.o), intoV(g.x, f.x), intoV(g.y, f.y), intoV(g.z, f.z)
          end
        end
        e.poseOut = e.poseOut or {}
        e.poseOut.bot, e.poseOut.heads = F2, pose.heads
        updateProps(veh, e.poseOut)
        propsSendVisible(veh, true)
        propsSendHead(veh, true)
      end)
      if not ok and not c.mpErr then c.mpErr = true; log('W', logTag, 'Multiplayer walker: ' .. tostring(err)) end
      saveCtx(c); useCtx(prev)
    end
  end
end


-- A CAR INTO ANOTHER PLAYER'S CHARACTER, HERE: going into him faster than MP_HIT_V, its box reaching any of his
-- main joints (a little ahead of where it is, by how fast it's coming): his body thrown here (bodyOnly - his
-- walker is BeamMP's, never moved by us), from his pose as it is, by the car as it is in this game
MP_HIT_V = 3.0                           -- (m/s, the car against him)
MP_HIT_VMAX = 120                        -- (m/s: faster is a car reloaded / moved, not driven)
MP_HIT_OWN_HOLD = 2.0                    -- (s: his own car left out after he's out of it)
MP_RAG_MIN = 1.2                         -- thrown about here at least this long (s) ...
MP_RAG_REST_V = 0.6                      -- ... then, once slower than this (m/s) ...
MP_RAG_MAX = 4.0                         -- ... (or this long at most) ...
MP_RAG_BACK = 1.0                        -- ... eased back to his own pose over this long (s)
local HIT_BONES = { 'Hips', 'Spine2', 'Head', 'LeftUpLeg', 'RightUpLeg', 'LeftLeg', 'RightLeg', 'LeftFoot', 'RightFoot' }
function mpHitCheck(e, vid, Bd, Hw, dt)
  local hips = Hw[Bd.idx.Hips]
  if not hips then return end
  -- (the car he's getting into / out of, and for a moment after: his own - not a hit)
  local own = nil
  if e.car then
    pcall(function() local cv_ = MPVehicleGE.getVehicleByServerID(e.car); own = cv_ and cv_.gameVehicleID end)
    if own then e.ownCar, e.ownCarAt = own, os.clock() end
  elseif e.ownCar and os.clock() - (e.ownCarAt or -99) < MP_HIT_OWN_HOLD then own = e.ownCar end
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    if okI and id ~= vid and id ~= own then
      local okJ, jb = pcall(function() return v:getJBeamFilename() end)
      if not (okJ and tostring(jb):lower() == 'unicycle') then
        local vp = vec3(v:getPositionXYZ())
        if (vp - hips):length() < 9 then
          local okVel, cv = pcall(function() return vec3(v:getVelocity()) end)
          cv = okVel and cv or vec3(0, 0, 0)
          local rel = cv - (e.vR or vec3(0, 0, 0))
          -- (the car's own speed decides, not his walking into a parked one; a speed no car has is a car
          -- just reloaded or moved - not a hit)
          local sp = cv:length()
          if sp > MP_HIT_V and sp < MP_HIT_VMAX then
            local c, ax, ex = vehBoxNow(id, v)
            if c then
              local m = 0.10 + rel:length() * dt * 1.5
              for _, nm in ipairs(HIT_BONES) do
                local p = Hw[Bd.idx[nm]]
                if p then
                  local d = p - c
                  if math.abs(d:dot(ax[1])) < ex[1] + m and math.abs(d:dot(ax[2])) < ex[2] + m and math.abs(d:dot(ax[3])) < ex[3] + m then
                    return mpLocalRag(e, vid, Bd, Hw, id, cv, nm)
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
function mpLocalRag(e, vid, Bd, Hw, carId, carV, what)
  local w = { vid = vid, bodyOnly = true, refPos = vec3(0, 0, 0), L = vec3(1, 0, 0), B = vec3(0, 1, 0), U = vec3(0, 0, 1),
              poseH = {}, vWorld = e.vR or vec3(0, 0, 0), clock = 0, lagYaw = 0 }
  for i = 1, Bd.nAnim do w.poseH[i] = Hw[i] end
  local hips = Hw[Bd.idx.Hips]
  local okG, t = pcall(castRayStatic, hips + vec3(0, 0, 0.5), vec3(0, 0, -1), 30)
  local gz = (okG and type(t) == 'number' and t < 30) and (hips.z + 0.5 - t) or (hips.z - 0.95)
  w.ballStand, w.hAbove = gz, hips.z - gz
  w.hitByVeh = { id = carId, vel = carV }
  if not ragdollStart(w, vec3(0, 0, 0), 'car') then return end
  e.rag, e.w, e.ragT, e.backT = true, w, 0, nil
  log('I', logTag, string.format('Multiplayer: %s hit by a car here at %.1f m/s (its box at his %s) - thrown here, then back to his own pose', tostring(e.name), carV:length(), what))
end


-- ANOTHER PLAYER GETTING INTO / OUT OF HIS CAR: its door is his - swung open by his game, only copied here; our
-- walker standing by it pushed it shut here while he was still climbing out (in his game we went through it).
-- Ours passes through cars while he's at one near us, solid again once he's done and we're clear of it
MP_DOOR_NEAR = 5.0                       -- (m: his car this near our walker)
MP_DOOR_HOLD = 0.8                       -- (s: kept after he's done)
local doorGhosts = {}                    -- walker vid -> { id, veh, until_, mine } (per local player on foot)
function mpDoorGhost()
  if not mpOn() then return end
  local now = os.clock()
  local active = {}
  for _, p in ipairs(darsPlayers()) do
    local pv = darsPlayerVeh(p)
    local pid = pv and pv:getId()
    if pid and pv and tostring(pv:getJBeamFilename()):lower() == 'unicycle' and not (darsPlayerIsRider and darsPlayerIsRider(p)) then
      local w = walkers and walkers[pid]
      if w and w.refPos then
        active[pid] = true
        local dg = doorGhosts[pid]
        local near
        for _, e in pairs(mpPoses) do
          if e.car and now - (e.carAt or -9) < 0.5 then
            local okV, v = pcall(MPVehicleGE.getVehicleByServerID, e.car)
            local veh = okV and v and v.gameVehicleID and scenetree.findObjectById(v.gameVehicleID)
            if veh and (vec3(veh:getPositionXYZ()) - w.refPos):length() < MP_DOOR_NEAR then near = { id = v.gameVehicleID, veh = veh, name = e.name } end
          end
        end
        if near then
          if not dg then
            dg = { id = near.id, veh = near.veh, until_ = now + MP_DOOR_HOLD }
            doorGhosts[pid] = dg
            if not w.ghost then
              climbGhost(w, true); dg.mine = true
              log('I', logTag, string.format('Multiplayer: %s getting in / out of his car beside player %s - passing through cars meanwhile (his door left to him)', tostring(near.name), tostring(p)))
            end
          end
          dg.until_ = now + MP_DOOR_HOLD
          dg.id, dg.veh = near.id, near.veh
        elseif dg and now > dg.until_ then
          -- (solid again only once clear of his car - not from inside its door)
          local clear = true
          pcall(function()
            local c, ax, ex = vehBoxNow(dg.id, dg.veh)
            if c then
              local d = w.refPos - c
              if math.abs(d:dot(ax[1])) < ex[1] + 0.4 and math.abs(d:dot(ax[2])) < ex[2] + 0.4 and math.abs(d:dot(ax[3])) < ex[3] + 0.6 then clear = false end
            end
          end)
          if clear then
            if dg.mine and w.ghost and not w.climb and not w.rag then
              climbGhost(w, false)
              log('I', logTag, 'Multiplayer: solid to cars again (clear of his car)')
            end
            doorGhosts[pid] = nil
          end
        end
      end
    end
  end
  for pid, dg in pairs(doorGhosts) do
    if not active[pid] then
      local w = walkers and walkers[pid]
      if w and dg.mine and w.ghost and not w.climb and not w.rag then pcall(climbGhost, w, false) end
      doorGhosts[pid] = nil
    end
  end
end

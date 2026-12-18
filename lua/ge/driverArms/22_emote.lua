-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms: EMOTES ON FOOT - a wheel to pick one (its own key: pressed, it opens and stays open; the
-- mouse moves round it - the camera held still meanwhile; the same key again picks the one under it and
-- closes it), and a key to play the one picked. The middle finger (made in code), pointing, waving it off,
-- angry (clips: the whole body while he stands, the upper body over his walking / running), a breakdance
-- freeze (standing only). The one-handed ones use the hand on the side the camera looks, and change hands
-- as the camera goes round to his other side (as in the car). The finger / angry can set traffic on him
-- (a random chance, the cars he's aiming at): tailing him and honking, or trying to run him down.

EMOTE_SLOTS = 8                          -- slots round the wheel
EMOTE_RADIUS = 0.34                      -- the wheel's size on screen (outer radius, x the screen's height)
EMOTE_INNER = 0.42                       -- its hole (x the outer radius): the picked one's name shown in it
EMOTE_SWAP_T = 0.35                      -- changing hands as the camera goes round to his other side (s)
EMOTE_SIDE_DEAD = 0.2                    -- ... once it's this far round (the camera's direction . his left)
EMOTE_IN_T, EMOTE_OUT_T = 0.3, 0.4       -- a clip emote eased in / out (s)
EMOTE_AIM_RANGE = 100                    -- pointing: at what's under the camera's aim within this far, else along it (m)
EMOTE_AIM_SMOOTH = 0.12                  -- ... the spot followed this smoothly as the camera turns (s)
EMOTE_AIM_CHEST = 0.35                   -- ... his chest turned this share of the way toward it, his head ...
EMOTE_AIM_HEAD = 0.6                     -- ... this share of what's left (both within their limits)
EMOTE_STILL_V = 0.5                      -- standing (m/s): a clip emote with the whole body, else the upper body only
EMOTE_DEAD = 0.25                        -- the pointer this far out (0..1 of the wheel) before a slot is under it
EMOTE_MOUSE_PX = 0.5                     -- the mouse moved this far (x the wheel's radius) from where it was: all the way out
EMOTE_MOUSE_K = 3.0                      -- the mouse's turn of the camera -> the pointer (1 = the wheel's radius per this many rad)
EMOTE_FINGER_T = 2.6                     -- the finger: held this long (s), up and down included
EMOTE_AGGRO_CHANCE = 0.5                 -- the finger: the chance each car it's aimed at (near) takes it badly
EMOTE_AGGRO_RANGE = 40                   -- ... within this far (m)
EMOTE_AGGRO_COS = 0.7                    -- ... and this near the line he's aiming along (cos)
EMOTE_AGGRO_COOL = 20                    -- ... the same car not again for this long (s)
EMOTE_FINGER_OUT = 0.47                  -- the finger on foot: the hand this far ahead of the shoulder, at them (m) ...
EMOTE_FINGER_UP = 0.14                   -- ... this far above it ...
EMOTE_FINGER_SIDE = 0.04                 -- ... and out to his side
EMOTE_FINGER_ELBOW_UP = 5                -- (deg) the forearm tipped up this much more at the elbow
EMOTE_SWIVEL = true                      -- the finger: the elbow swung out so the shoulder takes some of the hand's turn, not all the wrist
EMOTE_SWIVEL_KEEP = 0.4                  -- (how much it would rather not swing - less: it swings more, the wrist less)
EMOTE_SWIVEL_MAX = 70                    -- (deg)
EMOTE_FINGER_BEND = 0.9                  -- how far the wrist bends the fingers up (1 = straight up)
EMOTE_PALM_SIGN = -1                     -- (which way the hand's palm faces in the character's rest pose: -1 down, 1 up)
EMOTE_RUNOVER = 0.45                     -- of those: this share try to run him down (the rest tail him and honk)

-- (clip: the clip's name; sided: made with the right hand - mirrored for the left; hand: the hands' shape -
-- 'point', 'open', 'fist' - on the hand doing it, or both; still: only standing, ended when he moves)
EMOTES = {
  { id = 'finger', name = 'Middle finger', sided = true, aggro = true },
  { id = 'point', name = 'Point', clip = 'emPoint', sided = true, hand = 'point',
    hold = { 96, 126, 4.0 }, aim = { 58, 96, 126, 158 } },   -- (its point held 4 s; aimed where the camera looks)
  { id = 'dismiss', name = 'Wave off', clip = 'emDismiss', sided = true, hand = 'open' },
  { id = 'angry', name = 'Angry', clip = 'emAngry', hand = 'fist', both = true, aggro = true },
  { id = 'freeze', name = 'Breakdance', clip = 'emFreeze', hand = 'open', both = true, still = true },
}
local function emoteDef(id) for _, e in ipairs(EMOTES) do if e.id == id then return e end end end

-- multiseat: the wheel / picked emote per player
emoteStates = emoteStates or {}
function emoteStateFor(player)
  local p = tonumber(player) or 0
  local E = emoteStates[p]
  if not E then E = { open = false, px = 0, py = 0, hover = nil, selected = 'finger', rot0 = nil }; emoteStates[p] = E end
  return E
end
function emoteStatesInit() emoteState = emoteStateFor(0) end
emoteState = emoteState or emoteStateFor(0)
local emoteCool = {}

local function playerWalkerW(player)
  local okV, v = pcall(darsPlayerVeh, tonumber(player) or 0)
  if not (okV and v) then return nil end
  return walkers and walkers[v:getId()]
end

-- the wheel's key: held, the wheel's open; let go, the emote the mouse is toward is picked and done at
-- once (the emote key repeats it after). Let go in the middle: nothing
function M.emoteWheelKey(down, player)
  local p = tonumber(player) or 0
  local w = playerWalkerW(p)
  local E = emoteStateFor(p)
  if down == nil then down = not E.open end                       -- (an old binding: press to open / close)
  if down then
    if not w or E.open then return end
    E.open, E.px, E.py, E.hover, E.rot0, E.m0 = true, 0, 0, nil, nil, nil
    return
  end
  if not E.open then return end
  E.open = false
  if E.hover and EMOTES[E.hover] then
    E.selected = EMOTES[E.hover].id
    log('I', logTag, 'Emote picked: ' .. EMOTES[E.hover].name)
    M.emotePlayKey(p)
  end
end

-- the play key: the emote picked, on foot
function M.emotePlayKey(player)
  local p = tonumber(player) or 0
  local w = playerWalkerW(p)
  if not w or w.rag or w.ko or w.climb or w.car then return end
  local id = emoteStateFor(p).selected
  local def = id and emoteDef(id)
  if not def then return end
  if w.emote and w.emote.id == id then
    if id == 'finger' then w.emote.t = math.min(w.emote.t, 0.35) end   -- (again while showing it: held longer)
    return
  end
  local T = EMOTE_FINGER_T
  if def.clip then
    local C = botClips and botClips()
    local clip = C and C[def.clip]
    if not clip then log('W', logTag, 'Emote ' .. id .. ': its clip (' .. def.clip .. ') is not loaded'); return end
    T = (clip.n - 1) / clip.fps
    -- (a held part: those frames stretched over the hold's time)
    if def.hold then T = (def.hold[1] + (clip.n - 1 - def.hold[2])) / clip.fps + def.hold[3] end
  end
  if def.still then
    local v = w.vWorld and math.sqrt(w.vWorld.x * w.vWorld.x + w.vWorld.y * w.vWorld.y) or 0
    if v > EMOTE_STILL_V * 2 or w.slide or w.jump then
      pcall(function() guihooks.trigger('Message', { ttl = 1.5, category = 'driverArmsEmote', icon = 'info', msg = def.name .. ': stand still first' }) end)
      return
    end
  end
  -- (the hand: picked on the first frame from where the camera looks - and changed as it goes round)
  w.emote = { id = id, def = def, t = 0, T = T, sideW = nil }
  if w.gun and w.gun.want then w.gun.want, w.gun.reload, w.gun.aimHeld = false, nil, false end   -- (the pistol put away for it - 34_pistol)
  log('I', logTag, string.format('Emote: %s', id))
  if def.aggro then
    local okA, eA = pcall(emoteFingerAggro, w)
    if not okA then log('W', logTag, 'Emote finger, traffic: ' .. tostring(eA)) end
  end
end

-- every frame (from the pose): the emote's weight, where the arm aims, the fingers
function emoteTick(w, dt, bodyYaw)
  local e = w.emote
  if not e or w.rag or w.ko or w.climb then
    w.emote, w.emoteArm, w.fingerCurl, w.handShape, w.pointAim = nil, nil, nil, nil, nil
    return
  end
  local def = e.def or emoteDef(e.id) or {}
  e.t = e.t + dt
  local up, down = 0.3, 0.35
  if def.clip then up, down = EMOTE_IN_T, EMOTE_OUT_T end
  -- (standing only: moving off, it's ended - eased out)
  if def.still then
    local v = w.vWorld and math.sqrt(w.vWorld.x * w.vWorld.x + w.vWorld.y * w.vWorld.y) or 0
    if (v > EMOTE_STILL_V * 2 or w.jump or w.slide) and e.t < e.T - down then e.t = e.T - down end
  end
  local k
  if e.t < up then k = e.t / up elseif e.t < e.T - down then k = 1 else k = math.max(0, (e.T - e.t) / down) end
  if e.t >= e.T then w.emote, w.emoteArm, w.fingerCurl, w.handShape, w.pointAim = nil, nil, nil, nil, nil; return end
  e.k = k
  -- (where he's looking, walker frame)
  local up3 = w.U or vec3(0, 0, 1)
  local cf = w.camFwd or (w.B * -1)
  local p = w.camPitch or 0
  local dW = cf * math.cos(p) + up3 * math.sin(p)
  local dL = vec3(dW:dot(w.L), dW:dot(w.B), dW:dot(up3))
  if dL:length() < 1e-3 then dL = vec3(0, -1, 0) end
  dL = dL:normalized()
  -- (which hand: the side the camera looks - his left (walker frame, as the pose has it) - changed over
  -- EMOTE_SWAP_T once the camera's gone round past EMOTE_SIDE_DEAD; 1 = the left hand, 0 = the right)
  if def.sided then
    local by0 = bodyYaw or 0
    local s = dL:dot(vec3(math.cos(by0), math.sin(by0), 0))
    local want = e.sideTo
    if s > EMOTE_SIDE_DEAD then want = 1 elseif s < -EMOTE_SIDE_DEAD then want = 0 end
    if want == nil then want = s > 0 and 1 or 0 end
    if e.sideW == nil then
      e.sideW = want
      log('I', logTag, string.format('Emote %s: %s hand', e.id, want == 1 and 'left' or 'right'))
    elseif want ~= e.sideTo then
      log('I', logTag, string.format('Emote %s: changing to the %s hand', e.id, want == 1 and 'left' or 'right'))
    end
    e.sideTo = want
    local st = math.min(1, dt / EMOTE_SWAP_T)
    if e.sideW < want then e.sideW = math.min(want, e.sideW + st) elseif e.sideW > want then e.sideW = math.max(want, e.sideW - st) end
  else e.sideW = 0 end
  local sw = e.sideW
  sw = sw * sw * (3 - 2 * sw)
  e.sideS = sw
  local kL, kR = k * sw, k * (1 - sw)
  if def.both then kL, kR = k, k end
  if def.clip then
    e.f = math.max(0, e.t) * 30
    -- (the clip's frame: a held part played slowly over its time)
    local hd = def.hold
    if hd then
      local fps = 30
      local t0 = hd[1] / fps
      if e.t <= t0 then e.fr = e.t * fps
      elseif e.t <= t0 + hd[3] then e.fr = hd[1] + (hd[2] - hd[1]) * ((e.t - t0) / hd[3])
      else e.fr = hd[2] + (e.t - t0 - hd[3]) * fps end
    else e.fr = nil end
    w.emoteArm, w.fingerCurl = nil, nil
    w.handShape = def.hand and { shape = def.hand, Left = kL, Right = kR } or nil
    -- (aimed: the arm in the clip's pointing frames turned to where the camera looks - what's under it)
    if def.aim then
      local fr = e.fr or e.f
      local a = def.aim
      local ka = 0
      if fr > a[1] and fr < a[4] then
        if fr < a[2] then ka = (fr - a[1]) / (a[2] - a[1]) elseif fr > a[3] then ka = 1 - (fr - a[3]) / (a[4] - a[3]) else ka = 1 end
      end
      ka = ka * ka * (3 - 2 * ka)
      local P = emoteAimPoint(w)
      if P then
        e.aimP = e.aimP and (e.aimP + (P - e.aimP) * math.min(1, dt / EMOTE_AIM_SMOOTH)) or P
      end
      w.pointAim = (ka > 0.005 and e.aimP) and { P = e.aimP, kL = ka * k * sw, kR = ka * k * (1 - sw) } or nil
    else w.pointAim = nil end
    return
  end
  w.pointAim = nil
  local jab = 0
  if e.t > up and e.t < e.T - down then jab = math.max(0, math.sin(2 * math.pi * (e.t - up) / 0.6)) end
  w.emoteArm = { k = k, kL = kL, kR = kR, dir = dL, jab = jab }
  w.fingerCurl = { Left = kL, Right = kR }
  w.handShape = nil
end

-- a clip emote in the walker's blend (from the pose's list - 13_bot): the whole body while he stands,
-- the upper body only over his walking / running; the right-handed clip mirrored for the left hand (the
-- two crossfaded while changing hands). Returns true while it has the whole body (his turning held)
function emoteBlend(w, C, out, spd, air)
  local e = w.emote
  local def = e and (e.def or emoteDef(e.id))
  if not (def and def.clip and e.k and e.k > 0.001) then return false end
  local clip = C[def.clip]
  if not clip then return false end
  local f = math.min(clip.n - 1, e.fr or ((e.f or 0) * clip.fps / 30))
  -- (standing: the whole body; eased over as he starts / stops moving)
  local still = (spd or 0) < EMOTE_STILL_V and not air
  e.fullW = e.fullW or (still and 1 or 0)
  local st = math.min(1, (w.dtLast or 0.016) / 0.3)
  e.fullW = e.fullW + ((still and 1 or 0) - e.fullW) * st
  local k = math.min(0.97, e.k)
  local fw = def.still and 1 or e.fullW
  local s = e.sideS or 0
  local kf = k * fw
  if kf > 0.001 then
    for _, o in ipairs(out) do o[3] = o[3] * (1 - kf) end
    if s < 0.999 then out[#out + 1] = { clip, f, kf * (1 - s), false } end
    if s > 0.001 then out[#out + 1] = { clip, f, kf * s, true } end
  end
  -- (the upper body: its share of the pose made up to k - the legs and the hips' place left as they are)
  local W = k * (1 - fw) / (1 - k)
  if W > 0.001 and botMaskUpper then
    local m = botMaskUpper(botData and botData() or nil)
    if m then
      if s < 0.999 then out[#out + 1] = { clip, f, W * (1 - s), false, nil, m } end
      if s > 0.001 then out[#out + 1] = { clip, f, W * s, true, nil, m } end
    end
  end
  return kf > 0.5
end

-- the finger at traffic: the cars he's aiming at, near, each a chance to take it badly - and then a
-- chance it tries to run him down (else it tails him, honking)
function emoteFingerAggro(w)
  if not (aggroProvoke and w.refPos) then return end
  local up3 = w.U or vec3(0, 0, 1)
  local cf = w.camFwd or (w.B * -1)
  local dir = vec3(cf.x, cf.y, 0)
  if dir:length() < 1e-3 then return end
  dir = dir:normalized()
  local now = os.clock()
  local nSeen, nAimed, nCool = 0, 0, 0
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    -- (another player's car or walker: a person - he doesn't 'take it badly' by the mod's hand)
    if okI and id and id ~= w.vid and not (walkers and walkers[id]) and not (mpRemote and mpRemote(id)) then
      local okP, x, y, z = pcall(function() return v:getPositionXYZ() end)
      if okP and x then
        local r = vec3(x, y, z) - w.refPos
        r.z = 0
        local d = r:length()
        if d > 1 and d < EMOTE_AGGRO_RANGE then nSeen = nSeen + 1 end
        if d > 1 and d < EMOTE_AGGRO_RANGE and r:dot(dir) / d > EMOTE_AGGRO_COS then nAimed = nAimed + 1 end
        if d > 1 and d < EMOTE_AGGRO_RANGE and r:dot(dir) / d > EMOTE_AGGRO_COS and now - (emoteCool[id] or -999) <= EMOTE_AGGRO_COOL then nCool = nCool + 1 end
        if d > 1 and d < EMOTE_AGGRO_RANGE and r:dot(dir) / d > EMOTE_AGGRO_COS and now - (emoteCool[id] or -999) > EMOTE_AGGRO_COOL then
          emoteCool[id] = now
          -- (he sees it: the driver reacts - a look, the horn, a gesture back)
          pcall(aggroProvoke, id, w.vid, 16, 'pedLook')
          if math.random() < EMOTE_AGGRO_CHANCE then
            local runOver = math.random() < EMOTE_RUNOVER
            pcall(aggroProvoke, id, w.vid, runOver and 92 or 38, runOver and 'pedRunOver' or 'pedTail')
            log('I', logTag, string.format('Emote: vehicle %d took the finger badly - %s', id, runOver and 'trying to run him down' or 'tailing him'))
          end
        end
      end
    end
  end
  log('I', logTag, string.format('Emote finger: %d cars within %d m, %d of them where he aimed (%d just had it)', nSeen, EMOTE_AGGRO_RANGE, nAimed, nCool))
end

-- the walking camera while the wheel's open (from walkCamApply's wrapper): its turn read as the pointer's
-- movement and taken back again - the camera stays where it was
function emoteCamPre(cam, player)
  local E = emoteStateFor(player or 0)
  if not (E and E.open) then return nil end
  local rv = cam.rotVec
  if not rv then return nil end
  return vec3(rv.x, rv.y, rv.z)
end
function emoteCamPost(cam, data, saved, player)
  local E = emoteStateFor(player or 0)
  if not (E and E.open and saved and cam.rotVec) then return end
  local d = cam.rotVec - saved
  E.px = E.px + d.x * EMOTE_MOUSE_K
  E.py = E.py - d.y * EMOTE_MOUSE_K
  local l = math.sqrt(E.px * E.px + E.py * E.py)
  if l > 1 then E.px, E.py = E.px / l, E.py / l end
  cam.rotVec = saved
  if not E.rot0 and data.res and data.res.rot then E.rot0 = quat(data.res.rot) end
  if E.rot0 and data.res then data.res.rot = E.rot0 end
  emoteHoverFrom(E, l)
end
-- (the slot the pointer's toward)
function emoteHoverFrom(E, l)
  l = l or math.sqrt(E.px * E.px + E.py * E.py)
  if l > EMOTE_DEAD then
    local a = math.atan2(E.px, -E.py)                             -- (0 straight up, clockwise)
    local n = EMOTE_SLOTS
    E.hover = (math.floor((a / (2 * math.pi)) * n + 0.5) % n) + 1
  else E.hover = nil end
end

-- the wheel drawn (each frame, with the mod's other on-screen bits) - a ring of segments round a hole, like
-- an action game's weapon wheel: the screen dimmed, dark glassy segments, the one under the pointer lit up
-- and pushed out with a bright rim, the one picked marked on its inner edge, its name large in the middle
-- (text at a size: the wheel's drawn in its own see-through window, whose font scale sizes the text -
-- the game's ImGui has no font handle to give the draw list)
local function wheelText(dl, txt, x, y, size, col)
  local base = 13
  local okB, fsz = pcall(im.GetFontSize)
  pcall(im.SetWindowFontScale, 1)
  if okB and fsz then base = fsz end
  pcall(im.SetWindowFontScale, size / base)
  local okT, ts = pcall(im.CalcTextSize, txt)
  local tw, th = (okT and ts and ts.x) or #txt * 7 * size / base, (okT and ts and ts.y) or size
  im.ImDrawList_AddText1(dl, im.ImVec2(x - tw * 0.5, y - th * 0.5), col, txt)
  pcall(im.SetWindowFontScale, 1)
end
local function wheelSector(dl, cx, cy, r0, r1, a0, a1, col)
  local n = math.max(2, math.ceil((a1 - a0) / 0.06))
  for j = 0, n - 1 do
    local b0, b1 = a0 + (a1 - a0) * j / n, a0 + (a1 - a0) * (j + 1) / n
    local c0, s0, c1, s1 = math.cos(b0), math.sin(b0), math.cos(b1), math.sin(b1)
    im.ImDrawList_AddQuadFilled(dl, im.ImVec2(cx + c0 * r0, cy + s0 * r0), im.ImVec2(cx + c0 * r1, cy + s0 * r1),
      im.ImVec2(cx + c1 * r1, cy + s1 * r1), im.ImVec2(cx + c1 * r0, cy + s1 * r0), col)
  end
end
local function wheelArc(dl, cx, cy, r, a0, a1, col, th)
  im.ImDrawList_PathClear(dl)
  im.ImDrawList_PathArcTo(dl, im.ImVec2(cx, cy), r, a0, a1, 32)
  im.ImDrawList_PathStroke(dl, col, 0, th)
end
function emoteDrawWheel()
  if not im then return end
  local flags = bit.bor(im.WindowFlags_NoDecoration or 0, im.WindowFlags_NoInputs or 0, im.WindowFlags_NoBackground or 0,
    im.WindowFlags_NoSavedSettings or 0, im.WindowFlags_NoFocusOnAppearing or 0, im.WindowFlags_NoNav or 0)
  for _, pl in ipairs(darsPlayers()) do
    local E = emoteStates[pl]
    if E and E.open then
      if not playerWalkerW(pl) then E.open = false
      else
        local vp = darsPlayerViewport(pl)
        if vp then
          -- (its own window: the player's view, see-through, taking no input - the mouse still turns the camera)
          im.SetNextWindowPos(im.ImVec2(vp.Pos.x, vp.Pos.y))
          im.SetNextWindowSize(im.ImVec2(vp.Size.x, vp.Size.y))
          im.Begin('##driverArmsEmoteWheel' .. (pl == 0 and '' or tostring(pl)), nil, flags)
          local okD, err = pcall(emoteDrawWheelIn, vp, pl)
          im.End()
          if not okD then error(err) end
        end
      end
    end
  end
end
function emoteDrawWheelIn(vp, player)
  local E = emoteStateFor(player or 0)
  local dl = im.GetWindowDrawList()
  local cx, cy = vp.Pos.x + vp.Size.x * 0.5, vp.Pos.y + vp.Size.y * 0.5
  local R = vp.Size.y * EMOTE_RADIUS
  local r0 = R * EMOTE_INNER
  -- (the mouse itself, no button held: how far it's moved since the wheel opened - toward a slice picks
  -- it; the camera's turn - with the button held - still works too)
  local okM, mp = pcall(im.GetMousePos)
  if okM and mp and mp.x and mp.x > -1e6 then
    if not E.m0 then E.m0 = { mp.x, mp.y }
    else
      local dx, dy = mp.x - E.m0[1], mp.y - E.m0[2]
      if dx * dx + dy * dy > 4 then
        local px, py = dx / (R * EMOTE_MOUSE_PX), dy / (R * EMOTE_MOUSE_PX)
        local l = math.sqrt(px * px + py * py)
        if l > 1 then px, py, l = px / l, py / l, 1 end
        E.px, E.py = px, py
        emoteHoverFrom(E, l)
      end
    end
  end
  local function col(r, g, b, a) return im.GetColorU322(im.ImVec4(r, g, b, a)) end
  -- (the screen dimmed behind it)
  if im.ImDrawList_AddRectFilled then
    pcall(im.ImDrawList_AddRectFilled, dl, im.ImVec2(vp.Pos.x, vp.Pos.y), im.ImVec2(vp.Pos.x + vp.Size.x, vp.Pos.y + vp.Size.y), col(0, 0, 0, 0.35))
  end
  local n = EMOTE_SLOTS
  local half = math.pi / n
  local gap = 0.025
  local fs = math.max(14, R * 0.072)
  for i = 1, n do
    local mid = (i - 1) / n * 2 * math.pi - math.pi / 2           -- (slot 1 straight up, then clockwise)
    local a0, a1 = mid - half + gap, mid + half - gap
    local em = EMOTES[i]
    local on = E.hover == i and em
    local picked = em and E.selected == em.id
    local rOut = on and R * 1.05 or R
    local fill = on and col(0.82, 0.84, 0.88, 0.5) or col(0.06, 0.07, 0.08, em and 0.78 or 0.5)
    wheelSector(dl, cx, cy, r0, rOut, a0, a1, fill)
    -- (the rims: a thin one round every segment, the lit one bright and thick)
    wheelArc(dl, cx, cy, rOut, a0, a1, on and col(1, 1, 1, 0.95) or col(1, 1, 1, 0.12), on and 4 or 1.5)
    if picked then wheelArc(dl, cx, cy, r0 + 5, a0, a1, col(0.33, 0.68, 1.0, 0.95), 5) end
    -- (the name, across the middle of its segment)
    local rm = (r0 + rOut) * 0.5
    local tx, ty = cx + math.cos(mid) * rm, cy + math.sin(mid) * rm
    if em then
      wheelText(dl, em.name, tx, ty, on and fs * 1.12 or fs, on and col(0.04, 0.04, 0.05, 1) or col(1, 1, 1, 0.92))
    else
      wheelText(dl, '-', tx, ty, fs, col(1, 1, 1, 0.25))
    end
  end
  -- (the hole: the one under the pointer - or the one picked - its name large)
  im.ImDrawList_AddCircleFilled(dl, im.ImVec2(cx, cy), r0 - 8, col(0.02, 0.02, 0.03, 0.72), 64)
  wheelArc(dl, cx, cy, r0 - 8, 0, 2 * math.pi, col(1, 1, 1, 0.18), 1.5)
  local show = (E.hover and EMOTES[E.hover]) or nil
  local title, sub
  if show then title, sub = show.name, 'let go to do it'
  else
    for _, em in ipairs(EMOTES) do if em.id == E.selected then title = em.name end end
    title, sub = title or 'Emotes', 'move the mouse toward one'
  end
  wheelText(dl, title, cx, cy - fs * 0.45, fs * 1.45, col(1, 1, 1, 1))
  wheelText(dl, sub, cx, cy + fs * 0.85, fs * 0.72, col(1, 1, 1, 0.6))
end

-- what the camera's aimed at: the world under its centre (the static world, the cars near the line), else a
-- point along it EMOTE_AIM_RANGE away
function emoteAimPoint(w)
  local wp = (w and w.player) or 0
  local okC, cp, cf = pcall(function()
    local p = darsCamPos(wp)
    local f = darsCamFwd(wp)
    if not (p and f) then return nil end
    return vec3(p.x, p.y, p.z), vec3(f.x, f.y, f.z)
  end)
  if not (okC and cp and cf) or cf:length() < 1e-3 then return nil end
  cf = cf:normalized()
  local best = EMOTE_AIM_RANGE
  local okR, t = pcall(castRayStatic, cp, cf, EMOTE_AIM_RANGE)
  if okR and type(t) == 'number' and t > 0.5 and t < best then best = t end
  -- (the cars: the nearest whose middle passes within its size of the line)
  local okV, vehs = pcall(function() return getAllVehicles and getAllVehicles() or {} end)
  for _, v in ipairs(okV and vehs or {}) do
    local okI, id = pcall(function() return v:getId() end)
    if okI and id ~= w.vid and not (walkers and walkers[id]) then
      local okP, x, y, z = pcall(function() return v:getPositionXYZ() end)
      if okP and x then
        -- (another player on foot: a person-sized target at his chest, not a car's)
        local okJ, jb = pcall(function() return v:getJBeamFilename() end)
        local person = okJ and tostring(jb):lower() == 'unicycle'
        local rad = person and 0.45 or 1.6
        local c = vec3(x, y, z + (person and 1.0 or 0.6)) - cp
        local along = c:dot(cf)
        if along > 1 and along < best then
          local off = (c - cf * along):length()
          if off < rad then best = along - math.sqrt(math.max(0, rad * rad - off * off)) end
        end
      end
    end
  end
  -- (never at or near himself: the camera behind him, the middle of the screen is on him - aimed there, his
  -- hand came back to his own face. The point kept well out past him along the line)
  if w.refPos then
    local chest = w.refPos + (w.U or vec3(0, 0, 1)) * 0.55
    local past = (chest - cp):dot(cf) + EMOTE_AIM_PAST
    if best < past then best = past end
  end
  return cp + cf * best
end
EMOTE_AIM_PAST = 2.5                     -- (aimed at least this far out past his chest, m)

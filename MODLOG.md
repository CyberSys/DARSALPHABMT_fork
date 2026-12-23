# MODLOG — DARSALPHABMT skins + weapons

Mod: `R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT` (unpacked; not re-zipped).
Work folder: `R:\TMP\dars-work` (bake tools + backups). Game: `R:\Games\BeamNG.drive.v0.40.1`.

## Delivered
### 1. 29 Mixamo player characters
`vehicles/common/driverArms/skins/<id>/<id>.dae` (+ `textures/`, `<id>.materials.json`, `<id>.json`).
Ids: adam alex brian bryce chad david elizabeth gasmask james jody joe josh kate leonard lewis louise
martha maynard megan pete roth shannon sophie steve suzie swat swatguy xbot ybot.

Selection: Vehicle Config > Parts on the walker > Character -> `driverArms_char_<id>` (new parts in
`vehicles/unicycle/driverArms_walker.jbeam`). Kept in `settings/DARS/walkerGear.json`, used in the car
and on foot.

Code:
- `lua/ge/driverArms/29_skins.lua` (new, added to the load list in `lua/ge/extensions/driverArms.lua`):
  the table, per-skin DAE/meta/materials paths and the unique mesh-prefix code.
- `27_gear.lua` `charSelected()` accepts `driverArms_char_<id>`.
- `30_skindrv.lua`: `skSrcFor` returns the chosen skin's DAE; `srcMark` uses its code; `skinMetaGet` reads
  the per-skin JSON; `skCreate` loads the skin's materials; feet are only hidden when the model actually
  has the gear-shoes mesh (Mixamo characters have their own shoes).
- `CHANGES-skins-weapons.txt` (what/how), `tools/skins/` (bake pipeline + README + validate.py).

Bake (tools/skins): Mixamo cm/Y-up -> m/Z-up `(x,-z,y)*0.01`; strip `mixamorigN_` prefixes; split the body
by dominant bone into dars_skin / _head / _neck / _hands / _feet; rebuild skin controllers with
identity-rotation bone nodes and IBM = translate(-rest); copy the helmet + pistol from the mod's own
skin.dae; textures downscaled to 1024 px. `validate.py` passes for all 29.

### 2. 8 weapons (GTA IV WeaponInfo.xml as the reference)
In `34_pistol.lua`: a `WEAPONS` table (mesh, mag, gap, auto, pellets, range, dmgK, spread, bloom, recoil,
ads, fov, sfx, muzzle, foregrip) and the code that uses it: cycling (next/prev/wheel; past the ends =
holster), per-weapon ammo and magazine, auto fire for SMGs/rifles (held trigger in `pistolFrame`),
semi-auto otherwise, shotgun pellets (8), per-weapon sound, muzzle/flash position, sight height and
aim FOV, HUD name + rounds, damage multiplier passed to `healthBullet` (35_health.lua).

Weapons: Pistol 15, Combat Pistol 9, Micro SMG 30 auto, SMG 30 auto, AK 30 auto, M4 30 auto,
Sniper 5, Combat Shotgun 8x8 pellets.

Models: 5 parts each (body/slide/trigger/lever/mag) on the same `DarsGun*` bones, injected into every
character DAE (skin/skin_drv/racer/racer_drv + all 29 skins) by `tools/skins/add_weapons.py`; meshes
`dars_gun_<id>_<part>`. Materials `dars_weapon_metal/polymer/wood` in `pistol/main.materials.json`, textures
in `pistol/weapon_*.color.png`. Sounds `smg_shot_1..3, rifle_shot_1..2, sniper_shot, shotgun_shot` in
`art/sound/driverArms` (synthesised). 30_skindrv shows only the current weapon's meshes (`GUN_MESHES`).

## Verification
- `tools/skins/validate.py`: 29 Lua ids == 29 folders; every skin DAE parses; body + all weapon meshes
  present; every texture path exists; 8 weapons' 5 meshes in the driver model. All JSON parses.
- Blender 4.2 (before the MCP drop): injected `racer.dae` imports with 60 meshes; skin.dae with 62;
  weapon parts have the right bounds/materials.
- Skeleton/weights: baked bones match Mixamo joints to 2e-6 m; all 27,850 weight rows sum to 1.
- In game: **not confirmed**. The game on this machine crashes at startup:
  Vulkan -> "Vulkan failed to create swapchain" / device lost (AMD driver, `amdvlk64.dll` in the crash
  report); D3D12 -> a C++ crash on a secondary thread during start-up, before a mission loads, also with
  an isolated user folder containing only this mod. `-windowed` additionally hits a 0.40.1 Lua bug
  (`setFullScreen` nil in `client/parseArgs.lua`). The user's game-settings were switched to D3D12 for the
  test and **restored to Vulkan** afterwards; `walkerGear.json` is back to `driverArms_char_josh`, which is
  one of the new skins.
- `beamng-mcp` can't connect to this retail install (`BNGDisconnectedError`, tech-only path).

## Backups
- `R:\TMP\dars-work\backup\originals\` — the original 4 character DAEs + pistol materials before weapons.
- `R:\TMP\dars-work\backup\game-settings.D3D12.json` — the settings file as used for the D3D12 test.
- `C:\Users\CyberSys\.universal-modder\backups\beamng-dars-settings\...zip` — settings/DARS before changes.

## Next step for the human
Launch the game (Vulkan), get on foot, Vehicle Config > Parts > Character, pick a skin; draw a weapon and
cycle with the mod's "next/previous weapon" key or the mouse wheel. Check the console (~) for
"driverArms" / "Skinned character" warnings and send a screenshot of a skin and a rifle if anything is off
(offset, twisted hand, texture).

## Second round (after the in-game check, 2026-12-16)
Log evidence from the user's session:
- `|W| Collada Shape warning: Failed to find bone 'RightEye'/'LeftEye' ... defaulting to instance_controller parent
  node 'walkg_dars_gun_...'` on the GasMask model -> added the eye bones (newer Mixamo rigs have 65 bones, no eyes).
- Hundreds of `|E|collada| Duplicate mesh found: 'dars_gun_...' in .../skins/<id>/<id>.dae` -> all skins shared mesh
  names; now every skin's meshes are `<id>_...` and Lua prepends the skin prefix (30_skindrv S.meshPre).
- Skin materials JSON had no baseColorMap and textures/ was empty for ALL skins: material_texture only followed
  direct surfaces; fixed sampler -> surface -> image chain and primitive symbol -> material target
  (`Ch35_bodySG -> Ch35_body`, from instance_controller/bind_material). All skins now textured (except Y-Bot/X-Bot).
- Weapons: wrong axis convention (authored z-up, left-handed vs the pistol's z-down, x offset 0.018) and wrong
  bind space (local coords + identity IBM instead of rest-world bind like the pistol). Rebuilt in Blender
  (tools/skins/blender_weapons.py, one weapon at a time), converted to the pistol's frame, each moving part
  stored in inverse hold-frame local space, injected as rest-world bind (R_g + local, IBM = translate(-R_g)).
  Not injected into skin_drv/racer_drv (no DarsGun bones).
- Skeleton rest = bind pose from inverse IBMs. James's node rest was an arms-down pose while his mesh is bound
  T-pose (0.92 cm / up to ~128 deg off) -> his skin was broken; fixed by using inv(IBM) translations.
- Added TRANSFORM param to stride-16 accessors -> Blender 5.3's pycollada can import the DAEs now.
- Verified in live Blender 5.3: gasmask.dae imports as 46 skinned meshes, 1 armature (75 bones); posing RightArm
  moves the hands mesh 23 cm; p99 edge stretch 1.13 under a 45 deg arm bend + 25 deg spine twist.
- Blender preview reset to rest pose, injected weapon parts hidden; GasMask with its textures rendered via look().
Reminder: the assistant's model cannot view images/screenshots (tool returns "this model does not support image
input"); visual checks rely on the user looking at the game/Blender and on numeric/log analysis.

## 2026-12-16 21:50 - Fans root cause found: malformed float_array counts
- Compared our generated DAEs to backup/originals: every `<float_array>` written by bake_skin.py source()
  and add_weapons.py geometry sources had count = number of rows (vertices), not total floats; controller
  bind sources had count=70 instead of 1120. Original DAEs have 0 mismatches. Engine reads by that count ->
  scrambled vertices/fans; injected new weapons had the same bug + accessor count wrong for 2D arrays.
- Fixed source() / add_weapons.py counts (+ ravel pos/nrm/uv). Deduped identical Mixamo primitives
  (GasMask/James/Lewis/Maynard/SWAT/Steve/SwatGuy export the same indices under 2-3 materials).
- Fixed meta mesh triangle count (removed //3). Re-baked all 29 skins, synced to mod skins/, re-injected
  weapons into skin.dae + racer.dae, validate.py ALL OK (now checks array counts + duplicate primitives),
  manifest rewritten (608 files), tools/skins copies synced.
- Awaiting user restart/screenshot to confirm in game.
- Note: MODLOG.md is kept in sync between R:\TMP\dars-work\MODLOG.md and the mod root (committed in the fork).

## 2026-12-18 — in-game check after the fans fix; repository pushed; texture issue open
- User confirmed in game (5 screenshots from the walker test scene): the stretched black "fans" are GONE on the
  added skins after the float_array count fix. The character now renders as a normal skinned body with the
  right pose and the helmet/weapons visible.
- Still broken: TEXTURES on the added (Mixamo) skins. Screenshots show wrong colours / patches / material
  mix-ups on the baked Mixamo characters (see C:\Users\CyberSys\Downloads\*.jpg from 2026-12-18);
  investigation starts in this session.
- Repository: https://github.com/CyberSys/DARSALPHABMT_fork (was empty; first push = this mod version).
  Git repo root = R:\R@M\Install\ForBeamNG\mods\unpacked\DARSALPHABMT (branch main, remote origin).
  Remote URL: https://github.com/CyberSys/DARSALPHABMT_fork.git
- Working files live outside the game: R:\TMP\dars-work (out/<id>/ staging + tools); copies of the bake
  tools are in the mod at tools/skins/. Backup originals (before edits): R:\TMP\dars-work\backup\originals\.
- Restore/rollback path: git checkout in the mod folder for code/data; backups of the original game DAEs
  and game settings remain in R:\TMP\dars-work\backup\ and
  C:\Users\CyberSys\.universal-modder\backups\beamng-dars-settings\.
- Verification commands: `uv run --with numpy --with pillow python validate.py` (from R:\TMP\dars-work) -> ALL OK;
  `uv run --with xxhash python fix_manifest.py --write` after any mod file edit.

## 2026-12-18 10:10 — texture artifacts fixed: Mixamo UV/normal index streams
- User reported that the fans are gone (confirmed) but the added skins' TEXTURES are wrong in game (5 screenshots:
  camo/armour characters, SWAT, women — colours/patterns scrambled, "textures not in place").
- Root cause: Mixamo/Blender Collada has SEPARATE index streams for VERTEX, NORMAL and TEXCOORD in every
  primitive (`p` has 3 indices per corner: VERTEX offset 0 -> position, NORMAL offset 1 -> per-corner normal,
  TEXCOORD offset 2 -> per-corner UV0; e.g. GasMask Position 21100 verts, UV0 24635, Normal0 370539).
  bake_skin.py only read the VERTEX column and used uv[vertex_index] / no normals, so every baked UV was
  wrong -> scrambled textures; normals were missing entirely. dae_lib also overwrote TEXCOORD set 0 with
  the last TEXCOORD set on characters with UV0/UV1/UV2 (SWAT) and computed the primitive stride from the
  collapsed sem dict.
- Fix: dae_lib.py keeps TEXCOORD set 0 and computes stride from all inputs; bake_skin.py reads per-corner
  VERTEX/NORMAL/TEXCOORD columns and their own source arrays, emits one output vertex per (position, uv,
  normal) corner, welds equal normals (rounded 1e-4) to keep vertex counts close to the old ones, transforms
  and writes normals, and matches skin weights by the POSITION index. Verified numerically: baked corner
  UVs/normals equal the source corners (0 mismatches on sampled/all checked triangles) and arrays have
  correct counts. Blender 5.3 previews of gasmask, swat, elizabeth, james render with correct textures
  (VLM check: no artifacts; SWAT uses Soldier_head_diffuse on the head, Soldier_Body_diffuse on the body).
- Duplicate Mixamo primitives (identical index lists under several materials): keeping first per triangle
  now picks by region/material score, so SWAT's head mesh uses Soldier_head6 (head texture) instead of the
  first body material; eyelash materials are deprioritised. All 29 skins re-baked, synced to mod skins/,
  validate.py extended (requires uv+nrm arrays on dars_skin meshes) -> ALL OK, tools/skins/ synced.
- Manifest re-hashed after the commit that pushed the mod to https://github.com/CyberSys/DARSALPHABMT_fork
  (first push commit 540cb19 on main). This texture fix is the next commit on the same branch.
- Next: user restarts/reloads and checks textures in game; confirm with a screenshot.

## 2026-12-18 19:40 — shooting fixed; placeholder weapons replaced with Sketchfab models
- Shooting diagnosis in the running game via its built-in MCP (mcp_server on 127.0.0.1:29292, run_lua
  + getfenv get access to the driverArms E table): weapon draw/fire/tryFire/fire()/healthBullet work
  (ammo drops, holes/dust spawn, recoil/bloom set). Two real problems found:
  1) driverArmsWeaponFire / Reload / Next / Prev had NO default bindings (core_input_bindings:
     getControlForAction returned nil) - the left mouse button was bound only to driverArmsUse, so
     clicking did nothing while the gun was drawn. Fix: mouse_driverArms.json binds fire to button0
     (Use is ignored while the pistol is drawn - 44_use.lua busy()), new keyboard_driverArms.json binds
     reload to G; input action descriptions + README updated.
  2) fire() built sniper/shotgun sound names as 'sniper_shot1'/'shotgun_shot1' (sfxN=1) while the files
     are sniper_shot.ogg / shotgun_shot.ogg -> FMOD failed to load. Fix: only append the random index
     when sfxN > 1.
- Verified live: all 8 weapons cycle, fire (semi/auto), decrement ammo, make holes; no FMOD errors
  after the fix; screenshots from the running game (MCP screenshot + CPU VLM check) confirm the M4, AK
  and Sniper are held correctly (barrel forward, left hand on foregrip, textured real models).
- 7 placeholder weapons replaced with CC-BY models from Sketchfab downloaded/imported through Blender
  MCP (one model at a time in the live Blender, each inspected and rendered to weapon_previews/):
  deagle = Desert Eagle Pistol (steingames), micro = Micro Uzi (FFeller), mp5 = HK MP5-Submachine Gun
  (BravoCastle), ak = AK-47 Game Ready (billyjackman3d), m4 = M4A1 Carbine (MrM0lten),
  sniper = Modern Sniper Rifle Free Lowpoly (dan741vlasov), shotgun = Mossberg500 Shotgun low-poly
  (skaf13). Credits in CREDITS-weapons.txt.
- Adaptation: blender_weapon_export.py normalizes orientation/scale/origin (authoring x right, y forward,
  z up), decimates to 3.4-6k tris (total ~33k tris per character), splits real pieces (separate mags on
  micro/mp5/ak/m4/sniper, slide/bolt on deagle/micro/mp5/ak, pump forend on shotgun; tiny hidden dummies
  for pieces a model does not have), converts to the game gun frame + bone-local hold frames, exports
  textures (17 files, downscaled to 1024) and material map (20 materials dars_weapon_<key>).
- add_weapons.py extended: per-weapon material names/textures (weapon_materials.json), writes material
  defs to DAE + materials JSON, copies textures to pistol/. Re-injected into skin.dae, racer.dae and all
  29 skins (80 s); Lua WEAPONS meta updated to the new geometry (muzzles, sights, foregrips); validate.py
  ALL OK (micro muzzleY threshold adjusted). tools/skins synced (add_weapons, blender_weapon_export,
  validate, weapon_models/, README), CREDITS-weapons.txt added, README controls updated.
- In-game live test left the game paused with the weapon put away; needs user restart/check for bindings.

## 2026-12-18 22:40 — local multiseat support (up to 4 players, split screen / multiple cameras)
- Goal: DARS behaviour in BeamNG 0.40 local multiseat like single player, per player (own character,
  controls, camera, car exit/enter, visibility, separate ammo/health/stamina, HUD).
- Root causes in DARS: one global playerCtx / lastPlayerVid / walker / walk camera / CAR_PENDING /
  CAR_HOLD / PAX_VID, only getPlayerVehicle(0)/be:getPlayerVehicleID(0)/getPlayerPresence(0), actions
  called without the game's PLAYER index, one skinned model key ('walk'/'drv') shared, HUD drawn only
  on the main viewport / player 0.
- Implementation:
  * New `lua/ge/driverArms/00_multiseat.lua` (loaded first): darsPlayers(), darsPlayerVeh/Vid/CtxId,
    darsPlayerOfVeh, darsWalkerPlayer, darsDrvKey / darsWalkKey (drv/walk, drv1..3/walk1..3),
    per-player camera getters (darsCamPos/Quat/Fwd/Right/Up/Fov/Name with the player's ctxId),
    darsPlayerViewport (split-screen compositeRect + ImGui main viewport origin), darsIsPlayerCtx.
  * 10_drivers.lua: preRenderAll loops all active players (per-player vehicle change detection,
    passenger ctx per player, ctx state.player, own walkerFrame/onPreRender/walkCamHook, own
    CAR_PENDING/CAR_HOLD, per-player lastVid / paxEnterT, AI pick skips every player's driven car
    and keeps passenger/waiting cars, AI hide/status skip all player ctxs); fbdTick loops players
    (per-player camera data/ctxId, driver camera names, passenger FOV); onUpdateInner hides the
    snowman for every on-foot player; _msDump/_msJson debug helper for live tests.
  * 30_skindrv.lua: per-player model keys (drvN/walkN) with their own cache/mesh prefixes and their
    own Mixamo character for players 1..3 (darsCharForPlayer), skinDrvWanted/skinWalkWanted/
    skinDrvHide/skinWalkState per player; fixed temp-file clean prefix collision (dars_drv matched
    dars_drv1...) by using dars_<key>_<time>_<serial>; AI driver model released when a player takes
    a car over (skinAiFollow requires state.isAI).
  * 12_walker.lua: walkerFrame(dt, veh, firstPerson, player) stores w.player, uses walkN skin and
    player cfg; walkerFirstPerson(veh, player) uses the player's ctx camera; walkerOnFoot(player);
    first/third-person choice per player (walkThird[p]); walkCamHook(veh, player) wraps the
    unicycle camera of the player's own context; trackCamMode remembers which player switched
    (wrapped core_camera.setVehicleCameraByIndexOffset).
  * 19_car.lua: carToggle(player), driverWalker(player), per-player CAR_PENDING_BY / CAR_HOLD_BY,
    carSeatW/passengerCamOf with player ctx camera/driver data, carHasDriver skips any player's
    car, carEnterFinish/getInVehicle/requestEnterSeat/requestUnseatedPresence/setOccupied with the
    player, wrapper passes player to carToggle and orig.
  * 39_occupant.lua: passengerSeatOf(vid, player), passengerCamOf(..., player) use the player's
    presence and camera context.
  * 03_vehicle / 08_frame / 06_reach / 22_emote / 34_pistol / 35_health / 44_use / 13_bot / 23_sfx /
    09_ui / 28_posedit / 14_climb / 04_pieces: all remaining
    getPlayerVehicle(0)/getPlayerPresence(0)/getActiveCamName(0)/core_camera.get*()/isDriverCam()
    per-player assumptions replaced with the player's own vehicle/ctx/camera; action entry points
    take (player or 0): weaponFire/Aim/Reload/Next/Prev/Scroll, toggleGun, playerWalker, camRay,
    pistolOff (keeps every on-foot player's gun), pistolDrawHud + healthDrawHud draw per player
    viewport, emote wheel state per player (emoteStates[p]), useKey/useTick per player, gesture /
    crashRecover in the player's car ctx, walkerJump/Sprint/CrouchKey/Strafe/Aim per player.
  * fullBodyDriver.lua / driverArmsLean.lua: ctxId from data.player for getCameraDataById /
    getDriverCameraNameById / getCameraFov, and player passed to getCameraLean/getCameraAim.
  * Actions driverArms.json: every DARS action passes PLAYER (the game's _replaceCmd replaces it
    with the binding's player index); InputMap defaults unchanged.
- Live verification via game MCP (run_lua, split screen 2 players):
  * p0 LIAZ677 / p1 GAZELLE3221: both ctx=true, skinOn=true, separate models drv (leonard.dae) and
    drv1 (bryce.dae); both on foot: walk / walk1 models visible, drv/drv1 hidden; old AI model
    ai01 released when player took the car.
  * p1 toggleWalkingMode(1) exits only p1 to his own unicycle (walker=true wplayer=1), p0 keeps his
    car driver; p0 exit/enter tested (LIAZ -> unicycle -> walk to GAZELLE door -> seated).
  * Per-player walk camera: walkCamToggle(1) toggled only p1's camera distance (~0.97 m <-> 3.08 m).
  * Per-player guns: weaponNext/fire with player 1 changed only p1 ammo (15->14) while p0 stayed
    15/off; then p0 drew/fired: p0 15->14, p1 unchanged; separate hp=100.
  * No DARS errors/warnings in beamng.log after reload + tests; validate.py ALL OK; manifest re-hashed.
- Note: reload_lua in this session resets the 'multiseat' setting to false (game-side test quirk);
  re-set settings.multiseat=true + core_multiseat.getAssignedPlayers(devices,true,true) for tests.
- Next: user runs 3-4 players with real devices and checks visuals; gamepad players bind DARS
  actions on their pad in Controls.

## 2026-12-19 00:30 — multiseat: passenger seats in occupied cars (seatless old cars too), GTA-style ejection
- Bug report: when one player tries to sit into a car where another player already sits, the picture froze on
  both split-screen halves; exiting resumed it but the other player's skin vanished and the exiting player's
  camera detached from his character (character still controllable). Same expected for players 3/4. Wanted:
  take a free seat instead of the occupied one, plus GTA-4-style "throw out of car" when forcing a seat.
- Cause: old mod cars (TLX2014, lada2101, mate30, Niva, GAZELLE...) have no game seat system
  (gameplay_seatOccupants.usesSeatSystem == false). The game put the second local player into the same
  vehicle with permissionMode 'unrestricted' and no seat id; DARS's passengerSeatOf returned nil for both,
  so both players shared the SAME driver context ctxs[vid] (state.player overwritten twice per frame, same
  props/pose/skin state -> broken models/cameras, and the game gave both players unrestricted driving control).
  DARS's own get-in animation also always aimed at the driver seat / refused occupied cars.
- Fix:
  * 39_occupant/00_multiseat: fake passenger seats for seatless cars / unseated passengers:
    dars_rear, dars_rear2, dars_rear3 (paxFakeLocal offsets per slot); SEATLESS_DRIVER[vid] tracks the driver.
    darsSeatlessTick (called from 10_drivers every frame): first player in a seatless car = driver
    (unrestricted), others = permission 'passenger' (game blocks their driving action maps) with separate
    pax contexts; when the driver leaves, the first remaining player is promoted to driver. A hold keeps an
    ejector walking to the car as its incoming driver while the enter walker exists.
  * 19_car: carChooseSeat(veh, player, {eject}) - seat-system cars: free driver seat, else free passenger
    seat, never another player's seat (full -> vehicle-full message, key consumed so the game cannot push
    him into an occupied seat); seatless cars: driver place or first free made-up passenger place.
    carToggle uses it (DARS climbs into the free seat); carUpdate enters real seats with
    requestEnterSeat(vid, seatId, player), fake seats with getInVehicle + setPlayerPermissionMode('passenger')
    and seatless drivers with 'unrestricted' + SEATLESS_DRIVER. carHasDriver now only counts AI/traffic/dummy
    drivers, so a car with a local player is joinable in a free seat.
  * GTA-style ejection: action driverArmsEject -> M.ejectKey(PLAYER) (keyboard default Y); picks the driver
    (else first passenger) of another local player in the nearest parked car, eject via
    gameplay_walk.setWalkingMode(true, nil, nil, true, occupant) + shove away from the car, then enters the
    freed place via carToggle (hold keeps the ejector the car's driver in seatless cars).
  * 10_drivers: never share one ctx between two players (safety fallback: second gets a pax ctx); pickAICars
    skips seatless cars with local players even while only a passenger is inside (no AI driver hijack).
  * Pax fake-seat camera: fullBodyDriver calls driverArms.getPaxSeatOffset(vid, player) and shifts data.res.pos
    to the fake seat (across / a seat back behind the driver) - mouse look unchanged; fbdTick keeps the FBD
    camera for fake-seat passengers; 08_frame hides the pax head in that first-person view.
  * 03_vehicle/08_frame/19_car updated for the new fake seat ids (darsIsFakeSeat/paxFakeLocal).
- Live verification (3 players in seatless cars lada2101/mate30/Niva, game MCP run_lua at low fps):
  * p1 enters p0's lada (carChooseSeat -> dars_rear, carSeatW ok, carToggle walk started); 3 players in one
    lada: p1 driver unrestricted, p0 pax dars_rear, p2 pax dars_rear2 - three separate contexts, drv/drv1/drv2
    all posed and visible, distinct camera positions, permissions passenger for pax, no AI model hijack.
  * driver exits: p0 promoted to driver (unrestricted, ctxs[55330]), p2 stays pax dars_rear; skins/cameras ok.
  * ejectKey(0) with p1 driver + p2 passenger in lada: ejectKey true, p1 ejected to unicycle 70651, p2 stayed
    passenger, hold kept p0 as incoming driver, lada not picked by AI; p0 entering became driver (unrestricted),
    p2 passenger dars_rear, AI model released. Camera quats changed on rotate_yaw_relative for all 3 views,
    FBD visible, frames advancing, no DARS errors/warnings in beamng.log.
  * Restored test state to p0 lada2101, p1 mate30, p2 Niva (each driving own car, skins posed).
- Note: game crashed once during testing with Vulkan device lost (GPU driver), not a Lua/DARS error; after
  user relaunch reload_lua reset settings.multiseat to false once - re-set true + getAssignedPlayers to test.

## 2026-12-19 — passenger-seat bug in single player, no automatic driver promotion, per-config seats editor, walker carry, real MP checks
- Bug report (single player): sitting in a passenger seat while the driver's seat was occupied showed a flickering extra
  character (looked like an NPC driver); after getting out he stayed in the car and trying to sit again froze the game.
- Cause: DARS's own AI driver. `pickAICars` allowed any car in `PAX_VIDS` (a car a local player rides in as a passenger)
  to be picked for an AI driver, so `ai01` was created on the player's car while he sat in `occupant.RL` of the Burnside
  Special. Getting out from a passenger seat also never marked the car empty (`SHARED.emptyCars`/`darsEmptyCar`). RLS
  Vehicle Theft 080 does not put an NPC character in the cabin (checked its code).
- Fix:
  * 10_drivers: `carHasNonPlayerDriver(vid)` (traffic / dummy / hired / remote driven) and `pickAICars` only keeps a
    passenger's car if it has a real non-player driver; otherwise it is skipped. Leaving a passenger seat now marks a
    driverless car empty and clears its stale context/props; `waitSeat` only applies to real AI cars. Also fixed
    wiping the driver's context state when a second local player joins a locally driven car.
  * 39_occupant + 45_seats (new part): unified DARS virtual seats (fake `dars_rear*`, custom `dars_seat*`, carry
    `dars_carry`). `darsSeatlessTick` no longer promotes the next passenger when the driver leaves; seatless cars
    stay driverless until someone explicitly takes the wheel. New bookkeeping maps `DARS_PAX_SLOT` (player -> seat slot),
    `DARS_PENDING_SEAT` (climbing-in reservation), `DARS_SEAT_PREV` (newcomer in an empty car takes the wheel).
  * 19_car: `carChooseSeat` delegates to `darsChooseSeat` (seatless: empty car -> driver, occupied -> passenger; custom
    seats: configured count/positions; game-seat cars: game seats as before or custom places when enabled). `carSeatW`
    uses the configured eye positions; entering custom seats sets passenger permission and records the slot.
    `ejectKey`/`carUpdate` only track `SEATLESS_DRIVER` for seatless/custom-seat cars (not normal game-seat cars).
  * Explicit seat switching: new action `driverArmsSeatKey` (keyboard default H) -> `driverArms.seatKey`: on foot picks
    up / puts down a carried player; in a DARS-seat car takes the driver's seat (swap if occupied) or moves to a free
    passenger seat; in a game-seat car calls the game's `switchSeat`.
  * Per-config Seats editor: `01_config.lua` adds `seatCustom` / `seatList` (deep-copied/merged/saved with each car's
    config in settings/DARS/configs); `09_ui.lua` adds `seats` to the UI status and `seat:...` actions; new Vue "Seats"
    page (`ui/ui-vue/mods/dars/schema.js` + `SettingsCard.vue`) edits the number of places and each eye position
    (x left, y back, z up, metres from the ref node), with more than 4 allowed. `cfgCopy`/`cfgDirty`/`cfgDiscard`/
    `resetKeys` handle table settings. `45_seats.lua` holds the seat geometry (`darsSeatEyeLocal`, `darsSeatWorldOffset`),
    UI actions and `darsSeatUIInfo`; `fullBodyDriver`/`getPaxSeatOffset` use any DARS virtual seat.
  * Walker (unicycle) carry seat: `PAX_CARRY_SEAT='dars_carry'` on the carrier's unicycle (eye at `DARS_CARRY_EYE`);
    `darsSeatMount`/`darsSeatDismount` move another local player onto the walker / back to his own walker; `10_drivers`
    treats him as a passenger context (no walkerFrame), `03_vehicle` sets up the unicycle frame/carry eye, `08_frame`
    hides his head in his own view, `12_walker` moves his camera to the carry place and excludes riders from
    `walkerOnFoot`; `34_pistol`/`44_use` ignore riders. Unicycle config is loaded for the walker (seats editable on foot).
  * Real multiplayer / >4 players: `DARS_MAX_PLAYERS` 4 -> 64 (local multiseat loop); `24_mp.lua` pose-send timer is
    per walker (was shared by all local players) and `mpDoorGhost` works per local on-foot player; remote players were
    never bounded by the local 4-player list.
- Static verification: Lua parser clean for all edited parts; validate.py ALL OK; JSON action/binding files valid.
- In-game verification: pending (game closed; user to launch and test the passenger-seat scenario, explicit seat
  switch / seats editor, walker carry, and real multiplayer with >4 players).

### 2026-12-23 — carried rider no longer controls the carrier's unicycle; carrier can put him down
- Report (local multiseat): after picking up another player on foot (H), the carried player's movement direction input
  also drove the carrier's character (unicycle), and the carrier (the one who picked him up) could not put him down.
- Cause: both players share the same unicycle vehicle. The game feeds both players' vehicle input into that one vehicle,
  and the rider's unicycle camera called `playerController.setCameraControlData(...)` on the same unicycle, so his
  camera direction rotated the carrier's walking direction too.
- Fix (unicycle only - cars untouched):
  * 45_seats: `darsCarryRiderOf(vid)`; carrier's H (`M.seatKey`) now puts the carried player back down
    (`darsSeatDismount(rider)`), rider's H still gets himself off.
  * `darsCarryInputTick()` (called every frame from 10_drivers, and on mount/dismount): masks the carried rider's
    `VehicleCommon` / `VehicleSpecific` action-map player bits through `core_input_actionFilter.setActionMapPlayerBlocked`
    (same mechanism DARS/game uses for car passengers); DARS actions (H in Normal action map, camera, UI) keep working.
    Masks are cleared on dismount, unload and mission end (`darsCarryInputClear`).
  * 12_walker `walkCamHook`: for a carried rider's unicycle camera the update runs through a thin `data.veh` proxy
    that drops only the `setCameraControlData` queue command - the rider's view still turns with his mouse, but the
    carrier's unicycle direction is no longer overwritten by it.
- Static verification: luaparser clean, validate.py ALL OK, manifest rewritten. In-game check pending user launch.

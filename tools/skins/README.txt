Skin / weapon bake tools for DARS
=================================
Scripts used to add the 29 Mixamo characters and the 8 weapons to this build. The game does not load them.
Requirements: Python 3.10+, uv (https://docs.astral.sh/uv/), Blender (the weapons are built in the live
Blender through the Blender MCP), ffmpeg on PATH for the sounds.
    uv run --with numpy --with pillow python <script>

Files
-----
dae_lib.py           minimal COLLADA reader (nodes, geometries, skin controllers, symbol -> material bindings).
                     These DAEs put the translation in the 4th column of the flat 16 (row-major text).
bake_skin.py         Mixamo .dae -> DARS character .dae:
                       - cm / Y-up -> m / Z-up:  (x, -z, y) * 0.01
                       - bone names: strips mixamorig_ / mixamorig7_ / mixamorig7: prefixes
                       - splits the body by each triangle's dominant bone into <id>_dars_skin,
                         _head, _neck, _hands, _feet (each mesh name carries the skin's id: the engine's
                         mesh registry is global by name and logs duplicates otherwise)
                       - rebuilds the skin controllers and inverse bind matrices (identity rotations,
                         IBM = translate(-rest world)); accessor for the binds has its TRANSFORM param
                       - adds the missing LeftEye/RightEye bones from the template (older/newer Mixamo rigs)
                       - copies the helmet + the pistol from the mod's own walker_skin/skin.dae and renames them
                         with the skin's prefix
                       - reads per-corner VERTEX / NORMAL / TEXCOORD indices (Mixamo has separate index
                         streams; UV0 set 0 is used), splits output vertices per (position, uv, normal),
                         welds equal normals and writes transformed normals; skin weights stay on the
                         position index
                       - dedupes Mixamo primitives with identical index lists under several materials,
                         choosing the material that fits the triangle region (SWAT head material etc.)
                       - resolves each material's diffuse texture through the sampler -> surface -> image
                         chain (newer Mixamo exports chain newparam -> newparam), downscales to 1024 px into
                         textures/ and writes <id>.materials.json
                       - writes <id>.json with meshPrefix
bake_all.py          runs bake_skin + add_weapons for the whole R:\TMP\3D\DAE folder.
weapons.py           LEGACY procedural placeholder weapons (boxes/cylinders) - kept only for reference; the
                     current weapon models are real Sketchfab assets (CC BY, see CREDITS-weapons.txt).
blender_weapon_export.py
                     runs INSIDE the live Blender (Blender MCP execute_code) on the currently imported
                     Sketchfab model: normalizes it to the DARS authoring frame (x right, y forward, z up),
                     decimates to a triangle budget, splits body/slide/trigger/lever/mag by object/material/
                     island rules, converts to the game gun frame (z DOWN, mirrored winding) and to each
                     DarsGun* bone-local frame (inverse hold frame from pistol.json), saves the base-colour
                     textures and writes weapon_work/<id>.json. Merged to weapon_models/weapons_local.json +
                     weapon_materials.json (20 materials, 17 textures).
weapon_models/       the exported weapon geometry (weapons_local.json), material map (weapon_materials.json)
                     and textures used by add_weapons.py.
add_weapons.py       injects weapons_local.json into a character DAE. The mod's own pistol is stored in the
                     character's REST-WORLD (bind) space around the right hand with IBM = translate(-DarsGun
                     rest): we do the same: bind vertex = DarsGun rest of THIS file + part-local vertex,
                     controller joint = that part's DarsGun* bone, IBM = translate(-DarsGun rest), weights 1.
                     So T_bone * IBM * v_bind = T_gun * P_part * local = the authored gun-frame vertex.
                     Adds one material per weapon material key (dars_weapon_<key>) to the DAE and to the
                     materials JSON, and installs the textures into vehicles/common/driverArms/pistol/.
make_sounds.py       synthesises smg_shot_1..3, rifle_shot_1..2, sniper_shot, shotgun_shot (.ogg).
fix_accessors.py     post-pass: gives stride-16 bind accessors their <param name="TRANSFORM" type="float4x4"/>
                     (pycollada/Blender 5.3 requires it; BeamNG did not).
fix_manifest.py      re-hashes every file into mod_info/MAPEGRH7Z/info.json (xxHash64, the engine's
                     FS:hashFile) so the mod's hash manifest stays valid after edits. Run with --write.
validate.py          static check: Lua skin table == skin folders; every DAE parses; body + 8 weapons' meshes
                     exist; every texture path exists; skins (except Y-Bot/X-Bot) have textures; no missing
                     bones; weapons sit at the right hand rest and have the gun-frame orientation; JSON valid.

Weapon orientation reference (the mod's own pistol in skin.dae, relative to DarsGunBody rest)
-------------------------------------------------------------------------------------------
  x: -0.014 .. +0.015 (centred), y: -0.080 .. +0.108 (muzzle at +0.108, forward),
  z: -0.023 (top of slide) .. +0.090 (bottom of grip)   -> +Z IS DOWN in the gun frame.
  barrel.dir ~ +Y, barrel.up ~ -Z, muzzle = (0, 0.1044, -0.0093), sight line z = -0.0306.
  hold part frames (pistol.json): slide ~ translate(0,-0.025,-0.010); trigger rotated ~79 deg about X;
  lever rotated ~180 deg about X; mag rotated (long axis down the grip). Meshes of those parts must be in
  the inverse of those frames - the pistol's own dars_gun_slide/trigger/lever/mag meshes are.

Adding a character
------------------
1. Put the Mixamo folder in R:\TMP\3D\DAE.
2. Add ('Name','id') to JOBS in bake_all.py and run it. It writes out/<id>/ (dae, json, materials, textures).
   Run fix_accessors (or it is already handled by bake_skin) and copy out/<id>/ to .../driverArms/skins/<id>/.
3. Add { id='id', name='Name (Mixamo)', code='X' } to lua/ge/driverArms/29_skins.lua (unique code) and a
   driverArms_char_<id> part to vehicles/unicycle/driverArms_walker.jbeam.
4. uv run --with numpy python validate.py, run fix_manifest.py --write.

Adding / changing a weapon
--------------------------
1. Find a CC-BY model on Sketchfab through Blender MCP search_assets/import_asset.
2. Run blender_weapon_export.py inside live Blender with a CFG for that model (normalization rotation,
   origin pivot, island/object/material part rules, decimation budget, meta values), then merge the
   weapon_work/<id>.json entries into weapon_models/weapons_local.json + weapon_materials.json.
3. Re-inject with add_weapons.inject into walker_skin/skin.dae, walker_skin/racer.dae and every
   skins/<id>/<id>.dae (prefix '<id>_', materials JSON of that skin), update the WEAPONS table in
   lua/ge/driverArms/34_pistol.lua (mesh, mag, gap, auto, pellets, range, dmgK, spread, bloom, recoil, ads,
   fov, sfx, muzzleY/Z, rearY, sightZ, left). Do not inject into skin_drv.dae / racer_drv.dae: those
   driving models have no DarsGun bones/gun.
Weapon controls: mouse wheel draws / cycles, right mouse button aims, left mouse button fires, G reloads
(see settings/inputmaps/mouse_driverArms.json and keyboard_driverArms.json).

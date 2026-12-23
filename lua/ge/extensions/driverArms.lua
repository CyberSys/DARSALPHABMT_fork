-- DARS (c) 2026 BadmanTru / Harvey Birdman. All rights reserved. No redistribution or modification without permission - see LICENSE.txt.
-- driverArms: first-person driver arms that follow the steering wheel.
--
-- Two animation modes:
--   AC animation : plays an Assetto Corsa steer.ksanim (baked to JSON by ac_bake.py),
--                  scrubbed by steering angle exactly like AC does, re-seated onto
--                  this car's steering wheel. Includes fingers and the shift animation.
--   Procedural   : two-bone IK with procedural hand-over-hand (phase 1).
--
-- Console (~ key, GE Lua):
--   driverArms.toggle()      show / hide arms
--   (settings: the Driver Arms HUD app)
--   driverArms.save()        save calibration for the current vehicle model

--
-- The code is split into parts in lua/ge/driverArms/ (settings, math, vehicle, pieces, body,
-- reach, crash, frame, ui, drivers). This file loads them, in order, into one shared
-- environment and returns the extension.

local PARTS = { '00_multiseat', '01_config', '02_math', '03_vehicle', '04_pieces', '05_body', '06_reach', '07_crash', '08_frame', '09_ui', '10_drivers', '11_aggro', '12_walker', '13_bot', '14_climb', '15_ragdoll', '16_mmatch', '17_trav', '18_jump', '19_car', '20_physrag', '21_swim', '22_emote', '23_sfx', '24_mp', '25_sdive', '26_cardrv', '27_gear', '28_posedit', '29_skins', '30_skindrv', '31_seatmove', '32_wheelmeasure', '33_posestudio', '34_pistol', '35_health', '36_handlebar', '37_fingers', '38_controls', '39_occupant', '40_bigwheel', '41_posetools', '42_seatfit', '44_use', '45_seats' }
local DIR = '/lua/ge/driverArms/'
local OPTIONAL = {}
-- (add-ons: any lua/ge/driverArms/addon_*.lua another mod ships - run last, inside the parts, in name order)
pcall(function()
  local found = FS and FS:findFiles(DIR, 'addon_*.lua', 0, false, false) or {}
  table.sort(found)
  for _, f in ipairs(found) do
    local n = tostring(f):match('([^/\\]+)%.lua$')
    if n then OPTIONAL[#OPTIONAL + 1] = n end
  end
end)

-- every name the parts define at their top level: one of them being nil must never fall
-- through to a global of the same name
local DECLARED = {
  'BAR_SEP_MIN', 'BAR_DROP_MAX', 'BAR_LEVEL_MAX', 'BAR_GRIP_IN', 'BAR_TWIST_K', 'BAR_TWIST_MAX', 'BAR_ELBOW', 'BAR_FINGERS', 'BAR_FOOT_FWD', 'BAR_FOOT_SIDE', 'BAR_TOE', 'BAR_FLOOR_CELL', 'BAR_FLOOR_R', 'BAR_FLOOR_RISE', 'BAR_FLOOR_DROP', 'BAR_FLOOR_UP', 'BAR_FLOOR_BELOW_EYE', 'BAR_FLOOR_FILE', 'BAR_FLOOR_VERSION', 'BAR_MESH_SKIP', 'G_AIR_G', 'G_AIR_T', 'G_FLOAT_BELT', 'G_FLOAT_LOOSE', 'G_AIR_TIP_BELT', 'G_AIR_TIP_LOOSE', 'G_LAND_G', 'G_SHAKE', 'G_SHAKE_MAX', 'G_KNEE', 'ACC_W', 'ACC_T', 'OCC_PART', 'OCC_GENERIC', 'OCC_SWAP_AFTER', 'OCC_VERIFY_AFTER', 'BW_MODELS', 'BW_PALM_SPEED_IN', 'BW_PALM_IN', 'BW_PALM_SPEED_OUT', 'BW_PALM_OUT', 'BW_PALM_T', 'BW_PALM_OPEN', 'BW_PALM_UP', 'BW_THIGH', 'BW_ELBOW', 'BW_SH_FROM', 'BW_SH_MAX', 'SHIFT_RPM_WAIT', 'SHIFT_LINGER', 'SHIFT_LINGER_THR', 'FG_CURL_FULL', 'FG_CURL_MCP', 'FG_CURL_MCP_BY', 'FG_CURL_PIP', 'FG_CURL_PIP_FROM', 'FG_CURL_DIP', 'PS_HAND_POSES', 'pickedHandSide', 'KNOB_SKIP', 'KNOB_PREFER', 'SPLIT_KNOB_LOOSE', 'knobMeshOk', 'knobXf', 'leverKnobFit', 'shifterStalkEnds', 'PS_KNOB_R', 'SEQ_SPEED', 'SPLIT_HOLD', 'THUMB_T', 'THUMB_CURL', 'THUMB_ACROSS', 'thumbPressApply', 'GEAR_BUTTON_WORDS', 'gearButtonFor', 'gearButtonPress', 'SKIN_ORIGIN_HIPS', 'CTL_STILL', 'HOVER_MATCH', 'TRIG_STILL', 'TRIG_WARM_AFTER', 'trigLocalCache', 'triggerCacheWarm', 'hoveredFromGame', 'BW_TWIST_K', 'BW_TWIST_MAX', 'BW_TWIST_RATE', 'bwOn', 'bwUpdate', 'bwPose', 'KNOB_LINE_PAST', 'KNOB_LINE_OFF', 'occSwapCheck', 'CTL_TOUCH', 'CTL_TOUCH_NAME', 'CTL_RATE', 'CTL_WAIT', 'CTL_NEAR', 'CTL_SKIP', 'CTL_GROUPS', 'ctlScan', 'ctlOf', 'ctlWatch', 'ctlKey', 'ctlHandOf', 'ctlTouchOf', 'ctlOffset', 'ctlWrist', 'ctlTarget', 'ctlFrame', 'ctlList', 'ctlEntry', 'poseEditSetCtl', 'poseEditSetCtlEnd', 'FG_NAMES', 'FG_DOFS', 'FG_CURL_SHARE', 'FG_CONTROL_GESTURES', 'hpTable', 'hpKey', 'hpGet', 'hpSet', 'cfgNum', 'fingersPlan', 'fingersAdjust', 'FG_HAND_DOFS', 'handAdjOf', 'handAdjApply', 'handAdjExact', 'elbowOffOf', 'elbowPoleFor', 'CD_FG_ERR', 'BAR_RANGE_HAND', 'BAR_RANGE_IN', 'BAR_RANGE_HOLD', 'BAR_RANGE_MOVE_DEG', 'barRangeFind', 'barRangeReach', 'barRangeOnState', 'barRangeEnd', 'BAR_RANGE_RATE', 'poseEditSetRangeEnd', 'barDetect', 'barOn', 'barGrips', 'barShoulderTurn', 'barPose', 'barFeet',
  'sdLiePhys', 'sdSlopeAlign', 'poseEditJoints', 'poseEditControls', 'poseEditSelect', 'poseEditJointWorld', 'poseEditSetKey', 'PE_CAM_SEAT_BACK', 'poseEditCamToPassenger', 'cdReachFix', 'CD_REACH_FIX_K', 'CD_REACH_FIX_MAX', 'CD_REACH_LOG', 'cdReachMeasure', 'poseEditHbEnd', 'poseEditSetHbEnd', 'hbArc', 'hbPosedGrip', 'hbPullInit',
  'PT_PLACE_WAIT', 'PT_PLACE_TOL', 'PT_PLACE_ITERS', 'PT_NUDGE', 'PT_NUDGE_FINE', 'PT_SURFACE_NEAR', 'PT_SURFACE_OFF', 'PT_GOOD_CM', 'CP_DIR', 'CP_TYPES', 'CP_SETTLE', 'CP_TIMEOUT', 'CP_SHOT_WAIT', 'CP_STRAIGHT_DEG', 'CP_OFF_WHEEL', 'CP_OFF_PEDAL', 'CP_KNEE_WHEEL', 'SF_ON', 'SF_FILE', 'SF_VERSION', 'SF_BUTT', 'SF_BACK', 'SF_SLICE', 'SF_SETTLE', 'SF_WAIT', 'SF_ITERS', 'SF_ARM_MAX', 'SF_ARM_TO', 'SF_LEG_MAX', 'SF_LEG_TO', 'SF_SHOULDER_MAX', 'SF_MOVE_MIN', 'SF_KNEE_CLEAR', 'SF_HEAD_SPAN', 'SF_HEAD_RESET',
  'seatFit', 'seatFitBusy', 'seatAutoTick', 'meshPointsOf', 'PEDAL_PAD_IN', 'PEDAL_PAD_MIN', 'PEDAL_PAD_MAX', 'PEDAL_BALL_OFF', 'pedalEnds', 'HB_FOOT_AFTER', 'LEVER_FITS_FILE', 'leverFitApply', 'HB_SIDE_CLEAR', 'PALM_PTS', 'HB_PALM_OFF', 'palmGrip', 'KNOB_GRIP_UP', 'CP_FEET_SIDE', 'CP_FEET_BACK', 'CP_FEET_UP', 'CAM_AT_EYES', 'CAM_EYE_FWD', 'CAM_EYE_UP', 'CAM_EYE_RATE', 'CP_HEAD_UP', 'CP_REACH_LEAN', 'CP_CAM_SIDE', 'cpCamera', 'footSpot',
  'poseTools', 'ptPlaceStart', 'ptPlaceTick', 'ptPlaceClick', 'ptNudge', 'ptReadout', 'PT_WALK', 'ptWalk', 'ptTick', 'checkPassTick', 'checkPassOn', 'checkPassErr', 'ptStudioState',
  'PS_DIST', 'PS_DIST_MIN', 'PS_DIST_MAX', 'PS_FLY_T', 'PS_ORBIT_DEG_PX', 'PS_ZOOM_STEP', 'PS_PITCH_MAX', 'PS_LOG', 'poseStudio', 'poseStudioFrame', 'poseStudioErr',
  'PADDLE_T', 'skinMetaGet', 'cdExcess', 'GRIP_CENTRE', 'GRIP_CENTRE_IN', 'GRIP_CENTRE_OUT', 'CD_CLAV_FOLLOW', 'CD_ROLL_SHARE', 'GRIP_CENTRE_ON', 'WM_FILE', 'WM_VERSION', 'WM_BINS', 'WM_BAND', 'WM_FALLBACK_R', 'WM_LOG', 'wheelMeasureOf', 'wheelFitOf', 'wheelFitSet', 'wheelRadiusAt', 'WHEEL_AUX_WORDS', 'wheelPropScore', 'CD_TWIST_ELBOW', 'CD_TWIST_WRIST', 'CD_TWIST_WRAP', 'CD_WRIST_TWIST_MAX', 'CD_FOREARM_TWIST_MAX', 'CD_SWIVEL', 'cdArmMem', 'CD_AC_SHOULDER', 'CD_EXACT_SH_MAX', 'carExactData', 'carExactOn', 'SKD_SRC_DRV',
  'SEATMOVE_FILE', 'SEATMOVE_RANGE', 'SEATMOVE_LOG', 'seatMoveBuilt', 'seatMovePending', 'seatMoveLoad', 'seatMoveFor', 'seatMoveOf', 'seatMoveSet', 'seatMoveApply', 'seatMoveStatus',
  'quatG', 'quatReuse',
  'dropWatch', 'DROP_K', 'DROP_BACK_K', 'DROP_MIN_FPS', 'DROP_LOG_MAX', 'DROP_GROW_T', 'climbCacheCounts', 'climbCacheForget', 'MP_HIT_VMAX', 'MP_HIT_OWN_HOLD', 'mpGapBest', 'MP_JIT_N', 'MP_JIT_PCT', 'MP_JIT_PAD', 'MP_JIT_MIN', 'MP_JIT_MAX', 'MP_JIT_UP', 'MP_JIT_DOWN', 'mpShowAt', 'DROP_FALL', 'CRASH_REST_EVERY', 'CRASH_STILL_EVERY', 'CRASH_STILL_T', 'crashEvery', 'CRASH_BISECT', 'PERF_FRAME', 'PERF_PREV', 'HITCH_MS', 'HITCH_LOG_MAX', 'hitchCheck', 'hitchEnd', 'VIS_LOG_MAX', 'OCC_MESH_KINDS', 'occupantMeshes', 'occupantHide', 'carDriverSeatId', 'CAR_WALKER_VARS', 'carWalkerVars', 'speedWatch', 'HB_KNOB_PRESS_T', 'HB_VIS_RATE', 'HB_LOG', 'WHEEL_CENTRE_IN', 'WHEEL_CENTRE_STILL', 'WHEEL_LOG_MAX', 'WHEEL_STATS', 'REFRESH_HIDE', 'REFRESH_MERGE', 'PERF_GC_PART', 'UI_POLL', 'UPD_MS', 'uiGetState_', 'CAMFX_RINGS', 'CAMFX_SEG', 'camFxRings', 'camFxImage', 'CAMFX_TEX', 'onUpdateInner',
  'MM_SLICE', 'mmPrewarm', 'botClipsLoaded',
  'BOT_GROUP_SLICE', 'BOT_GROUP_AHEAD_T', 'botGroupSliceT', 'botGroupLoad', 'botGroupsPrewarm', 'botGroups', 'botGroupsErr',
  'travPoseDBPrewarm', 'botProxHitCars', 'GU_MIRROR_ALL', 'GU_ROOT_ALIGN', 'GU_ROOT_FADE', 'GU_ROLL_WT',
  'WALK_BALL_AIR_CHECK', 'WALK_GROUND_CHK_T', 'DIVE_FLIGHT_TO_GROUND', 'guBodyFrame', 'guFrameTurn',
  'JMP_DIVE_PLANT', 'JMP_PLANT_SEAM', 'JMP_PLANT_X', 'jmpPlantClip', 'RAG_SETTLE_SKIP', 'botGetUpChoose', 'DIVE_RAG_MIN_T', 'GU_LIMB_BLEND_T', 'GRAB_TO_HANG_T', 'HANG_DROP_MAX', 'HANG_DROP_MIN', 'HANG_DROP_RANGE', 'HANG_DROP_VMAX', 'climbDropAim', 'PHYS_GROUND_ABOVE', 'PHYS_GROUND_BAND', 'PHYS_GROUND_SLOPE', 'HAND_RELAXED', 'HAND_GRIP', 'HAND_GESTURE', 'HAND_GESTURE_THUMB_TO', 'botHands', 'GU_POOR_MATCH', 'GU_LYING_SEARCH', 'RAG_SKIN_LIFT', 'RAG_SKIN_LIFT_MAX', 'RAG_SKIN_LIFT_UP', 'RAG_SKIN_LIFT_DOWN', 'botRagSkinLift', 'GU_PREFER_SLACK', 'RAG_SETTLE_LIMB_V', 'RAG_SETTLE_LIMB_WAIT', 'GU_ROOT_MAX', 'GU_FAR_BLEND_T', 'RAG_SETTLE_RELEASE_T', 'RAG_SETTLE_WHOLE_T',
  'EMOTE_PALM_SIGN', 'WALK_CROUCH_TAP_T', 'botCrouchKeyTick', 'AGGRO_PED_TAIL_T', 'AGGRO_PED_RUN_T', 'RAG_AIR_LOOP_RATE', 'RAG_AIR_FLAIL_RATE',
  'MOD_GC_STEP', 'MOD_GC_STEP_K', 'MOD_GC_STEP_MAX', 'gcPrevKB', 'ID_Q', 'qrotInto', 'qmulInto', 'MP_DOOR_NEAR', 'MP_DOOR_HOLD', 'mpDoorGhost', 'MP_HIT_V', 'MP_RAG_MIN', 'MP_RAG_REST_V', 'MP_RAG_MAX', 'MP_RAG_BACK', 'mpHitCheck', 'mpLocalRag', 'qmul4', 'nlerpQ', 'qrot4v', 'BOT_BRACE_ON', 'EMOTE_AIM_PAST', 'MP_POSE_HZ', 'MP_POSE_DELAY', 'MP_POSE_STALE', 'MP_POSE_EVENT', 'mpPoseEncode', 'mpPoseDecode', 'mpPoseSend', 'mpStats', 'mpPoses', 'mpPoseFrame',
  'mpWhy', 'mpTickAt', 'mpOn', 'mpRemote', 'mpRemotePlayerCar', 'mpCarEmpty', 'mpTick',
  'SFX_ON', 'CAMFX_HURT', 'BOT_LIMP_IN', 'CAMFX_VIG_MAX', 'CAMFX_VIG_MIN', 'CAMFX_IN', 'CAMFX_OUT', 'CAMFX_INNER', 'CAMFX_RAG_V', 'camFx', 'camFxHit', 'camFxDraw', 'CAMFX_DIVE_AFTER', 'sfxDiving', 'smooth01s', 'BOT_WALL_DIVE_F', 'BOT_WALL_DIVE_IN', 'RAG_FALL_BLIND_V', 'botPredictLanding', 'BOT_WALL_DIVE', 'BOT_WALL_DIVE_DROP', 'BOT_WALL_DIVE_T', 'botWallDiveTick', 'WALK_TELEPORT_D', 'BOT_ROLL_OUT', 'BOT_ROLL_BRAKE_V', 'BOT_ROLL_OUT_X', 'botRollOut', 'botOnReset', 'SFX_SCREAM_H', 'SFX_HUGE_V', 'SFX_TUMBLE_PAIN_GAP', 'SFX_SLIDE_AT', 'SFX_SPRINT_V', 'SFX_BREATH_T', 'SFX_BREATH_REST', 'SFX_BREATH_VOL', 'SFX_SCREAM_T', 'SFX_SCREAM_V', 'SFX_SCREAM_LEN', 'SFX_GROAN_GAP', 'sfxClipSteps', 'sfxSlideOutSteps', 'sfxBreath', 'sfxScream', 'SFX_VOICE_VOL', 'SFX_JUMP_STAND_P', 'SFX_JUMP_RUN_V', 'SFX_PAIN_V', 'SFX_PAIN_GAP', 'SFX_HURT_T', 'SFX_RAG_IMPACT_V', 'SFX_RAG_IMPACT_GAP', 'SFX_RAG_ROLL_V', 'SFX_RAG_PARTS', 'SFX_WALLUP_STEP', 'SFX_SLIDE_VOL', 'SFX_LAND_HEAVY_V', 'SFX_LAND_MIN_V', 'SFX_LAND_VOL', 'SFX_LAND_N', 'SFX_WIND_FILE', 'SFX_WIND_V', 'SFX_WIND_VOL', 'WALK_HOP_AIR_T', 'WALK_HOP_HOLD', 'WALK_HOP_AIR_T_UP', 'WALK_HOP_MAX_H', 'SFX_SURF_VOL', 'SFX_VOL', 'SFX_STEP_RUN_V', 'SFX_STEP_GAP', 'SFX_STEP_VOL', 'SFX_CROUCH_K', 'SFX_SHUFFLE_K', 'SFX_LAND_K', 'SFX_PITCH', 'SFX_SETS', 'SFX_SURFACE', 'SFX_DEFAULT', 'SFX_SPLASH_V', 'SFX_SWIM_VOL', 'SFX_UNDER_VOL', 'walkerGround', 'sfxFoot', 'sfxTick', 'sfxSilence', 'sfxSurfaceOf',
  'EMOTE_SLOTS', 'EMOTE_AIM_RANGE', 'EMOTE_AIM_SMOOTH', 'EMOTE_AIM_CHEST', 'EMOTE_AIM_HEAD', 'emoteAimPoint', 'EMOTE_MOUSE_PX', 'emoteHoverFrom', 'EMOTE_INNER', 'EMOTE_SWAP_T', 'EMOTE_SIDE_DEAD', 'EMOTE_IN_T', 'EMOTE_OUT_T', 'EMOTE_STILL_V', 'emoteBlend', 'botMaskUpper', 'HAND_SHAPES', 'EMOTE_RADIUS', 'EMOTE_DEAD', 'EMOTE_MOUSE_K', 'EMOTE_FINGER_T', 'EMOTE_AGGRO_CHANCE', 'EMOTE_AGGRO_RANGE', 'EMOTE_AGGRO_COS', 'EMOTE_AGGRO_COOL', 'EMOTE_RUNOVER', 'EMOTES', 'emoteState', 'emoteTick', 'emoteFingerAggro', 'emoteCamPre', 'emoteCamPost', 'emoteDrawWheel', 'emoteDrawWheelIn', 'RAG_FALL_START_VZ', 'RAG_SETTLE_ON', 'RAG_SETTLE_POSE_T', 'ragSettleClip', 'ragAirTarget', 'GU_POOR', 'GU_POOR_MAX', 'GU_HURT_K', 'GU_MIRROR', 'BOT_SLIDE_KEY_V', 'JMP_STUMBLE_RUN', 'BOT_CURL', 'gestureCamLocal', 'aggroTargetLook', 'walkerFollow', 'walkerFollowStop', 'WALK_FOLLOW_SNAP', 'WALK_FOLLOW_VSMOOTH', 'WALK_FOLLOW_VONLY', 'WALK_FOLLOW_K', 'WALK_FOLLOW_CMAX', 'CLIMB_FOLLOW_VEH', 'RAG_FOLLOW_VEH', 'RAG_FOLLOW_SNAP',
  'AGGRO_MARK', 'AGGRO_STAGE', 'ARM_R', 'AX', 'AY', 'AZ', 'BOT_AIRARMS_ELBOW', 'BOT_AIRARMS_UP',
  'BOT_FEET_DROP', 'BOT_GETUP_EARLY', 'BOT_GETUP_SEARCH', 'BOT_GRIP_CURL1', 'BOT_GRIP_CURL2',
  'BOT_GRIP_IN', 'BOT_GRIP_UP', 'BOT_HARD_LAND_CHANCE', 'BOT_JUMP_VZ', 'BOT_PROX_MARGIN',
  'BOT_PROX_SPEED', 'CLIMB_AUTO_PITCH', 'CLIMB_AUTO_SPEED',
  'CLIMB_BACK', 'CLIMB_BRACED_BACK', 'CLIMB_CATCH_F', 'CLIMB_CLEAR', 'CLIMB_FALL_H',
  'CLIMB_FREE_BACK', 'CLIMB_FROM_BRACED', 'CLIMB_MAX', 'CLIMB_MAX_LAUNCH', 'CLIMB_MIN',
  'CLIMB_REACH', 'CLIMB_REACH_END', 'CLIMB_RUNUP_MAX', 'CLIMB_SPEED', 'CLIMB_TOP_PROBE',
  'CLIMB_VAULT_DEPTH', 'CLIMB_VAULT_MAX', 'CLIMB_VAULT_MIN', 'CLIMB_VAULT_SHORT', 'CLIMB_WJ_SPEED',
  'CLIMB_WJ_UP', 'CLIMB_WR_LIFT', 'CLIMB_WR_MIN_SPEED', 'CLOSE_DIST', 'CLOSE_LEAN', 'CLOSE_TWIST',
  'CONFIG_DIR', 'CONFIG_INDEX', 'CRASH_POLES', 'DATA_DIR', 'DEFAULTS', 'DFH_CATCH', 'DRIVE_ACCEL',
  'DRIVE_BRAKE', 'DRIVE_BRAKE_FRICTION', 'DRIVE_CROUCH', 'DRIVE_FRICTION', 'DRIVE_KP',
  'DRIVE_SLIP', 'DRIVE_SPEED', 'DRIVE_TMAX', 'EDGE_DIVE_HIGH', 'EXTERIOR', 'FINGER_START', 'FIST',
  'FOLD_MAX', 'FWD_LONG', 'FWD_SHORT', 'HAND_EXT', 'HB_DRIFT_ANGLE', 'HB_GUESS_SWING',
  'HB_LEVER_LEN', 'HB_PULLUP_ANGLE', 'HEAD_DROP_MAX', 'IDLE_REST_T', 'IDLE_VARY_T', 'M',
  'MESHRAY_CELL', 'MESHRAY_GRID', 'MM_ACC_LOOK', 'MM_BIAS', 'MM_BLEND', 'MM_CARRY_T', 'MM_COMMIT',
  'MM_COMMIT_DV', 'MM_FACE_TAU', 'MM_FACE_TAU_MM', 'MM_JOG_MIN', 'MM_JOG_PREF', 'MM_MOVE_TURN',
  'MM_PIVOT_ANG', 'MM_RATE_MAX', 'MM_RATE_MIN', 'MM_REPLAY_T', 'MM_ROW_STEP', 'MM_SAME_T',
  'MM_SEARCH_T', 'MM_SPEED_MAP', 'MM_STAND_TURN', 'MM_START_K', 'MM_TAIL_T', 'MM_TRAJ',
  'MM_TRANS_T', 'MM_TURN_K', 'MM_TURN_MIN', 'MM_TURN_OFF', 'MM_VEL_TAU', 'MM_W_FACE', 'MM_W_FOOT',
  'MM_W_FVEL', 'MM_W_POS', 'MM_W_VEL', 'MOVE_SPEED', 'NJ', 'NO_PATH', 'NO_ROOT', 'OTHER_STRETCH',
  'PERF_LOG_T', 'PLANT', 'RAG_CAR_PUSH', 'RAG_CORE', 'RAG_DAMP', 'RAG_FRICTION', 'RAG_GRAVITY',
  'RAG_GROUND_DAMP', 'RAG_HIP_LIM', 'RAG_HIT_FADE', 'RAG_HIT_MOTOR', 'RAG_HIT_RUN', 'RAG_HIT_T',
  'RAG_INJURY_SPEED', 'RAG_ITER', 'RAG_LIMB_DAMP', 'RAG_LIMIT_K', 'RAG_MAX_TIME', 'RAG_MOTOR',
  'RAG_MOTOR_GROUND', 'RAG_MOTOR_HIT', 'RAG_MOTOR_T', 'RAG_PTS', 'RAG_REACH_T', 'RAG_REST_SPEED',
  'RAG_REST_TIME', 'RAG_SHO_LIM', 'RAG_SLACK_T', 'RAG_STEP_UP', 'RAG_SUBSTEPS', 'REACT_DUR',
  'REACT_PICK', 'REACT_RANGE', 'SETTINGS_DIR', 'SHARED', 'SHELL_CELL', 'SHELL_FAR', 'SHELL_MAXR',
  'SH_STRETCH', 'SH_STRETCH_MAX', 'SIDE_BIG', 'SIDE_MAX', 
  'SLIDE_MAX', 'SLOUCH_MAX', 'TEST_LEN',
  'TWIST_MAX', 'VAULT_EXIT_AFTER', 'WALKCAM_EASE_H', 'WALKCAM_EASE_V', 'WALK_EYE', 'WALK_GROUND',
  'WHEEL_CLEAR', 'WUP_DJ_RISE', 'WUP_FACE', 'WUP_HANDS', 'WUP_REACH', 'WUP_REACH_H', 'actionDef',
  'aggro', 'aggroCalm', 'aggroForget', 'aggroFromReaction', 'aggroHit', 'aggroPlayerGesture',
  'aggroProvoke', 'aggroRescan', 'aggroScan', 'aggroTargetAhead', 'aggroTick', 'aggroUpdate',
  'aggroWrapRoles', 'aiDetail', 'aiHit', 'aiPick', 'aiPickAt', 'allPieces', 'animCache',
  'animList', 'animListAt', 'basisFrom', 'blendFrame', 'botAnim', 'botBlend', 'botClipFK',
  'botClips', 'botData', 'botEdgeDive', 'botFeetDrop', 'botFrames', 'botFreeze', 'botGetUpMatch',
  'botHit', 'botHitBy', 'botIdleRest', 'botJumpImpulse', 'botJumpKey', 'botKnockDown',
  'botLandClip', 'botLieInfo', 'botLookTarget', 'botMask', 'botMatchPhase', 'botPose',
  'botProxHit', 'botRagGetUp', 'botRagPose', 'botReset', 'botScaleSpeed', 'botWalkDamp',
  'buildBoundHooks', 'buildHead', 'buildLegs', 'buildPoseAC', 'buildPoseProcedural', 'cfg',
  'cfgCopy', 'chunkFrames', 'clampN', 'classifyTrigger', 'REACH_CLICK_MAX', 'REACH_SHORT_PRESS', 'cleanName',
  'climbAlignLedge', 'climbAutoTry', 'climbBallOff', 'climbCancelGameJump', 'climbCornerFind',
  'climbDownTry', 'climbDropTry', 'climbEaseWant', 'climbEdgeCheck', 'climbFloorAt',
  'climbFloorBelow', 'climbGhost', 'climbHoldBall', 'climbHopFind', 'climbLetGo',
  'climbLookingAway', 'climbLowerLedge', 'climbPreFrame', 'climbProbe', 'climbRayAny',
  'climbSafeVel', 'climbTry', 'climbUpdate', 'climbVaultTry', 'climbVaultUpdate', 'climbWallJump',
  'climbWallRunAuto', 'climbWallRunTry', 'climbWallRunUpdate', 'climbWallUpTry',
  'climbWallUpUpdate', 'clock', 'colorOf', 'configExists', 'configList', 'configListAt',
  'copyDefaults', 'crashBody', 'crashBodyCollide', 'crashBodyReapply', 'crashInputs',
  'crashPushOut', 'crashShell', 'crashStart', 'ctxFor', 'ctxs', 'current', 'cylArgs', 'cylinder',
  'damageOf', 'deleteNamed', 'destroyMeshes', 'detectWheel', 'drawHandAC', 
  'driveSettingsLua', 'dynChest', 'dynTorso', 'ensureMeshes', 'ensureProps', 'findHbTrigger',
  'footOnSurface', 'footTargets', 'frameNo', 'fromDistance', 'getAnim', 'handbrakeGrip',
  'handbrakeGripImpl', 'hideKey', 'im', 'inCtx', 'isDriverCam', 'isMirrored', 'isParked', 'lastE',
  'lastPlayerVid', 'leanToward', 'legFrames', 'lerpArr', 'lerpFoot', 'levelRot', 'linkConfig',
  'listAnims', 'listConfigs', 'loadConfigFor', 'loadNamed', 'logTag', 'lookAheadSetting',
  'luaLiteral', 'mergeInto', 'meshes', 'meshesValid', 'migrate', 'mmAllowed', 'mmBuild', 'mmCatOf',
  'mmDB', 'mmEnabled', 'mmExplain', 'mmReset', 'mmSpeedMap', 'mmStep', 'moveFacing', 'moveModelOn',
  'moveStep', 'moveUpdate', 'moveWanted', 'newCtx', 'newHand', 'newProps', 'newState',
  'onJbeamLoadingPhase2', 'onPreRender', 'onUpdate', 'parseActionCalls', 'parseArgs',
  'passController', 'passSide', 'perf', 'perpTo', 'pickAICars', 'pickWeighted', 'pieceFrame',
  'pieceHidden', 'playerCtx', 'poseFrames', 'preRenderAll', 'propPrefix', 'props', 'propsDirty',
  'propsReset', 'propsSendHead', 'propsSendVisible', 'propsSetCmd', 'propsValid',
  'ragBody', 'ragCapsules', 'ragMode', 'ragPoseDirs', 'ragSwingClamp', 'ragTorso', 'ragdollLocal',
  'ragdollOn', 'ragdollStart', 'ragdollStep', 'readIndex', 'readSeatOffset', 'readSettings',
  'refreshUsers', 'repitch', 'requestSender', 'resetAll', 'resetHands', 'resetKeys', 'roadAhead',
  'rotAround', 'runTo', 'samplePedals', 'save', 'saveCtx', 'saveNamed', 'scratch',
  'sendBoundHooks', 'senderCmd', 'sendersLoaded', 'setMeshesShown', 'setSenderLive',
  'setupVehicle', 'shiftSample', 'sideBySide', 'signedAngle', 'smooth', 'solveArm', 'solveIK',
  'solveLeg', 'solveLegNatural', 'spare', 'sphere', 'startMove', 'startReaction', 'state',
  'steerFrame', 'testActive', 'testHandbrake', 'testPedals', 'toV', 'torsoFrames', 'torsoXform',
  'trigCache', 'triggerCenterLocal', 'triggerInfo', 'unit',
  'updateCrash', 'updateFeet', 'updateGForce', 'updateHands', 'updateLook', 'updateMeshes',
  'updateProps', 'updateReach', 'useCtx', 'v3', 'vehBoxNow', 'vehMeshRay', 'vehOOBB', 'vehTopNear',
  'walkCam', 'walkCamHook', 'walkCamLoad', 'walkCamSet', 'walkCamUnhook', 'walkClips',
  'walkClipsReset', 'walkerBall', 'walkerBind', 'walkerCfg', 'walkerClipBlend', 'walkerClipPose',
  'walkerContact', 'walkerCrouch', 'walkerFirstPerson', 'WALK_FP_HEAD', 'WALK_FP_UP', 'WALK_FP_FWD', 'WALK_FP_EASE', 'WALK_FP_DOWN_FWD', 'WALK_FP_TILT', 'WALK_FP_TILT_BUSY', 'WALK_FP_TILT_WALK', 'WALK_FP_TILT_BACK', 'walkFpTurn', 'walkFpBusy', 'walkFpNeck', 'WALK_NECK', 'WALK_NECK_UP', 'WALK_NECK_DOWN', 'WALK_NECK_SOFT', 'WALK_NECK_LOG', 'WALK_FP_NUDGE', 'WALK_FP_NUDGE_P', 'WALK_FP_BODY_MAX', 'WALK_TWIST_WRIST', 'WALK_TWIST_MAX', 'EMOTE_FINGER_OUT', 'EMOTE_FINGER_UP', 'EMOTE_FINGER_SIDE', 'EMOTE_FINGER_ELBOW_UP', 'EMOTE_FINGER_BEND', 'EMOTE_SWIVEL', 'EMOTE_SWIVEL_KEEP', 'EMOTE_SWIVEL_MAX', 'FP_TURN_RATE', 'FP_STAND_TURN', 'walkerFrame', 'walkerGait',
  'walkerHideReset', 'walkerHideSnowman', 'walkerHipHeight', 'walkerInput', 'walkerKind',
  'walkerOnFoot', 'walkerPose', 'walkerStandRecline', 'walkerTier', 'walkerTop', 'walkers',
  'wheelFrame', 'wrapPi', 'writeIndex',
  'ragNearVehicles', 'mjRagStart', 'mjRagStep', 'mjRagEnd', 'mjOn', 'MJ', 'mjStagger', 'mjFlinchCheck', 'mjReady', 'mjTick', 'physCarPush', 'botCarPushCheck', 'botBraceCheck', 'botLimpUpdate', 'walkerWater', 'swimSurface', 'swimTick', 'swimStart', 'swimUpdate', 'climbJumpDownTry', 'climbJumpDownUpdate', 'BOT_FLINCH', 'BOT_FLINCH_T', 'BOT_FLINCH_V', 'BOT_FLINCH_MARGIN', 'BOT_FLINCH_HOLD', 'BOT_FLINCH_LEAN', 'BOT_FLINCH_TWIST', 'BOT_FLINCH_HEAD', 'BOT_FLINCH_CHIN', 'botFlinchCheck',
  'CAR_PENDING', 'carTick', 'carUpdate', 'carToggle', 'carHookWalk', 'carUnhookWalk', 'passengerSeatOf', 'passengerCamOf', 'paxCtxs', 'PAX_VID', 'paxLeave', 'carEnterSeatFor', 'carEnterFinish', 'PAX_WAIT', 'paxEnterT', 'PAX_WAIT_VID', 'PROPS_RESEND_T', 'propsResendAt', 'OCC_HIDE_ALL', 'OCC_ALL_SWEEP_T', 'OCC_ALL_AGAIN_T', 'OCC_ALL_NEAR', 'occAllUnknown', 'carHasDriver', 'walkerKeys', 'carAutoIn', 'carAutoInput', 'carAutoRelease', 'CAR_HOLD', 'CAR_HOLD_MAX', 'carHold', 'OCC_ALL_FRAME_NEAR', 'carSeatCamName', 'carSeatSide', 'CAR_SEAT_SIDE_MIN', 'CAR_SEAT_SIDE_X', 'USE_ON', 'USE_REACH', 'USE_AHEAD', 'USE_CAR_NEAR', 'USE_SCAN_T', 'USE_REACH_T', 'USE_DOT_R', 'USE_TEXT', 'useTick', 'useHandTargets', 'yokeOf', 'yokeWanted', 'YOKE_ROW_K', 'YOKE_ROWS_MIN', 'YOKE_PADDLE_CURL', 'YOKE_ELBOW', 'YOKE_ELBOW_TURN', 'YOKE_ELBOW_DOWN', 'CD_YOKE_ELBOW_BELOW', 'CD_EXACT_SH_REACH', 'CD_YOKE_TWIST_WRIST', 'CD_YOKE_TWIST_ELBOW', 'CD_YOKE_TWIST_MAX', 'CD_YOKE_SH_UP', 'CD_YOKE_SH_DOWN', 'CD_YOKE_SH_FWD', 'CD_YOKE_SWIVEL', 'SB_POINTS', 'SB_ABOVE', 'SB_BIN', 'LEG_PLANT', 'ANIM_FORMULA', 'activeAnim', 'HP_MIRROR_FLIP', 'DRIVE_SPEED_BASE', 'DRIVE_CROUCH_BASE', 'walkSpeedMuls', 'walkSpeedMul', 'PAX_FAKE_SEAT', 'PAX_FAKE_BACK', 'paxFakeLocal', 'paxFakeFor', 'CAR_DIAG', 'carDiag', 'carDiagCar', 'carDiagS', 'carDiagSide', 'occAllOn', 'occHideAllTick', 'driverSeatTaken', 'passengerHands', 'PASS_SEAT_CHECK', 'PASS_HAND_ON_THIGH', 'PASS_HAND_UP', 'carCancel', 'carSeatW', 'carDoor', 'carHookSpawn', 'CAR_DRIVER_PC', 'CAR_DOOR', 'CAR_HAND', 'carDoorBegin', 'CAR_DOOR_LEN', 'CAR_DOOR_ANG', 'carTrigW', 'CAR_DOOR_THICK', 'carDoorMode', 'CAR_PALM', 'CAR_DOOR_SWING', 'carSteps', 'carSeatCheck', 'carSeatU', 'CAR_STEP_V_UP', 'CAR_STEP_V_DOWN', 'CAR_HEAD_BACK', 'CAR_RECLINE_MAX', 'CAR_HEAD_H', 'CAR_FACE_TOL', 'CAR_FOOT_OUT', 'CAR_STEP_UP', 'CAR_STEP_DOWN', 'CAR_STEP_OUT', 'CAR_DOOR_HAND_M', 'CAR_DOOR_FING_M',
  'SD_ON', 'SD_TAP_T', 'SD_SPEED', 'SD_VZ', 'SD_AIR_TILT', 'SD_TILT_T', 'SD_LIE_TILT', 'SD_YAW_RATE', 'SD_YAW_T', 'SD_AIR_MIN_T', 'SD_MAX_AIR_T', 'SD_LAND_KEEP', 'SD_SLIDE_DECEL', 'SD_ROLL_V', 'SD_NO_BOUNCE_T', 'SD_UP_AFTER', 'SD_OFF_GROUND_T', 'SD_AIM_DIST', 'SD_AIM_T', 'SD_HEAD_MAX', 'SD_SKIN', 'SD_LOG', 'SD_KO',
  'gearData', 'gearLoad', 'gearOfPart', 'gearSets', 'gearKey', 'gearFromVehicle', 'gearToConfig', 'gearChunks', 'gearHidden', 'gearPieceHidden', 'gearFrames', 'WALK_PAINT_DEFAULTS', 'GEAR_DEFAULT_PARTS', 'CAR_PRESETS_FILE', 'carPreset', 'defaultsFor', 'gripLock', 'GRIP_REGRIP', 'GRIP_LIFT', 'GRIP_ON', 'GRIP_TAPER', 'FBD_CAM', 'fbdTick', 'FBD_SET_FRAMES', 'fbdErr', 'isVanillaDriverCam', 'sdiveGuard', 'SD_BOUNCE_DAMP', 'SD_GUARD_T', 'SD_GUARD_OVER', 'SD_GUARD_UP', 'SHIFT_HOLD_MAX', 'SHIFT_PRE_WAIT', 'SHIFT_SETTLE', 'SHIFT_CLUTCH_ON', 'SHIFT_CLUTCH_OFF', 'REACH_AIM_TOL', 'REACH_AIM_MOUSE', 'reachAimRemember', 'reachAimKeeps', 'seatSet', 'seatFitStep', 'SEAT_RANGE', 'FIT_ARM', 'FIT_LEG', 'FIT_FRAMES', 'FIT_STEP', 'POSTURES', 'ANIM_DEFAULT', 'gearColors', 'gearMaterials', 'SKIN_OVERLAID', 'SKIN_SAME', 'SKIN_TXF_CHECK', 'AI_BUDGET_MAX', 'SKD_CACHE', 'skMeshPrefix', 'skinPrebuild', 'FINGER_BONE', 'DARS_PERF_LOG', 'CHAR_SLOT', 'RACER_DIR', 'RACER_PAINT', 'DRIVER_PAINT', 'charSelected', 'dressTint', 'SKD_RACER', 'SKD_RACER_DRV', 'SKD_RACER_MATS', 'aiOpt', 'dressColor', 'dressColors', 'dressOrder', 'DRESS_SETS', 'DRESS_DIR', 'DRESS_ORIG', 'DRESS_TINT', 'DRESS_TINT_MED', 'skinAiKey', 'skinAiWanted', 'skinAiFollow', 'skaCarBasis', 'SKA_MAX', 'SKA_CREATE_GAP', 'SKA_WORN', 'gearWorn', 'GEAR_FILE', 'GEAR_MATS', 'GEAR_SAVE', 'GEAR_SLOTS', 'GEAR_LOG', 'poseFramesBot', 'sdiveKey', 'sdiveTap', 'sdiveSlope', 'SD_SLOPE_DECEL', 'SD_SLOPE_FULL', 'SD_SLIDE_MAX', 'SD_SLOPE_T', 'sdiveStart', 'sdiveDirName', 'sdiveEnd', 'sdiveGetUp', 'sdiveRollUp', 'sdiveBlend', 'sdiveTilt', 'sdiveAim',
  'CLIMB_WR_CORNER', 'CLIMB_WR_TURN_MIN', 'CLIMB_WR_TURN_MAX', 'CLIMB_WR_TURN_T', 'CLIMB_WR_LOOK',
  'WALK_PAINT_FILE', 'WALK_PAINT_DEFAULT', 'WALK_PAINT_CHECK_T', 'walkPaints', 'walkPaintsLoad', 'walkPaintsFor', 'walkPaintsApply', 'walkPaintsCheck', 'WALK_PAINT_AGAIN', 'carWalkerPaints',
  'CAR_MIXAMO', 'CD_DIR', 'CD_PELVIS_UP', 'CD_LOG', 'CD_SCALE', 'CD_PELVIS_BACK', 'CD_HUNCH', 'CD_NECK_FWD', 'CD_HEAD_DOWN', 'CD_TOE_UP', 'CD_ELBOW', 'carDriverAnim', 'carDriverFrames', 'carDriverColors', 'carDriverColorsSoon', 'CD_COL_AGAIN', 'CD_COL_LINEARIZE', 'hbPickLever', 'DRIVETRAIN_CTRL', 'hbIsFootPedal', 'HB_FOOT_BELOW', 'HB_FOOT_PEDAL_IN', 'HB_FOOT_AHEAD', 'HB_FOOT_INWARD', 'HB_FOOT_IN', 'HB_FOOT_HOLD', 'HB_FOOT_OUT', 'HB_FOOT_PUSH',
  'CLIMB_AIM_HMAX', 'CLIMB_WR_FACING_MAX', 'CLIMB_WR_KICK_AIM', 'WALK_POP_PROP_MAX', 'WALK_ON_BOUNCE_VZ', 'WALK_ON_BOUNCE_DAMP', 'CLIMB_SLOPE_STEP', 'CLIMB_SLOPE_RISE', 'CLIMB_SLOPE_JUMP', 'CLIMB_SLOPE_AUTO', 'climbSmoothRise', 'climbGroundSlope', 'climbOnSlope', 'CLIMB_WR_KICK_RANGE', 'wallRunLedgeAhead', 'OCC_VIEW_BITS', 'OCC_RETRY_T', 'occupantRestore', 'FBD_COCKPIT_UI', 'fbdUiWrap', 'FBD_TRIG_AS_DRIVER', 'fbdTrigWrap', 'OCC_REHIDE_T', 'occGen', 'occDirty', 'PEDAL_LAT_MIN', 'pedalCentres', 'shifterKnobs', 'KNOB_BAND', 'KNOB_NODE_MAX', 'OLD_SHIFT_FIT', 'shifterFit', 'occGenT', 'occBump', 'LEVER_BAND', 'leverGrips', 'HB_GRIP_MIN', 'HB_GRIP_MAX', 'OLD_HB_FIT', 'hbFit', 'PM_FILE', 'PM_VERSION', 'OCC_REHIDE_AI_T', 'OCC_DIRTY_T', 'OCC_BURST_T', 'FOOT_STATES', 'FOOT_DOFS', 'PE_ACTS', 'PE_ACT_ORDER', 'poseEditAct', 'poseEditSetAct', 'poseEditActs', 'REACH_READY_BACK', 'REACH_READY_DOWN', 'REACH_READY_SKIN', 'CAM_REACH_BLEND', 'CAM_HOLD_ON_AIM',
  'PE_BALL_R', 'PE_ARROW_LEN', 'PE_RING_R', 'PE_ARROW_PX', 'PE_RING_PX', 'fingerBendAxis', 'PE_PICK_PX', 'PE_HOLD_T', 'PE_GRIP_STEP', 'PE_LOG', 'poseEdit', 'PE_JOINTS', 'poseEditOn', 'poseEditHold', 'poseEditStart', 'poseEditStop', 'poseEditCheck', 'poseEditDraw', 'poseDrawErr',
  'GRIP_CURL', 'GRIP_THUMB', 'curlHand', 'cfgDirty', 'cfgMarkSaved', 'cfgDiscard', 'leftDirty',
  'CAR_SKIN', 'SKD_SRC', 'SKD_MATS', 'SKD_TMP', 'SKD_LOG', 'skinDrvDestroy', 'skinDrvWanted', 'skinDrvHide', 'skinDrvTick', 'SKD_MISS_FRAMES', 'skinDrvUpdate', 'WALK_SKIN', 'skinWalkWanted', 'skinWalkHide', 'skinPose', 'SKIN_GEAR_MESH', 'SKIN_GEAR_HIDES', 'SKIN_GEAR_HEAD',
  'aggroFlee', 'pistol', 'botHandOvr', 'pistolHudErr', 'pistolTargets', 'pistolFrame', 'pistolOff', 'pistolDrawHud', 'pistolDrawn', 'pistolAimK', 'pistolGripL', 'pistolDestroy', 'pistolBones', 'pistolBlend', 'pistolFx', 'PISTOL_TWO_IN', 'PISTOL_TWO_OUT', 'carHolePlace', 'pistolPreRender', 'skinWalkState', 'pistolInR', 'pistolAdsEye', 'pistolViewKick', 'turnGun', 'shotFade', 'HEALTH_MAX', 'HEALTH_DMG', 'HEALTH_PEN_K', 'HEALTH_PEN_MAX', 'HEALTH_REGEN_DELAY', 'HEALTH_REGEN', 'HEALTH_STAGGER_DMG', 'HEALTH_STAGGER_SUM', 'HEALTH_STAGGER_WIN', 'HEALTH_STAGGER_HARD', 'HEALTH_DEATH_PUSH', 'HEALTH_DEAD_MUSC', 'HEALTH_IMPACT_DV', 'HEALTH_IMPACT_K', 'HEALTH_CAR_V', 'HEALTH_CAR_K', 'HEALTH_LEG_LIMP', 'HIT_REACT_K', 'HIT_RISE', 'HIT_OVERLAP', 'HEALTH_LOG', 'HIT_RECIPES', 'HEALTH_RAG_KICK', 'HEALTH_RAG_LIFT', 'SD_POSES', 'MP_HIT_EVENT', 'mpHitBodies', 'mpSendHit', 'healthHitFrom', 'SD_KNEE_R', 'SD_ANKLE_R', 'SD_TOE_R', 'SD_UP_SIT_T', 'SD_UP_KNEEL_T', 'SD_UP_STAND_T', 'sdPosesOk', 'sdiveUpStart', 'pistolAdsView', 'healthOn', 'healthRayNearest', 'healthDamage', 'healthBullet', 'healthTick', 'healthKickPose', 'healthReset', 'healthDown', 'healthDrawHud', 'healthHudErr', 'botReactPlay', 'botPushLocal',
  -- multiseat
  'DARS_MAX_PLAYERS', 'DARS_CUR_PLAYER', 'darsPlayers', 'darsIsMulti', 'darsPlayerVeh', 'darsPlayerVid', 'darsPlayerCtxId', 'darsPlayerOfVeh', 'darsVehPlayers', 'darsPlayerUnicycle', 'darsPlayerOnFoot', 'darsWalkerPlayer', 'darsDrvKey', 'darsWalkKey', 'darsIsPlayerCtx', 'darsIsPlayerCar', 'darsCamPos', 'darsCamQuat', 'darsCamFwd', 'darsCamRight', 'darsCamUp', 'darsCamFov', 'darsCamName', 'darsPlayerViewport', 'darsCamNear', 'darsCharForPlayer', 'walkThird', 'walkCamThird', 'emoteStates', 'emoteStateFor', 'emoteStatesInit', 'CAR_PENDING_BY', 'CAR_HOLD_BY', 'carPendingOf', 'playerCtxs', 'lastPlayerVids', 'PAX_BY', 'paxEnterT', 'PLAYER_VIDS', 'PAX_VIDS', 'WAIT_VIDS', 'darsWrapCameraSwitch', 'darsLastCamPlayer', 'skinDrvDebug', 'SEATLESS_DRIVER', 'SEATLESS_DRIVER_HOLD', 'DARS_WALK_OWNER', 'darsPlayerPresence', 'cfgDeep', 'cfgSame', 'PAX_CARRY_SEAT', 'DARS_SEAT_DEFAULT_REAR', 'DARS_CARRY_EYE', 'DARS_PAX_SLOT', 'DARS_PENDING_SEAT', 'DARS_SEAT_PREV', 'DARS_CARRY_BLOCK', 'DARS_CARRY_MAPS', 'darsCarryRiderOf', 'darsCarryInputTick', 'darsCarryInputClear', 'darsCustomSeatForSlot', 'darsCustomSlot', 'darsIsCustomSeat', 'darsIsDarsSeat', 'darsIsCarrySeat', 'darsModelOfVid', 'darsSeatCfgForVeh', 'darsUsesGameSeats', 'darsCustomSeatCfg', 'darsCustomSeatList', 'darsSeatCapacity', 'darsVehSeatCount', 'darsSeatIdForSlot', 'darsSeatSlotOfId', 'darsDriverCamLocal', 'darsSeatEyeLocal', 'darsSeatWorldOffset', 'darsSeatDriverOf', 'darsPaxSlotFor', 'darsPassengerSeatOf', 'darsChooseSeat', 'darsSeatsTick', 'darsIsCarryRider', 'darsPlayerIsRider', 'darsNearOnFootPlayer', 'darsBuiltinSeatLocals', 'darsSeatApplyToModel', 'darsSeatMount', 'darsSeatDismount', 'darsSeatPickUp', 'darsSeatKey', 'darsSeatUIModel', 'darsSeatUIBuiltin', 'darsSeatUIInfo', 'carHasNonPlayerDriver', 'darsFakeSeatForSlot', 'darsFakeSlot', 'darsIsFakeSeat', 'darsSeatlessTick', 'darsEjectPlayer', 'carChooseSeat', 'carHasLocalPlayer',

}

local E = {}
-- (the log: only what's gone wrong - warnings and errors; the parts' running commentary left out)
local gameLog = log
-- (for now: the performance lines too - Performance / Hitch / Frame drop - to find what slows the game)
DARS_PERF_LOG = false
E.log = function(lvl, tag, msg, ...)
  if lvl == 'E' or lvl == 'W' then return gameLog(lvl, tag, msg, ...) end
  if DARS_PERF_LOG and type(msg) == 'string' and (msg:sub(1, 11) == 'Performance' or msg:sub(1, 5) == 'Hitch' or msg:sub(1, 10) == 'Frame drop') then return gameLog(lvl, tag, msg, ...) end
end
local declared = {}
for _, n in ipairs(DECLARED) do declared[n] = true end
setmetatable(E, { __index = function(_, k) if declared[k] then return nil end return _G[k] end })

local function readPart(path)
  if readFile then
    local okR, s = pcall(readFile, path)
    if okR and type(s) == 'string' then return s end
  end
  local f = io.open(path, 'r') or io.open(path:sub(2), 'r')
  if not f then return nil end
  local s = f:read('*a'); f:close()
  return s
end

for _, name in ipairs(PARTS) do
  local path = DIR .. name .. '.lua'
  local src = readPart(path)
  if not src then error('driverArms: missing ' .. path) end
  local fn, err
  if setfenv then
    fn, err = (loadstring or load)(src, '@' .. path)
    if fn then setfenv(fn, E) end
  else
    fn, err = load(src, '@' .. path, 't', E)
  end
  if not fn then error('driverArms: ' .. tostring(err)) end
  fn()
end

-- add-ons: parts in their own mod zips, loaded when there (none now)
for _, name in ipairs(OPTIONAL) do
  local path = DIR .. name .. '.lua'
  local src = readPart(path)
  if src then
    local fn, err
    if setfenv then
      fn, err = (loadstring or load)(src, '@' .. path)
      if fn then setfenv(fn, E) end
    else
      fn, err = load(src, '@' .. path, 't', E)
    end
    if fn then
      local okP, e2 = pcall(fn)
      if not okP then log('E', 'driverArms', 'add-on ' .. path .. ': ' .. tostring(e2)) end
    else log('E', 'driverArms', 'add-on ' .. path .. ': ' .. tostring(err)) end
  end
end

return E.M

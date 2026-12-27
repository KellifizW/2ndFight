class_name LiveShadowCompare extends Node
## Live shadow comparison (live-shell switch, step 1).
##
## Steps PureSimCore alongside the live game every physics frame and
## compares the pure snapshot against live state (x/y/state/hp/
## hitbox/hurtbox, tolerance 0.0001), recording divergences with
## frame, field, live value, pure value, live state and the inputs
## fed that frame. Read-only: the shadow never writes live state.
##
## Pure drive is the only path (escape hatch retired in B2):
## the shadow always writes back. Divergence storage is capped;
## counts keep accruing after the cap so long sessions stay bounded.
##
## Step 3 slice 1 (pure-drive write-back seam): with `drive_live`
## on, each frame still compares live against pure first (so
## divergences are measured before any correction), then writes the
## pure snapshot's position/velocity/facing/health back onto the
## live players. Pure becomes authoritative for those fields and
## drift cannot accumulate, while live logic keeps running as the
## display/adapter shell.
##
## AI-compat A2/B1: drive became default, then each live
## orchestration piece was retired under drive segment by
## segment (proximity, blocking stance, movement chain, attack
## orchestration, push, melee/fireball). B2 deleted the retired
## live code and the PURE_DRIVE=0 escape hatch itself; what
## remains live is the display/input adapter shell.
## B1 slice 3 retired the Movement handler chain (timer/landing/
## dash/walk/jump/knockfly/gravity/facing) under pure drive:
## PureSimCore runs the same handlers on the snapshot, the
## MOVEMENT_* fields below joined write-back so live timers/flags
## stay pure-authoritative, and shell side effects (dash/landing/
## jump smoke, dash sound, wakeup travel) replay from pure
## transitions in _write_back. Live integrate remains as adapter
## motion from the write-back velocity; compare-time x/y/state
## therefore lag pure by the within-frame velocity change on
## transition frames (test_61 caps), while the rendered state is
## the write-back state. B1 slice 4 retired player.gd attack
## orchestration (AttackMovement/ThrowHandler/cancel check/
## MoveSet.process_move/AttackExecutor + tail timers) under
## drive: ATTACK_* fields joined write-back, live MoveSet /
## cancel / throw handler state is mirrored from pure, and
## shell side effects (whoosh/grunt, special sound/freeze,
## animation travel, input-buffer consumption, AI commitment
## clear on special end) replay from pure transitions in
## _write_back. Throw escape/mutual-throw were live-only and
## unmodelled in pure; under drive they no longer fight
## write-back (recorded gap, D/E stages to model or drop).
## B1 slice 5 retired PushManager live writes under drive:
## PureSimCore models knockback/block/corner-push velocity,
## lock timers, separation (throw/penetrable/skip skips,
## spmove-jump flags, tunnel restore, max distance, arena
## clamp) and corner booking in _apply_hit; PUSH_* fields
## joined write-back. calculate_required_knockback_velocity /
## is_at_corner stay as pure helpers for live handlers.
## B1 slice 6 retired the last piece, HitCombat melee/fireball
## resolution: PureSimCore books every hit and the shell side
## effects (sound/VFX/hitstop freeze/hurt grunt/buffer clear/
## hit_detected + block_detected signals/live fireball death)
## replay from the pure hit event in _replay_hit_feedback.
## No live orchestration writes remain under drive; B2 thins
## player.gd to an adapter next.
##
## Step 3 slice 3 (state-flag write-back): the comparison also
## covers the FighterState.resolve input flags PureSimCore models
## (STATE_FLAG_FIELDS + attack_type), and drive mode writes them
## back too, so pure is authoritative for state as well as
## position/health. Animation stays live-driven (display only).
## Step 3 slice 4 (combat write-back): hit/block segments prove
## the stun timers and holding-back/crouch block stance
## frame-equal (modulo the live Area2D one-frame hit-application
## lag), so they join drive write-back.
## Step 3 slice 5 (throw write-back): the throw segment proves
## being-thrown/knockfly/layground frame-equal (only hitbox
## centre timing diverges), so they join drive write-back too.
## Slice 6 (proximity write-back, AI-compat A1): the proximity
## flags join drive write-back; no compare-only fields remain.
## Timing: live HitCombat publishes last frame's overlap from
## idle. Entry lands on the same physics frame as pure, exit
## one frame later, so PureSimCore delays only the falling
## edge (publish current-or-previous overlap); a full one-frame
## lag broke the golden trace and block position. At compare
## time the flag may still differ for a frame at attack edges;
## test_60/61 cap that phase difference.
## Animation stays live-driven.
##
## AI-compat A3 divergence audit (test_60, 2026-12-27): every
## remaining divergence is a bounded phase difference, locked by
## per-field caps in test_60/61 so worsening fails loudly:
## (1) box centre/active — live boxes are driven from _process
## (idle, AnimationTree IDLE callback) while pure steps on the
## physics clock, so pure leads live by exactly one physics
## frame at each animation transition (entry: live=old pose,
## pure=new; exit: live=attack pose, pure=idle). Position/state/
## hp are frame-equal; this disappears when animation becomes
## pure-driven display (stage C).
## (2) hit/block booking — live Area2D applies the hit one
## physics frame after pure resolves it (state/hp/stun timer,
## 1 frame each, pure first).
## (3) proximity flags — compare-time phase at attack edges
## (<=2 frames measured, cap 4); consumption timing matches
## since A1's falling-edge delay.
## The audit also found and fixed a true modelling gap: specials
## other than super/fireball (powerkk/spnk/hdk/dp/100p/214K/
## 623K/AI variants) were not modelled at all (powerkk segment:
## 1308 divergences -> 4 box-phase). PureSimCore now runs every
## special through the generic JSON smd_ start/step/stop.

const EPS: float = 0.0001
const MAX_RECORDED: int = 200
const NUMERIC_FIELDS: Array = ["x", "y", "hp", "hitbox_x", "hitbox_y",
	"hurtbox_x", "hurtbox_y"]
const BOOL_FIELDS: Array = ["hitbox_active", "hurtbox_active"]
## FighterState.resolve input flags modelled by PureSimCore and
## proven frame-equal in the test_60/61 segments. Compared every
## frame; written back in drive mode.
const STATE_FLAG_FIELDS: Array = ["is_crouching", "is_dashing",
	"is_backdashing", "is_jumping", "is_attacking",
	"is_air_attacking", "has_air_attacked"]
## Combat fields modelled by PureSimCore and proven frame-equal
## in the test_60/61 hit/block segments (slice 4). Compared every
## frame; written back in drive mode.
const COMBAT_FLAG_FIELDS: Array = ["is_crouch_blocking",
	"is_holding_back", "is_knockfly", "is_layground",
	"is_being_thrown", "is_proximity_blocking",
	"is_opponent_proximity"]
const COMBAT_INT_FIELDS: Array = ["hitstun_frames", "blockstun_frames"]
## Movement-chain fields (B1 slice 3): written by the retired live
## timer/landing/dash/walk/jump/knockfly/gravity handlers, modelled
## by PureSimCore running the same handlers on the snapshot.
## Written back in drive mode (not compared: at compare time live
## holds last frame's pure values by design). was_crouching_last_
## frame / was_in_air / prev_position stay live display bookkeeping.
const MOVEMENT_INT_FIELDS: Array = ["neutral_timer", "pending_dash_dir",
	"last_input_dir", "dash_timer", "jump_delay_timer",
	"landing_lock_frames", "_landing_forced_frames", "layground_timer",
	"wakeup_timer", "knockfly_frames", "knockfly_duration_frames",
	"air_hit_backjump_timer", "floor_snap_immunity_timer",
	"hit_lock_frames", "block_lock_frames"]
const MOVEMENT_FLOAT_FIELDS: Array = ["dash_initial_speed",
	"dash_total_time", "jump_dir", "knockfly_velocity_x"]
const MOVEMENT_BOOL_FIELDS: Array = ["just_jumped",
	"landing_facing_lock", "_landing_checkpoint_executed",
	"is_knockfly_animation_finished", "just_thrown",
	"is_immune_to_floor_snap", "was_hit_while_crouching"]
## Attack-orchestration fields (B1 slice 4): written by the
## retired live AttackExecutor/MoveSet/ThrowHandler path,
## modelled by PureSimCore. Written back in drive mode (not
## compared: live holds last frame's pure values by design).
const ATTACK_INT_FIELDS: Array = ["attack_duration_timer",
	"attack_instance_id"]
const ATTACK_BOOL_FIELDS: Array = ["is_special_moving",
	"is_facing_locked"]
## Push fields (B1 slice 5): knockback/block/corner-push timers
## and velocities written by the retired live PushManager +
## fighter timers, modelled by PureSimCore._push_velocity_pass
## and corner booking in _apply_hit. Written back in drive mode
## (not compared: live holds last frame's pure values by design,
## and FighterState/MovementSim read corner/knockback timers).
const PUSH_INT_FIELDS: Array = ["knockback_frames",
	"initial_knockback_frames", "block_knockback_frames",
	"initial_block_knockback_frames", "corner_push_frames",
	"initial_corner_push_frames", "block_push_frames"]
const PUSH_FLOAT_FIELDS: Array = ["corner_push_velocity",
	"hit_push_velocity", "hit_push_initial_velocity",
	"block_push_initial_velocity", "knockfly_accumulated_distance"]

var sim: PureSimCore = null
## Write pure state back to live after comparing. Always on:
## world enables drive unconditionally at spawn.
var drive_live: bool = false
var frames_written_back: int = 0
var divergences: Array = []
var divergence_count: int = 0
## Per-field counts for ALL divergences, not just the recorded
## cap — summary() by_field used to undercount past MAX_RECORDED
## (A3: powerkk reported 200 recorded of 1308 total).
var _by_field: Dictionary = {}
var frames_compared: int = 0
## Largest |live-pure| position lag (px) seen at compare time.
## B1 slice 3: under drive live integrates from last frame's
## write-back velocity, so compare-time position lags pure by
## the within-frame velocity change; test_61 caps this magnitude
## so the adapter lag cannot silently grow into real drift.
var max_pos_lag: float = 0.0
var segment: String = "live"
## AI-compat C1 anim shadow: pure snapshot anim_name/anim_clip/
## anim_frame vs the live AnimationTree node + combat/landing
## clock, counted separately from divergences (display is still
## tree-driven; C2 flips it). Mismatch pairs keyed
## "segment|seat|pure->live" so test_71 can cap each class.
var anim_frames_compared: int = 0
var anim_name_match: int = 0
var anim_clip_match: int = 0
var anim_mismatch_pairs: Dictionary = {}
var anim_frame_diff_hist: Dictionary = {}
var anim_frame_max_diff: int = 0
## Non-loop clips only: loop clips (idle/walk/cr_idle) carry an
## arbitrary phase from before resync, so their raw diff is a
## constant offset, not an error; they are compared circularly
## in the histogram and excluded from this cap.
var anim_frame_max_diff_nonloop: int = 0

var _world: Node = null
var _started: bool = false
var _prev_pure: Dictionary = {}


func _init(world: Node = null) -> void:
	_world = world
	# Run after players, HitCombat (100) and PushManager late (100).
	process_physics_priority = 1000


func _ready() -> void:
	if _world == null:
		_world = get_parent()


## (Re)initialise the pure sim from current live state. Call at an
## actionable moment; mid-action state is not reconstructed.
func resync() -> void:
	var a: Node = _world.player_a
	var b: Node = _world.player_b
	sim = PureSimCore.new(a.character_id, b.character_id)
	for i in 2:
		var live: Node = a if i == 0 else b
		var snap: PureFighterSnapshot = sim.fighters[i].snap
		snap.fixed_position = live.fixed_position
		snap.facing_direction = live.facing_direction
		snap.scale.x = live.facing_direction
		snap.current_health = live.current_health
		for field in STATE_FLAG_FIELDS + COMBAT_FLAG_FIELDS:
			snap.set(field, bool(live.get(field)))
		for field in COMBAT_INT_FIELDS:
			snap.set(field, int(live.get(field)))
		for field in MOVEMENT_INT_FIELDS:
			snap.set(field, int(live.get(field)))
		for field in MOVEMENT_FLOAT_FIELDS:
			snap.set(field, float(live.get(field)))
		for field in MOVEMENT_BOOL_FIELDS:
			snap.set(field, bool(live.get(field)))
		for field in ATTACK_INT_FIELDS:
			snap.set(field, int(live.get(field)))
		for field in ATTACK_BOOL_FIELDS:
			snap.set(field, bool(live.get(field)))
		for field in PUSH_INT_FIELDS:
			snap.set(field, int(live.get(field)))
		for field in PUSH_FLOAT_FIELDS:
			snap.set(field, float(live.get(field)))
		snap.attack_type = str(live.get("attack_type"))
		snap.sync_global_position()
		snap.prev_position = snap.global_position
	_started = true
	_prev_pure.clear()


## Copy live placement (position/velocity/facing) into the pure
## snapshots without touching pure animation/clock/flags. For
## test setup teleports under default drive (A2): write-back
## must not undo the teleport or a restored facing, but a full
## resync would lose mid-action pure state.
func sync_live_placement() -> void:
	if sim == null or _world == null:
		return
	for i in 2:
		var live: Node = _world.player_a if i == 0 else _world.player_b
		var snap: PureFighterSnapshot = sim.fighters[i].snap
		snap.fixed_position = live.fixed_position
		snap.fixed_velocity = live.fixed_velocity
		snap.facing_direction = live.facing_direction
		snap.scale.x = live.facing_direction
		snap.sync_global_position()
		snap.prev_position = snap.global_position


func clear_divergences() -> void:
	divergences.clear()
	divergence_count = 0
	_by_field.clear()
	frames_compared = 0
	max_pos_lag = 0.0
	anim_frames_compared = 0
	anim_name_match = 0
	anim_clip_match = 0
	anim_mismatch_pairs.clear()
	anim_frame_diff_hist.clear()
	anim_frame_max_diff = 0
	anim_frame_max_diff_nonloop = 0


func _physics_process(_delta: float) -> void:
	if _world == null or _world.player_a == null or _world.player_b == null:
		return
	if not _started:
		resync()
		return
	var inputs: Array = [_world.player_a.last_shadow_input.duplicate(),
		_world.player_b.last_shadow_input.duplicate()]
	# Input-side live state the pure core cannot derive: AI
	# control toggle (CPUController can flip it mid-match) and
	# the editor-tuned hitstop length (A2, test_35/38).
	sim.fighters[0].snap.is_ai_controlled = _world.player_a.is_ai_controlled
	sim.fighters[1].snap.is_ai_controlled = _world.player_b.is_ai_controlled
	var hitstop_controller: Node = _world.get_node_or_null("HitStopController")
	if hitstop_controller != null \
			and hitstop_controller.has_method("get_hitstop_physics_frames"):
		sim.hitstop_physics_frames = maxi(0,
			int(hitstop_controller.get_hitstop_physics_frames()) - 1)
	var step_events: Array = sim.step(inputs)
	frames_compared += 1
	var pure: Dictionary = sim.snapshot_row()
	_normalize_active(pure)
	# State flags come straight from the pure snapshot (not
	# snapshot_row(), whose golden-trace semantics stay untouched).
	for i in 2:
		var snap: PureFighterSnapshot = sim.fighters[i].snap
		var seat: String = "p1" if i == 0 else "p2"
		for field in STATE_FLAG_FIELDS + COMBAT_FLAG_FIELDS:
			pure[seat][field] = bool(snap.get(field))
		for field in COMBAT_INT_FIELDS:
			pure[seat][field] = int(snap.get(field))
		pure[seat]["attack_type"] = snap.attack_type
	# Live boxes are driven at the start of the next player physics
	# frame, so box fields compare against the previous pure row;
	# state/position/hp/box centres compare against the current row.
	if not _prev_pure.is_empty():
		for seat in ["p1", "p2"]:
			for field in ["hitbox_active", "hurtbox_active"]:
				pure[seat][field] = _prev_pure[seat][field]
	_compare_seat("p1", _live_row(_world.player_a), pure.p1, inputs)
	_compare_seat("p2", _live_row(_world.player_b), pure.p2, inputs)
	_compare_anim_shadow("p1", _world.player_a, sim.fighters[0].snap)
	_compare_anim_shadow("p2", _world.player_b, sim.fighters[1].snap)
	if drive_live:
		_write_back()
		# B1 slice 6: hit feedback replays after write-back so
		# signal consumers (world combo/advantage) read the pure
		# booked hitstun/attack state, not last frame's.
		for ev in step_events:
			if str(ev.get("method", "")) == "hit":
				_replay_hit_feedback(ev)
			elif str(ev.get("method", "")) == "fireball_clash":
				_replay_fireball_clash(ev)
	_prev_pure = sim.snapshot_row()
	_normalize_active(_prev_pure)


## Pure rows report JSON active; live boxes also require a shape
## (the JSON box driver disables shapeless boxes). Normalize pure
## active to the live definition without changing snapshot_row(),
## whose golden-trace semantics stay untouched.
func _normalize_active(row: Dictionary) -> void:
	for i in 2:
		var rt: PureSimCore.FighterRuntime = sim.fighters[i]
		var seat: String = "p1" if i == 0 else "p2"
		for box_name in ["hitbox", "hurtbox"]:
			var raw: Dictionary = rt.json.get_box_at_frame(rt.anim, box_name,
				int(floor(rt.clock.logic_frame)))
			row[seat][box_name + "_active"] = bool(raw.get("active", false)) \
				and raw.get("size", Vector2.ZERO) != Vector2.ZERO


## Step 3 write-back: pure snapshot wins for the fields the shadow
## comparison already proves equal (position, facing, health) plus
## velocity, so the next live frame starts from pure state. Slice 3
## adds the modelled FighterState.resolve flags + attack_type, so
## FighterState.resolve(live) is pure-driven; animation stays
## live-driven display until a later slice moves it.
func _write_back() -> void:
	for i in 2:
		var live: Node = _world.player_a if i == 0 else _world.player_b
		var snap: PureFighterSnapshot = sim.fighters[i].snap
		live.fixed_position = snap.fixed_position
		live.fixed_velocity = snap.fixed_velocity
		live.facing_direction = snap.facing_direction
		live.current_health = snap.current_health
		# HP display must follow write-back: under drive the live
		# hit path may never call apply_health_damage (pure books
		# the hit first, live resolution then sees the defender
		# already in hitstun and skips), so its healthbar sync
		# never runs and the bar stayed at full while HP dropped
		# (Wan's first-hit report, 2026-12-27). The healthbar
		# setter early-returns when the value is unchanged.
		if live.has_method("sync_healthbar_display"):
			live.sync_healthbar_display()
		var flags_before: Array = []
		for field in STATE_FLAG_FIELDS + COMBAT_FLAG_FIELDS:
			flags_before.append(bool(live.get(field)))
		var facing_before: float = live.facing_direction
		var landing_lock_before: int = live.landing_lock_frames
		# B1 slice 3 shell side effects, detected as pure
		# transitions against the live (last frame pure) state
		# before write-back overwrites it. The retired live
		# handlers spawned these from within Movement; replaying
		# here keeps them in the same physics frame pure starts
		# the action, before render.
		var dash_started: bool = not live.is_dashing and snap.is_dashing
		var backdash_started: bool = not live.is_backdashing \
			and snap.is_backdashing
		var jump_started: bool = live.jump_delay_timer <= 0 \
			and snap.jump_delay_timer > 0
		var floor_y: int = _world.FLOOR_Y if _world else 200000
		var landed: bool = live.fixed_position.y < floor_y \
			and snap.fixed_position.y >= floor_y \
			and (live.is_jumping or live.air_hit_backjump_timer > 0) \
			and not snap.is_knockfly and not snap.is_layground \
			and sim.fighters[i].spmove_name == ""
		var woke_up: bool = live.is_layground and not snap.is_layground \
			and snap.wakeup_timer > 0
		# B1 slice 4 attack transitions (pure vs last-frame live).
		var rt: PureSimCore.FighterRuntime = sim.fighters[i]
		var prev_attack_type: String = str(live.attack_type)
		var prev_spmove_name: String = ""
		if live.move_set and live.move_set.is_spmove:
			prev_spmove_name = live.move_set.get_active_move_name()
		var attack_started: bool = snap.is_attacking \
			and snap.attack_type != "none" \
			and snap.attack_type != prev_attack_type
		var special_started: bool = rt.spmove_name != "" \
			and rt.spmove_name != prev_spmove_name
		var special_ended: bool = prev_spmove_name != "" \
			and rt.spmove_name == "" 
		for field in STATE_FLAG_FIELDS + COMBAT_FLAG_FIELDS:
			live.set(field, bool(snap.get(field)))
		for field in COMBAT_INT_FIELDS:
			live.set(field, int(snap.get(field)))
		for field in MOVEMENT_INT_FIELDS:
			live.set(field, int(snap.get(field)))
		for field in MOVEMENT_FLOAT_FIELDS:
			live.set(field, float(snap.get(field)))
		for field in MOVEMENT_BOOL_FIELDS:
			live.set(field, bool(snap.get(field)))
		for field in ATTACK_INT_FIELDS:
			live.set(field, int(snap.get(field)))
		for field in ATTACK_BOOL_FIELDS:
			live.set(field, bool(snap.get(field)))
		for field in PUSH_INT_FIELDS:
			live.set(field, int(snap.get(field)))
		for field in PUSH_FLOAT_FIELDS:
			live.set(field, float(snap.get(field)))
		live.attack_type = snap.attack_type
		_mirror_attack_shell(live, rt)
		if attack_started:
			_replay_attack_start(live, snap.attack_type)
		if special_started:
			_replay_special_start(live, rt.spmove_name)
		if special_ended:
			_replay_special_end(live)
		# Facing display sync (retired FacingHandler.set_facing
		# wrote these alongside facing_direction).
		live.scale.x = signf(snap.facing_direction)
		live.scale.y = 1.0
		if live.sprite:
			live.sprite.scale.x = 1.0
		live.rotation_degrees = 0.0
		if dash_started and live.has_method("spawn_dash_smoke"):
			live.spawn_dash_smoke()
			live.play_dash_sound(false)
		if backdash_started and live.has_method("spawn_bdash_smoke"):
			live.spawn_bdash_smoke()
			live.play_dash_sound(true)
		if jump_started and live.has_method("spawn_vjump_smoke"):
			live.spawn_vjump_smoke()
		if landed and live.has_method("spawn_landing_smoke"):
			if live.animation_tree and not live.animation_tree.active:
				live.animation_tree.active = true
			live.spawn_landing_smoke()
		if woke_up and live.animation_state:
			live.animation_state.travel("wakeup")
		# B1 slices 2-3: live stance/movement sampling is retired,
		# so the fighter's in-physics animation update read last
		# frame's pure flags and animation travel lagged (slice 2:
		# block two frames late, golden trace frames 591-598).
		# When write-back changes any state/combat flag or facing,
		# refresh the animation target now — display following
		# pure state, the stage-C direction — so travel is queued
		# in the same physics frame the pure state changed.
		var flags_after: Array = []
		for field in STATE_FLAG_FIELDS + COMBAT_FLAG_FIELDS:
			flags_after.append(bool(live.get(field)))
		if (flags_before != flags_after
				or facing_before != live.facing_direction
				or prev_attack_type != snap.attack_type
				or special_started
				or (landing_lock_before > 0
					and live.landing_lock_frames <= 0)) \
				and live.has_method("_update_animation_state"):
			var inp: Dictionary = live.last_shadow_input
			live._update_animation_state(
				int(inp.get("input_dir", 0)),
				bool(inp.get("crouch_pressed", false)))
		live.global_position = Vector2(
			float(snap.fixed_position.x) / 1000.0,
			float(snap.fixed_position.y) / 1000.0)
	frames_written_back += 1


## B1 slice 4 mirror, pruned in B2 slice 3 after a reader audit.
## Kept writes each have a drive-path reader: is_spmove /
## active_move (HitCombat multi-hit, PushManager penetrable,
## FighterState animation_for, fireball spawn), is_special_moving
## (Movement gate, world recovery), has_jumped (PushManager
## helpers), timer + total_duration (HitResponseHandler multi-hit
## elapsed; MoveSet anim-finished stop gate),
## is_spmove_animation_playing (MoveSet anim-finished handler,
## still ungated — gating it is hatch-retirement work), and
## cancel is_window_open (golden-trace recorder).
## Removed writes had no drive reader, only escape-hatch
## retired-live handler internals: cancel allowed/pending
## targets (CancelWindowHandler.check_cancel, gated off under
## drive), the whole ThrowHandler phase mirror (handle_throw
## gated off; nothing else reads it), and MoveSet state
## jump_timer / initial_speed (MoveSet.process_move only).
## Pure state remains authoritative; test_69 locks the kept
## mirror contract and that the removed mirrors stay untouched.
func _mirror_attack_shell(live: Node,
		rt: PureSimCore.FighterRuntime) -> void:
	var snap: PureFighterSnapshot = rt.snap
	if live.move_set:
		var ms: Node = live.move_set
		ms.is_spmove = snap.move_set.is_spmove
		ms.is_special_moving = snap.move_set.is_special_moving
		ms.is_spmove_animation_playing = snap.move_set.is_spmove
		var state: RefCounted = ms.current_move_state
		if rt.spmove_name != "" and ms.move_library.has(rt.spmove_name):
			state.active_move = ms.move_library[rt.spmove_name]
		elif rt.spmove_name == "":
			state.active_move = null
		state.timer = rt.spmove_timer
		state.has_jumped = rt.spmove_has_jumped
		state.total_duration = \
			float(snap.move_set.current_move_state.total_duration)
	if live.cancel_window_handler:
		live.cancel_window_handler.is_window_open = rt.cancel_open


## Shell side effects of the retired Player._execute_attack, replayed on
## the pure attack-start transition: damage for the live hit
## path, whoosh/grunt, animation travel, input consumption
## (an unconsumed buffer entry would retrigger after the
## attack ends, exactly what live consumption prevented).
func _replay_attack_start(live: Node, attack_name: String) -> void:
	var is_throw: bool = attack_name in ["throw_enter", "throw_seq"]
	if is_throw:
		live.current_damage = 0.0
	elif live.ATTACK_TABLE.has(attack_name):
		live.current_damage = live.ATTACK_TABLE[attack_name].damage
	live.debug_attack_execution_count += 1
	# attack_start_frame must use the FrameCounter clock, exactly
	# like live Player._execute_attack did: world advantage math
	# subtracts it from hit_frame, which is a FrameCounter frame.
	# Engine.get_physics_frames() never pauses, while FrameCounter
	# pauses through hitstop (and resets per round), so mixing
	# clocks skewed displayed advantage by ~19 physics frames
	# (~9-10 logic frames) more after every hit (Wan, 2026-12-27:
	# heavy-attack advantage display far off). test_65 locks this.
	# Phase: this replay runs at physics priority 1000, after
	# FrameCounter has already counted the current frame; live
	# _execute_attack recorded before that count. The -1 aligns
	# the phase so start+duration lands on the measured recovery
	# frame (without it hit advantage reads 1 logic frame low).
	if _world != null and _world.frame_counter != null:
		live.attack_start_frame = _world.frame_counter.get_current_frame() - 1
	else:
		live.attack_start_frame = -1
	live.last_executed_attack = attack_name
	live.last_executed_attack_frame = Engine.get_physics_frames()
	if not is_throw:
		AttackSoundResolver.play_whoosh_sound(live, attack_name)
		AttackSoundResolver.play_attack_grunt(live, attack_name,
			live.attack_grunt_chance)
	if live.animation_state:
		live.animation_state.travel(attack_name)
	if live.player_controller \
			and live.player_controller.has_method("consume_button_input"):
		if is_throw:
			live.player_controller.consume_button_input("throw")
		else:
			var suffix: String = attack_name.get_slice("_", 1)
			live.player_controller.consume_button_input("st_" + suffix)


## Shell side effects of MoveSet._start_special, replayed on
## the pure special-start transition.
func _replay_special_start(live: Node, move_name: String) -> void:
	if live.hit_response_handler:
		live.hit_response_handler.reset_multi_hit_state()
	var move_data: Variant = null
	if live.move_set and live.move_set.move_library.has(move_name):
		move_data = live.move_set.move_library[move_name]
	if move_data != null:
		live.current_damage = move_data.damage
	if live.animation_state:
		if str(live.animation_state.get_current_node()) == move_name \
				and live.animation_player:
			live.animation_player.play(move_name)
		else:
			live.animation_state.travel(move_name)
	if move_data != null and move_data.is_freeze and live.move_set:
		live.move_set.freeze_game(live.move_set.super_freeze_time)
	if move_data != null:
		var sound_name: String = move_data.sound_type
		if AttackSoundResolver.play(live, sound_name):
			var sound_player: AudioStreamPlayer = \
				live.get_node_or_null(sound_name) as AudioStreamPlayer
			if sound_player:
				sound_player.volume_db = 0.0
	if live.player_controller \
			and live.player_controller.has_method("consume_button_input"):
		for key in ["spmove1", "spmove2", "spmove3", "super",
				"fireball", "fireballL", "fireballM", "fireballH",
				"powerkk", "spnk", "hdk", "100p", "214K", "623K",
				"dp", "dpL", "dpM", "dpH"]:
			live.player_controller.consume_button_input(key)


## Shell side effects of MoveSet.stop_special_move that pure
## does not model: AI commitment clear + animation stop.
## State/velocity/facing cleanup is pure write-back.
func _replay_special_end(live: Node) -> void:
	var ai_behavior: Node = live.get_node_or_null("AIBehavior")
	if ai_behavior and ai_behavior.has_method(
			"clear_special_move_commitment"):
		ai_behavior.clear_special_move_commitment()
	if live.animation_player:
		live.animation_player.stop()


## B1 slice 6: shell side effects of a pure-booked hit, in the
## order the retired live path produced them (take_hit feedback,
## hitstop freeze, attacker sound/VFX, signals). Authoritative
## booking (hp/stun/knockback/corner) is already write-back.
func _replay_hit_feedback(ev: Dictionary) -> void:
	var attacker: Node = _world.player_a \
		if str(ev.get("seat", "")) == "player_a" else _world.player_b
	var defender: Node = _world.player_b \
		if attacker == _world.player_a else _world.player_a
	var blocked: bool = bool(ev.get("blocked", false))
	var projectile: bool = bool(ev.get("projectile", false))
	var contact: Vector2 = ev.get("contact", Vector2.ZERO)
	var move_damage: float = float(ev.get("move_damage", 0.0))
	if projectile:
		# Live fireball node dies visually; pure booked the hit.
		var fb: Node = attacker.get("active_fireball")
		if fb != null and is_instance_valid(fb) \
				and fb.has_method("apply_pure_hit_visual"):
			fb.apply_pure_hit_visual(defender, contact, blocked)
		var hit_shape: Node = defender.get_node_or_null("Hitbox/HitShape")
		if hit_shape != null:
			hit_shape.disabled = true
	# take_hit feedback: buffered input dies with the hit, and a
	# clean hit interrupts the defender's own grunt/dash sound
	# and plays the hurt grunt (heavy at damage >= 8).
	if defender.has_node("PlayerController"):
		var controller: Node = defender.get_node("PlayerController")
		if controller.has_method("clear_buffer"):
			controller.clear_buffer()
	if not blocked:
		AttackSoundResolver.stop_attack_grunts(defender)
		AttackSoundResolver.stop_dash_sounds(defender)
		var hurt_name: String = "HeavyHurtGruntPlayer" \
			if move_damage >= 8.0 else "HurtGruntPlayer"
		if not AttackSoundResolver.play(defender, hurt_name):
			AttackSoundResolver.play(defender, "HurtGruntPlayer")
	# take_hit queued the hit/block animation travel explicitly;
	# write-back only refreshes on flag changes and a plain hit
	# changes no flag (hitstun is a timer), so queue it here or
	# the freeze flush finds no travel and the defender stays in
	# idle through hitstop (test_37).
	if defender.has_method("_update_animation_state"):
		var dinp: Dictionary = defender.last_shadow_input
		defender._update_animation_state(0,
			bool(dinp.get("crouch_pressed", false)))
	var slowmo: Node = _world.get_node_or_null("SlowMoController")
	if slowmo != null and slowmo.has_method("request_hit_freeze"):
		# Projectile hitstop freezes only the defender (pure
		# hitstop_exempt mirrors this); melee freezes both.
		slowmo.request_hit_freeze(null if projectile else attacker,
			defender)
	if not projectile and attacker.hit_response_handler != null:
		attacker.hit_response_handler.replay_pure_hit_feedback(
			defender, contact, blocked, move_damage)
	if blocked and defender.has_signal("block_detected"):
		defender.block_detected.emit(defender.name, defender.block_type)
	if attacker.has_signal("hit_detected"):
		attacker.hit_detected.emit(defender.name,
			float(ev.get("stun_logic", 0)), blocked,
			bool(ev.get("was_in_stun", false)))


## B1 slice 6: opposing fireballs cancel in pure (PR #118);
## both live nodes play their clash death at the contact point.
func _replay_fireball_clash(ev: Dictionary) -> void:
	var contact: Vector2 = ev.get("contact", Vector2.ZERO)
	for live in [_world.player_a, _world.player_b]:
		var fb: Node = live.get("active_fireball")
		if fb != null and is_instance_valid(fb) and fb.is_active \
				and fb.has_method("_apply_fireball_clash"):
			fb._apply_fireball_clash(contact)


## C1: one seat's pure pose vs live display pose. Live name is
## the tree node, except landing (tree inactive, AnimationPlayer
## plays landing — same special case JsonDisplayDrive handles).
## Frame compares only when names match; a name mismatch is
## classified by pair instead of polluting the frame histogram.
func _compare_anim_shadow(seat: String, live: Node,
		snap: PureFighterSnapshot) -> void:
	if live == null or snap == null:
		return
	var live_name: String = ""
	var live_frame: int = 0
	var landing: bool = live.animation_tree != null \
			and not live.animation_tree.active \
			and live.animation_player != null \
			and str(live.animation_player.current_animation) == "landing"
	if landing:
		live_name = "landing"
		live_frame = int(floor(live.landing_clock.logic_frame))
	elif live.animation_state != null:
		live_name = str(live.animation_state.get_current_node())
		live_frame = int(floor(live.combat_clock.logic_frame))
	if live_name == "":
		return
	anim_frames_compared += 1
	var live_clip: String = live_name
	if live.json_display != null:
		live_clip = live.json_display._json_clip_for_tree_node(live_name)
	if snap.anim_clip == live_clip:
		anim_clip_match += 1
	if snap.anim_name == live_name:
		anim_name_match += 1
		var diff: int = snap.anim_frame - live_frame
		var loop_mode: String = "none"
		var clip_len: int = 0
		if live.json_display != null:
			var json_data: CharacterJsonData = live.json_display.get_character_json()
			if json_data != null:
				loop_mode = str(json_data.get_animation(live_clip).get("loop_mode", "none"))
				clip_len = json_data.get_animation_length_logic_frames(live_clip)
		if loop_mode != "none" and clip_len > 0:
			diff = ((diff % clip_len) + clip_len) % clip_len
			if diff > clip_len / 2:
				diff -= clip_len
		else:
			anim_frame_max_diff_nonloop = maxi(
				anim_frame_max_diff_nonloop, absi(diff))
		anim_frame_diff_hist[diff] = int(anim_frame_diff_hist.get(diff, 0)) + 1
		anim_frame_max_diff = maxi(anim_frame_max_diff, absi(diff))
	else:
		var key: String = "%s|%s|%s->%s" % [segment, seat, snap.anim_name, live_name]
		anim_mismatch_pairs[key] = int(anim_mismatch_pairs.get(key, 0)) + 1


func anim_shadow_summary() -> Dictionary:
	return {
		"frames": anim_frames_compared,
		"name_match": anim_name_match,
		"clip_match": anim_clip_match,
		"mismatch_pairs": anim_mismatch_pairs.duplicate(),
		"frame_diff_hist": anim_frame_diff_hist.duplicate(),
		"frame_max_diff": anim_frame_max_diff,
		"frame_max_diff_nonloop": anim_frame_max_diff_nonloop,
	}


func _live_row(player: Node) -> Dictionary:
	var hit: CollisionShape2D = player.get_node_or_null("Hitbox/HitShape")
	var hurt: CollisionShape2D = player.get_node_or_null("Hurtbox/HurtShape")
	var row: Dictionary = {
		"x": float(player.fixed_position.x) / 1000.0,
		"y": float(player.fixed_position.y) / 1000.0,
		"state": FighterState.state_name(FighterState.resolve(player)),
		"hp": player.current_health,
		"hitbox_active": hit != null and hit.shape != null and not hit.disabled,
		"hitbox_x": hit.global_position.x if hit else 0.0,
		"hitbox_y": hit.global_position.y if hit else 0.0,
		"hurtbox_active": hurt != null and hurt.shape != null and not hurt.disabled,
		"hurtbox_x": hurt.global_position.x if hurt else 0.0,
		"hurtbox_y": hurt.global_position.y if hurt else 0.0,
	}
	for field in STATE_FLAG_FIELDS + COMBAT_FLAG_FIELDS:
		row[field] = bool(player.get(field))
	for field in COMBAT_INT_FIELDS:
		row[field] = int(player.get(field))
	row["attack_type"] = str(player.get("attack_type"))
	return row


func _compare_seat(seat: String, live: Dictionary, pure: Dictionary,
		inputs: Array) -> void:
	if str(live.state) != str(pure.state):
		_record(seat, "state", live, pure, inputs)
	if str(live.attack_type) != str(pure.attack_type):
		_record(seat, "attack_type", live, pure, inputs)
	for field in BOOL_FIELDS + STATE_FLAG_FIELDS + COMBAT_FLAG_FIELDS:
		if bool(live[field]) != bool(pure[field]):
			_record(seat, field, live, pure, inputs)
	for field in COMBAT_INT_FIELDS:
		if int(live[field]) != int(pure[field]):
			_record(seat, field, live, pure, inputs)
	for field in NUMERIC_FIELDS:
		if absf(float(live[field]) - float(pure[field])) > EPS:
			_record(seat, field, live, pure, inputs)


func _record(seat: String, field: String, live: Dictionary,
		pure: Dictionary, inputs: Array) -> void:
	divergence_count += 1
	if field in ["x", "y"]:
		max_pos_lag = maxf(max_pos_lag,
			absf(float(live[field]) - float(pure[field])))
	var key: String = "%s.%s" % [seat, field]
	_by_field[key] = int(_by_field.get(key, 0)) + 1
	if divergences.size() >= MAX_RECORDED:
		return
	divergences.append({
		"segment": segment,
		"frame": Engine.get_physics_frames(),
		"seat": seat,
		"field": field,
		"live": live[field],
		"pure": pure[field],
		"live_state": live.state,
		"pure_state": pure.state,
		"input": inputs[0] if seat == "p1" else inputs[1],
	})


## Compact per-segment summary for tests / PR reports.
func summary() -> Dictionary:
	var by_field: Dictionary = _by_field.duplicate()
	var first: Dictionary = {}
	for d in divergences:
		if not first.has(d.segment):
			first[d.segment] = d
	return {
		"frames_compared": frames_compared,
		"max_pos_lag": max_pos_lag,
		"divergence_count": divergence_count,
		"recorded": divergences.size(),
		"by_field": by_field,
		"first_by_segment": first,
	}

# 2ndFight

A 2D fighting game built in **Godot 4.7.2**, with deterministic fixed-point physics
running at a 120 Hz tick and frame data authored in 60 FPS logical frames.

Three characters are playable — **DAV**, **DEN**, and **WOO** (incomplete) — with
normals, specials, throws, dashes, blocking, juggle/knockfly states, and a
scripted AI opponent.

> **This README is a roadmap.** It documents where the codebase is heading and
> which optimizations remain. The authoritative, detailed plan lives in
> [`plan_game.md`](plan_game.md); this file is the executive summary.

---

## Why there is a roadmap

The game works, but it grew organically. An architecture review identified four
structural problems that make every new feature more expensive than the last:

| Problem | Symptom |
|---|---|
| Four coexisting time domains | Seconds, 60 FPS logical frames, 120 FPS physics frames, and a `FrameCounter` all mixed together, with dozens of scattered `*2` / `*120` / `/2.0` conversions |
| ~34 boolean state flags | `is_hit`, `is_knockfly`, `is_blocking`, `is_attacking`, `is_dashing`… combinations are unenforceable, so illegal states are reachable. Stage 2 slice 1 added a state layer that makes the remainder testable and deleted 6 dead flags; slice 2 ported the attack subsystem onto it and deleted one more; slice 3 ported the movement subsystem onto it (no further deletions, 32 held); slice 7 deleted the first *duplicate* flag (`is_wakeup_locked` ≡ `is_wakeup`, 31 held); slice 8 folded the first flag *into its own timer* (`is_wakeup` ≡ `wakeup_timer > 0`, 30 held); simulation-core slice 2 folded four more timer-backed flags (`is_hit`, `is_blocking`, `is_landing`, `is_air_hit_backjump`) and routed remaining combat reads through `FighterState`. Reproducible count (member-level `var x: bool` in `Movement`/`fighter`/`player`, excluding `@export` config and locals): **33 → 26** |
| Frame data spread across sources | The same numbers live in scripts, scenes, and tables, so they drift apart |
| Two overlapping input paths | `InputManager` and `PlayerController` both interpret input, with different buffering rules |

The work is organized into six stages. **The guiding rule is that the game must
play identically after each refactor** — behavior changes are a separate concern
from structural changes.

---

## Ground rules for this refactor

These are non-negotiable and apply to every contribution:

1. **Safety net first.** No refactor without tests covering the behavior being changed.
2. **Behavior must not change.** Verified by frame tests, not by eyeballing.
3. **No big-bang rewrites.** One timer family, one subsystem, one slice at a time.
4. **No purely cosmetic cleanup.** Reformatting untouched code creates review noise
   and hides real changes. (This is why `gdlint`'s ~2400 existing line-length
   warnings are deliberately *not* treated as a gate — fixing them would touch
   every file and obscure genuine diffs.)
5. New moves go through the existing data pipeline; they don't add new logic paths.

---

## Stage status

| Stage | Goal | Status |
|---|---|---|
| **0** | Stop the bleeding: `DebugLogger`, frame-test harness, frame data table, contributor rules | ✅ Done |
| **1** | **Unify the time domain** — all gameplay logic in integer physics frames | ✅ Done (all 6 timer families migrated + conversions consolidated) |
| **2** | **Explicit state machine** — replace the boolean flags | 🔄 In progress — slices 1–8 landed (read-only state layer, attack / movement / hit-reaction / block subsystems ported, animation chain unified into one definition, AI `attack_type` parity fixed, AI crouch-backdash bug fixed, dead `_physics_process_jump` entry and the duplicate `Player._compute_target_state` removed; first duplicate flag pair `is_wakeup`/`is_wakeup_locked` collapsed; first flag folded into its frame counter (`is_wakeup` → `wakeup_timer > 0`); 7 dead flags deleted + 1 duplicate + 1 folded, 33 → 30, test count 30 → 44) |
| **3** | **Consolidate frame data** — one source of truth, fix corrupt entries | 🔄 Slice 1 landed — DEN `fireball` now uses one external `SpecialMoveData` source; source routing is CI-checked; remaining embedded specials and frame-data migration are still pending |
| **4** | **Converge input handling** — a single `ActionMapper` | 🔄 Partial — parity fix #1 landed (AI `attack_type` restored via shared `PlayerController.resolve_attack_type`); `InputManager` / `PlayerController` collapse to a single `ActionMapper` still pending |
| **5** | **Cleanup** — dead code, docs, scene splitting | ⏳ Planned |
| — | **CI** — run frame tests on every push/PR | ✅ Active (`.github/workflows/frame-tests.yml`) |

---

## Roadmap

### Stage 1 — Unify the time domain ✅

**Target invariants**

- Every gameplay timer is an `int` counted in physics frames, decremented by `1` per `_physics_process`.
- Frame data (hitstun / blockstun / durations) is stored in 60 FPS logical frames and converted **once**, at the data-loading boundary.
- Seconds only survive in UI, camera, BGM, and visual tweens.
- Exactly **one** logical-frame ↔ physics-frame conversion point remains in the codebase.

**Why it matters beyond tidiness:** during hitstop the engine sets
`Engine.time_scale = 0.02`, which scales `delta`. Any timer still counting in
seconds silently stretches by up to 50×. Frame-counted timers are immune.

**Done**

- ✅ `landing` timer family: `landing_lock_timer: float` (seconds) → `landing_lock_frames: int` (physics frames), across all 26 read/write sites.
- ✅ Removed the write-only dead flag `_landing_interrupted_by_input`.
- ✅ Extracted `Player._enter_landing_state()`, collapsing three byte-identical copies of the landing-entry block.
- ✅ PushManager stun-lock family: `knockfly_timer` / `hit_timer` / `block_timer` / `block_push_timer` (`float` seconds, `-= delta`) → `knockfly_frames` / `hit_lock_frames` / `block_lock_frames` / `block_push_frames` (`int` physics frames, `-1` per tick). PushManager still owns the decrement so knockfly velocity interpolation stays atomic, but it now **freezes during hitstop** — the old `-= delta` path kept advancing while `fighter.gd` returned early.
- ✅ Knockfly duration conversion goes through `Movement.start_knockfly_timer()` → `seconds_to_lock_frames()` (0.4s → 49). Hit/block locks seed from the already-converted physics-frame counts (`hitstun_frames` / `blockstun_frames`), so they stay aligned.
- ✅ `floor_snap_immunity_timer` type corrected to `int` (it was already decremented by 1).
- ✅ New frame tests `test_18` / `test_19` / `test_20` pin the conversion formula and the hitstop freeze.
- ✅ **Closing slice** — the remaining timer families, all landed:
  - Every designer-seconds seed now flows through `Movement.seconds_to_frames_nearest()`,
    replacing the ~12 scattered `int(round(sec * 120))` sites (jump delay 0.1→12, double-tap
    window 0.3→36, dash 0.35→42, layground 0.2→24, wake-up, attack movement, air-hit backjump
    0.2→24, floor-snap immunity 0.1→12). Bit-identical values at 120 Hz.
  - `air_hit_backjump_timer` / `floor_snap_immunity_timer` seeds no longer spell
    `* LOGIC_FPS * 2`; the split is gone.
  - Logic↔physics conversion consolidated to **one** function,
    `Movement.logic_frames_to_physics_frames()`. Duplicates removed: Fighter's two unused
    second-based helpers deleted (one kept as a thin delegate), ThrowHandler's private copy
    deleted, `HitResponseHandler` and `world.gd` inline `×2`/`×FPS_RATIO` formulas routed here.
  - `combo_reset_timer` (float seconds, `-= delta`) → `combo_reset_frames` (int ticks):
    seeded as `hitstun_logic × 2 + seconds_to_lock_frames(0.2)` (24-frame hitstun → 48+25 = 73),
    −1 per tick, immune to `time_scale`.
  - AI pacing timers → physics frames: `decision_cooldown` → `decision_cooldown_frames`,
    `commitment_timer` → `commitment_frames`, `opponent_search_timer` → `opponent_search_frames`
    (with `AIBehavior` moving from `_process` to `_physics_process`). Seeds 0.033s→4 ticks,
    0.016s→2, 0.05s→6 — exactly the "2/1/3 logical frames" the original comments *intended*;
    previously the real tick count drifted with render framerate and `time_scale`.
    The blockstun clamp also simplified: `min(commitment_frames, blockstun_frames)` — same
    integer domain, no more `÷120` round-trip.
  - `PlayerController` double-tap window: `double_tap_timer: float` decremented in `_process`
    (real-time!) → `double_tap_frames: int` in `_physics_process`, exactly 36 ticks, matching
    the `neutral_timer` window it feeds. `Movement.double_tap_timer` (a *duration*, not a
    countdown) renamed to `double_tap_window_seconds` to kill the name collision.
  - Dead class `SpecialMoveBase` (zero references repo-wide; hosted the leftover
    `jump_timer`/`timer` second-domain paths) removed.

**Conversion boundaries (the only ones that remain in gameplay logic)**

| Function (`static`, all on `Movement`) | Semantics | Families |
|---|---|---|
| `seconds_to_lock_frames(sec)` | `floor(sec×fps)+1` — reproduces the legacy `-= delta` float countdown | landing lock, knockfly duration, combo buffer |
| `seconds_to_frames_nearest(sec)` | `round(sec×fps)` — legacy *seed* arithmetic, values unchanged | dash / jump delay / double-tap / layground / wake-up / attack movement / air-hit backjump / AI intervals |
| `logic_frames_to_physics_frames(f)` | logic (60 FPS) → physics frames, single ×2 implementation | hitstun / blockstun / move durations / throw windows |

**Disclosed one-frame deltas (intentional, test-pinned)**

- The combo-label window used to be drained by a float loop whose last subtraction
  sometimes crossed zero a frame early (24-frame hitstun measured 72 ticks; other stun
  values 73). The frame-based seed is a constant `stun×2 + 25`. Only the label's lifetime
  moves ±1 tick (8 ms); combo *counting* is unaffected (it reads the fighters' actual stun
  frames). `test_13` / `test_21` pin the new value.
- AI decision cadence was previously measured in render-frame deltas — i.e. not
  deterministic across environments to begin with. It is now fixed in physics ticks.

**Deferred (explicitly beyond Stage 1)**: the three AI *subsystem* pacing timers
(`AIComboSystem.combo_timer`, `AIDecisionLayers.cache_timer`/`special_cooldown_timer`,
`ThreatAssessment.projectile_check_timer`) and the unused generic `TimerManager` fold
into Stage 4 (AI/input convergence). UI-only seconds domains (`FrameCounter`, labels,
camera, BGM, tweens) stay seconds per the ground rules.

> ⚠️ **Conversion gotcha, learned the hard way.** The legacy pattern
> `timer = max(0, timer - delta)` looping while `timer > 0` does **not** run
> `seconds × fps` times. At 120 Hz, `0.2s` runs **25** frames, not 24: after 24
> floating-point subtractions the residue is `5.2e-17`, still `> 0`, buying one
> extra frame. Converting with `round()` silently shortens the state by a frame.
> Use `Movement.seconds_to_lock_frames()` — `floor(sec * fps) + 1` — which
> reproduces the old counts exactly (`0.2→25`, `2/60→5`, `0.001→1`).
> The two families must **not** be swapped: `seconds_to_frames_nearest` exists because
> seed-based timers (dash!) were *born* rounding — using lock-style there makes dash 43.

### Stage 2 — Explicit state machine 🔄

Replace the booleans with one explicit state enum plus a transition table, so
illegal combinations become unrepresentable rather than merely discouraged.
Migrate subsystem by subsystem; during the transition, flags and states run in
parallel and the tests keep them aligned.

**Slice 1 — the state layer exists and is pinned (landed)**

The order matters here: writing a state machine *first* and porting the control
flow to it *second* is what makes each later slice reviewable. So slice 1 adds
the state layer as a **read-only derivation** and changes no behavior at all.

- ✅ **`FighterState`** (`scripts/core/FighterState.gd`) — a 19-value `State`
  enum plus `resolve(fighter)`, a **pure function** that derives "exactly one
  active state" from today's flags. It writes nothing; the control flow still
  reads flags. Entry points: `Fighter.get_fighter_state()` /
  `get_fighter_state_name()`.
- ✅ **The priority order is now written down.** `resolve()` deliberately
  replicates the two existing animation chains
  (`Player._compute_target_state` → `AnimationManager.compute_target_state`),
  because those chains *are* this game's de-facto state priority. Previously
  that order lived only as an implicit convention split across two files; now
  `test_26` fails the moment they drift apart.
- ✅ **14 dead flags/variables deleted**, each proven unread by a
  comment-stripped read/write analysis over every `.gd`/`.tscn`/`.tres`
  (checking for dynamic `get`/`set` and scene overrides too):
  - Flags: `is_crouch_transition_played`, `is_crouch_held`, `is_airborne`,
    `_landing_timer_initialized`, `is_being_pushed`, `is_air_hit_knockfly`
  - Variables: `current_mode`, `cancel_window_duration`, `powerkk_blockstun`,
    `knockback_start_x`, `last_hit_attack_name`, `initial_blockstun_frames`,
    `initial_hitstun`, `knockback_total_time`, `hit_push_timer`,
    `hit_push_offset`, `dash_direction`, `pending_jump_b_seek`,
    `air_hit_backjump_up_speed`, and the `@deprecated` seconds-domain push pair
    `initial_blockstun` / `block_push_velocity`
- ✅ **Two unreachable code paths removed** (this is the part that was actually
  hiding bugs, not just noise):
  - The whole **`is_push_back` family** (`push_back_velocity` / `push_back_frames`
    / `initial_push_back_frames` / `push_back_timer`). Its only assignment
    repo-wide was `= false`, inside the very branch it guards — so the
    "push-apart deceleration" path was dead from the start, yet `is_push_back`
    still appeared as a fake mutual-exclusion term in **five** guard conditions
    (Dash / Jump / Walk ×2 / AI-dash). Removing it leaves those conditions
    identically valued.
  - The **linear knockfly decay branch** in `PushManager`, selected by
    `is_air_hit_knockfly` — a flag never set to `true` anywhere, so the
    quadratic curve was always the one running.
- ✅ Boolean state flags in the three core scripts: **37 → 31**.

**Disclosed divergences (found, not introduced)**

Brute-forcing `resolve()` against both animation chains over 55k+ flag
combinations turned up exactly two places where they disagree. Both are gaps in
the *animation* layer, not transcription errors — and fixing them would change
behavior, which slice 1 is not allowed to do (ground rule 2). They are modeled
honestly in the state layer, documented in `FighterState.gd`, and skipped **by
explicit state condition** in `test_26` (skips are counted and printed, so a
genuinely new divergence can't hide inside the exemption):

1. **`is_being_thrown` has no animation branch at all.** The victim keeps
   playing whatever animation was active when grabbed (walk/attack/crouch);
   `ThrowHandler` takes over position to paper over it. The state layer reports
   `BEING_THROWN`, which is what the frame actually means (input is discarded,
   position is externally driven).
2. **Airborne with both `is_jumping` and `is_air_attacking` false** falls
   through to `return "Walk"` — a walk animation while off the ground. Reachable
   e.g. for the few frames after an air-hit backjump ends before landing. The
   state layer reports `JUMP`.

**Slice 2 — the attack subsystem reads the state layer (landed)**

Slice 1 built the state layer; slice 2 is the first slice that actually *routes
control flow through it*. The attack subsystem goes first because its boundary is
the cleanest (`plan_game.md` §6 migration order: attacks → movement → hit
reactions).

- ✅ **One attack entry point, not two.** `Fighter._physics_process` still
  carried the pre-refactor attack check (`st_mp_pressed or st_mk_pressed` →
  `is_attacking = true`). It ran *earlier* every frame than `AttackExecutor`,
  used a **different** guard set (extra `not is_crouching`, missing
  landing/wakeup/layground), ignored button priority, and never consumed the
  input buffer. Its three observable effects were checked one by one before
  removal:
  | Effect | Verdict |
  |---|---|
  | `current_damage = 10.0` | Unobservable — the only reader (`HitResponseHandler._get_hit_parameters`) uses it as a default and then always overwrites it from `ATTACK_TABLE[attack_type].damage` / `active_move.damage`. Its `input_data.has("damage")` branch has no producer anywhere in the repo |
  | `is_attacking = true` on a frame where `AttackExecutor` also fires | Duplicate write, same value |
  | `is_attacking = true` on a frame where it does **not** | The only real difference — and it is a bug (see below) |
- ✅ **The "orphan attack" state is now structurally impossible.** That third row
  left `is_attacking = true` with `attack_type` still `"none"`: the animation
  layer plays `"Walk"`, `MoveSet` refuses to start a special, the jump/dash
  guards all block, and `attack_duration_timer` stays `0`, so no timer ever
  reclaims it. Two windows reach it — the physics frame right after a no-input
  touchdown (`landing_lock_frames` 5→4 with `_landing_forced_frames` still `1`,
  so the landing-attack cancel cannot fire yet), and the frame an attack
  animation ends (`reset_attack_state` just cleared `attack_type` while the
  same-attack dedup lock blocks re-execution). Both are one frame wide and the
  30-frame `InputBuffer` usually self-heals them on the next frame — narrow, but
  not legal. With the entry point gone, `is_attacking = true` has exactly two
  writers left (`Player._execute_attack`, `ThrowHandler` entering `throw_seq`),
  and **both** write a valid `attack_type` in the same block; every
  `attack_type = "none"` writer clears `is_attacking` in the same block. So
  `FighterState.check_invariants()` gained a new rule — *attacking requires a
  legal `attack_type`* — that holds **by construction**, not by convention, and
  `test_25`/`test_29` assert it every frame.
- ✅ **Attack gates consolidated 3 → 1.** "Can I attack right now" had three
  non-identical copies: `Player.is_valid_ground_state`, the recomputed copy
  inside the landing-attack-cancel branch (landing term dropped), and
  `Fighter`'s legacy `is_valid_state`. The first two are now
  `FighterState.can_start_ground_attack()`; the third is gone with its entry
  point. `Player.is_valid_air_state` became `FighterState.can_start_air_attack()`.
  All three new predicates are **value-identical** to the expressions they
  replaced, verified by enumerating all 16,384 combinations of the 14 flags they
  read (0 mismatches) and pinned per-frame in-engine by `test_30`.
  The landing-cancel copy turned out to be provably redundant: it dropped the
  landing term, but `is_landing`/`landing_lock_frames` are cleared two lines
  earlier, so that term was already constant-true.
- ✅ **Attack ids have one definition.** `st_*`/`cr_*`/`jump_*` lived in three
  overlapping lists in `player.gd` (`_ATTACK_NAMES`, `GROUND_ATTACK_ANIMS`,
  `AIR_ATTACK_ANIMS`) plus a fourth inline literal list in `AnimationManager`.
  The three in `player.gd` are now `FighterState.GROUND_ATTACK_IDS` /
  `AIR_ATTACK_IDS`; `AnimationManager`'s copy belongs to Stage 3 (it is an
  animation-layer table and should move with the frame data).
- ✅ **Throw detection consolidated.** `is_attacking and attack_type in
  ["throw_enter", "throw_seq"]` was written out in 5 places (`Player` ×3,
  `AttackExecutor`, `PushManager` ×2 as a bare string pair). Now
  `FighterState.is_throw_in_progress(f)` / `is_throw_attack_id(id)`.
- ✅ **One more dead flag removed: `_was_in_hitstop`.** Its only reader was a
  hitstop edge-detector whose two branches were both no-ops (one assigned two
  never-used locals, the other was `pass`). Deleted with the block; the only
  live use of `is_in_hitstop` is the attack-duration freeze right below it.
- ✅ **One more dead flag removed: `_was_in_hitstop`** (its only reader was a
  hitstop edge-detector whose two branches were both no-ops).
- ✅ Boolean state flags in the three core scripts: **33 → 32**.
  > Counting rule, so the number is reproducible: member-level `var x: bool`
  > declarations in `scripts/core/Movement.gd` + `fighter.gd` + `player.gd`,
  > excluding `@export` config toggles (`is_ai_controlled`, `skip_pushbox`,
  > `startup_logs`) and function-local variables — i.e.
  > `grep -cE '^var [A-Za-z_]+: bool' <those three files>`.
  > Slice 1's "37 → 31" used a different, undocumented rule (it is not
  > reconstructible from the current tree), so the two series are **not**
  > directly comparable; from here on this is the rule.

**Disclosed findings (found while porting, deliberately *not* fixed here)**

Each of these is a behavior change or belongs to another stage, so ground rules
2 and 3 say hands off — but they are written down so they are not re-discovered:

1. **`current_damage` is effectively write-only.** Every read path overwrites it
   in the same expression. It should disappear when frame data becomes the
   single source of truth (Stage 3).
2. **`AttackBase` is a dead third attack entry point** — `class_name`, zero
   references repo-wide (no scene, no script, no `.tres`). It was *not* deleted:
   it carries exactly the `startup/active/recovery` counters `plan_game.md` §6
   wants the Attack states to own, so Stage 3 should decide between reviving it
   as that owner and deleting it.
3. **The cancel window is human-only.** `check_cancel()` reads
   `input_data.attack_type`, which `PlayerController.get_input_data()` provides
   but the AI's `get_ai_input()` merge does not — so hit-confirm cancels can
   never fire for a CPU fighter. That is Stage 4 (input convergence), where the
   two input paths merge.
4. **`get_input()` runs 3–4× per physics frame** (`Movement`, the `TimerHandler`
   landing checkpoint, `Player`). For humans it is idempotent (the input buffer
   is stateful, reads are not); for the AI each call re-queries
   `get_ai_input()`. Also Stage 4.

**Slice 3 — the movement subsystem reads the state layer (landed)**

Slice 2 ported attacks; slice 3 does the same for **Walk / Dash / Jump** (the
Landing system is already in the state layer via `is_landing` / `landing_lock_frames`).
Same three-step recipe: move the guard into `FighterState`, prove equivalence
by enumeration, pin it per-frame with a `test_30`-style comparison.

- ✅ **Three movement guards consolidated into one definition.**
  - `FighterState.can_walk(f, is_special_moving)` replaces
    `WalkHandler.handle_walk` 內聯展開的 `can_walk`（含 knockback / corner push /
    block knockback 幀計數器）
  - `FighterState.can_dash(f, is_special_moving)` replaces
    `DashHandler.handle_dash` 守衛，以及 `Movement._physics_process` 內
    AI 直接 dash 的**前衝**分支
  - `FighterState.can_jump(f, jump_pressed, is_special_moving)` replaces
    `JumpHandler.handle_jump` 開頭的兩個 if（`is_landing` / `is_being_thrown`）
    加上主守衛（`on_floor` + 跳躍輸入 + 戰鬥狀態清單 + `jump_delay_timer <= 0`）
  - 三份舊表達式**全 262,144 種旗標組合**（17 旗標 × 2 jump_pressed 值）
    與新守衛**逐值等價**（Python 暴力窮舉，0 分岔）
  - `test_31` 600 幀隨機輸入逐幀比對三組對照組 vs `FighterState`，並要求
    三種守衛各自至少為真一次（避免「永遠 false 假綠」）
- ✅ **One disclosed bug held, not fixed (ground rule #2).**
  `Movement._physics_process` 裡 AI 的 `has_backdash_pressed` 分支缺
  `not is_crouching` 守衛，與前衝分支 / `DashHandler` 都不一致 —— 那是
  真的 bug（蹲下時 AI 仍會後衝），但改它會改變行為，所以本切片把
  `_ai_backdash_can_dash` 保留為舊版略寬鬆的展開並在註解標記，
  留給 Stage 2 切片 4 與受擊子系統一併修。
- ✅ **Stage 4 收攏 #1：AI 取消窗口的「死路徑」修掉。** Stage 2 切片 2
  披露的 finding #3 —— `check_cancel(input_data.attack_type, ...)` 對
  CPU 永遠是 "none"（AI 的 `_neutral_input()` / `_compute_ai_input()` 完全
  沒帶 `attack_type` 鍵）—— 已修。把 `PlayerController.get_input_data()`
  內聯的 17 行優先級鏈抽成 `static func resolve_attack_type(d)`，
  `Player.get_input()` 在 AI merge 之後補上正確的 `attack_type` 與
  `character_id`（65,536 種按鍵 × 角色組合與舊鏈值等價）。人類路徑
  (`PlayerController.get_input_data()`) 也改用同一份 helper，行為一幀不變。
  - 新增 `test_32`：p1=AI / p2=人類，600 幀隨機按鍵，逐幀斷言
    `input.has("attack_type")` 兩條路徑都成立，且 `attack_type` 值與
    `resolve_attack_type()` 對照組一致；要求出現 ≥ 3 種 attack_type
    且 AI 路徑至少一次非 `"none"`（否則測試在「AI 永遠不攻擊」時會假綠）。
- ✅ **No flags removed this slice.** 切片 3 與 Stage 4 收攏 #1 都**只**改
  控制流讀什麼，不改旗標數。核心三檔 bool 旗標仍為 **32**（見 §Stage 2 切片 2
  的計數規則）。旗標真正消失仍要等切片 4（受擊族）把守衛搬完。

**Disclosed findings (found while porting, deliberately *not* fixed here)**

1. **AI 直接 backdash 缺 `not is_crouching` 守衛**（見上） —— 切片 4 與受擊
   守衛一起收攏時統一修，因為它屬於「舊守衛彼此不一致」這類。
2. **`_compute_ai_input()` 內聯設定的 17 種按鍵仍是散落狀態**，等 Stage 4
   真正把 `InputManager` / `PlayerController` / `MoveSet._handle_input` 三條
   輸入路徑收攏到 `ActionMapper` 時一併結構化。本切片只是讓 AI 路徑**形狀**
   與人類路徑一致（`attack_type` 鍵存在且正確），沒碰背後的按鍵邏輯。

**Slice 4 — the hit-reaction subsystem reads the state layer (landed)**

Slice 3 ported Walk / Dash / Jump; slice 4 does the same for **Hitstun /
Blockstun / Knockfly / Knockdown / Wakeup** (plus the two throw phases, which
are the hit-reaction family's "input is owned by someone else" cases). Same
three-step recipe: move the guard into `FighterState`, prove equivalence by
exhaustive enumeration in Python, pin it per-frame with a `test_30`-style
comparison.

- ✅ **Four scattered hit-reaction guards consolidated into one definition.**
  - `FighterState.is_input_locked(f)` replaces `Player.get_input()`'s five
    early-return conditions (`is_knockfly or is_wakeup or is_hit or
    is_layground` + throw-in-progress + `is_being_thrown`) that hand back a
    neutral input dict. It deliberately **excludes blockstun** — during block
    stun input is still buffered for a punish (the "can I act on it" gate is
    the attack/dash/jump predicates, a separate door), and the old chain read
    `is_blocking` nowhere.
  - `FighterState.is_combo_stunned(target)` replaces the **two identical
    copies** of the 5-term combo-continuation chain (`hitstun_frames > 0` /
    `waiting_for_hit_stop_end` / `is_air_hit_backjump` / `is_knockfly` / the
    no-`hitstun_frames`-field `is_hit` fallback) — one in
    `HitResponseHandler` (melee), one in `fireball.gd` (projectile). Any drift
    between them would make the combo counter / hit-confirm disagree across
    the two attack paths.
  - `FighterState.can_initiate_throw(f)` replaces
    `ThrowHandler._can_initiate_throw()` (`is_attacking && attack_type !=
    "throw_enter"` / knockfly / hit / blocking / airborne).
  - `FighterState.can_be_thrown(target)` replaces the grab target filter
    (`is_knockfly or is_being_thrown` → skip).
  - All four were verified value-identical by **Python brute-force over every
    flag combination they read** (384 / 64 / 192 / 4 combos, 0 mismatches),
    then pinned per-frame in-engine by `test_34` (600 frames of seeded random
    input, both fighters genuinely getting hit / blocking / knocked flying /
    knocked down / waking up, with coverage assertions so an always-true or
    always-false guard can't pass green).
- ✅ **The disclosed AI backdash bug is fixed (the one deliberate behavior
  change).** Slice 3 left the AI's direct-**backdash** branch on a hand-written
  guard (`_ai_backdash_can_dash`) that was missing the `not is_crouching` term
  the forward-dash branch and `DashHandler` both had — so a crouching AI could
  still backdash. The forward branch had already moved to
  `FighterState.can_dash`; this slice points **both** AI dash branches (and the
  human double-tap path, which already used it) at the same `can_dash`, so a
  crouching AI is now correctly refused. Exhaustive proof: the new guard equals
  `old_guard and not is_crouching` over all 4,096 combinations (0 mismatches),
  i.e. identical everywhere except the 3 combos where the old guard buggily
  allowed a crouching backdash. `test_35` pins it deterministically by forcing
  the AI's committed input to `backdash` and asserting it does **not** fire
  while crouching but **does** fire while standing (the standing control case
  proves the injection works and the guard isn't just always-false).
- ✅ **No flags removed this slice.** As in slice 3, the work only changes what
  the control flow *reads*, not the flag count. The reproducible member-level
  `var x: bool` count across `Movement.gd` + `fighter.gd` + `player.gd` stays at
  **32** (slice 2's rule). Flags actually disappear once the later slices stop
  reading the now-duplicated booleans.

**Disclosed findings (found while porting, deliberately *not* fixed here)**

1. **BlockingHandler's stance-entry guard is its own looser copy.** It admits
   the block stance on `not (is_hit or is_knockfly or is_layground)` — note it
   does **not** list `is_blocking` — while the reset branch uses a different
   four-term list. It behaves (blockstun re-samples the held direction, which is
   intended), so it was left in place rather than folded into a new predicate
   this slice; it belongs with the block/input convergence.
2. **`fighter.take_knockfly()` has zero callers** repo-wide (no `.gd` / `.tscn`
   call site). It is dead code carrying an older knockfly-entry path; Stage 5
   cleanup should delete it (left untouched here to keep this slice a
   guard-consolidation slice).
3. **The AI's `_action_to_input` 17-key dictionary is still inline** — the
   slice-3 finding; it still awaits the Stage 4 `ActionMapper` convergence.

**Slice 5 — the block subsystem reads the state layer (landed)**

Slice 4 ported the hit-reaction guards; slice 5 does the same for the **block
stance** (`is_holding_back` / `is_crouch_blocking` / `is_proximity_blocking`)
and removes the dead entry point the plan had pencilled in for the tail.
Same three-step recipe: move the guard into `FighterState`, prove equivalence
by exhaustive enumeration in Python, pin it per-frame with a `test_30`-style
comparison.

- ✅ **The two block-stance guards consolidated into one definition each.**
  `BlockingHandler.handle_blocking` carried two *different* inline guards —
  and they must stay different (merging them would change behavior):
  - `FighterState.can_enter_block_stance(f, is_special_moving)` replaces the
    entry guard (`is_on_floor` + not attacking / dashing / backdashing /
    special-moving + not hit / knockfly / layground). It deliberately
    **excludes `is_blocking`** — that is what lets the entry branch keep
    running during blockstun and re-sample the held-back direction every frame
    (the "blockstun re-samples the held direction" behavior slice 4 disclosed
    as finding #1). Adding `is_blocking` there would freeze `is_holding_back`
    at its pre-block value.
  - `FighterState.can_release_block_stance(f)` replaces the else-branch guard
    (`not (is_hit or is_knockfly or is_blocking or is_layground)`) — stance
    flags are held through stun so the entry branch can re-sample them after
    it ends.
  - Exhaustive proof: entry over all **256** combos of its 8 flags (plus a
    512-combo sweep proving `is_blocking` is genuinely ignored), release over
    all **16** combos — 0 mismatches. Pinned per-frame in-engine by `test_36`.
- ✅ **The dead `_physics_process_jump` entry point removed.** `player.gd`
  carried the pre-`JumpHandler` jump function with **zero call sites**
  repo-wide (no `.gd` call, no `.tscn` call-method track) — the same class of
  "second entry point leftover" as the attack entry slice 2 removed from
  `fighter.gd` (plan §9 dead-code list, item 1). Its guard was a looser
  variant of `can_jump` (missing `not is_crouching` / `not is_landing` /
  `not is_being_thrown` / `not is_special_moving` / `jump_delay_timer <= 0`) —
  exactly the "each entry blocks half" drift the refactor is meant to kill.
  The plan said "reroute its guard", but for a zero-caller function a reroute
  is cosmetic churn in unreachable code; deletion removes the bool read site
  entirely, which is the only meaningful treatment. Its one side effect
  (`consume_button_input("jump")`) needs no compensation: `InputBuffer`
  expires unconsumed input after 30 frames (`_expire_old_inputs`).
- ✅ **No flags removed this slice.** As in slices 3/4, the work only changes
  what the control flow *reads*, not the flag count: the rerouted guards read
  the same flags via `FighterState`, and every flag the dead jump function
  read is still read by live code. The reproducible member-level
  `var x: bool` count across `Movement.gd` + `fighter.gd` + `player.gd`
  stays at **32** (slice 2's rule).

**Disclosed findings (found while porting, deliberately *not* fixed here)**

1. **The two block-stance guards are not unifiable without a behavior change.**
   Entry excludes `is_blocking` (blockstun re-sampling) while release includes
   it (stance held through stun). That asymmetry previously lived uncommented
   in one handler; it is now written down in `FighterState` and
   `BlockingHandler`, and `test_36` asserts the re-sampling path is alive
   (≥1 frame with `is_blocking` true *and* the entry guard true — forced
   deterministically by a scripted block, not left to the random seed, because
   a future "fix" that adds `is_blocking` to the entry guard would keep the
   pure equivalence comparison green).
2. **The stance-flag *writes* are still scattered** (entry/reset in
   `BlockingHandler`; reset writes in `Fighter.take_hit`'s block branch,
   `PushManager`, `ThrowHandler`). This slice consolidates the *guards*
   (one definition each); moving the writes would couple the hit/throw
   handlers to the stance handler — a Stage 4 (block/input convergence)
   concern, not a state-layer one.

**Slice 6 — the animation chain has one definition (landed)**

Slices 2–5 ported the *guards*; slice 6 takes the last big duplicated
read-site: the animation priority chain itself. Before this slice, "which
animation should play this frame" existed **twice**:

| Copy | What it did |
|---|---|
| `Player._compute_target_state()` | Intercepted eight segments (layground / knockfly / wakeup / hit / spmove / blocking / landing / airborne), then handed the rest to `super` |
| `AnimationManager.compute_target_state()` | Wrote **the same eight segments again** — in a *different order* (`is_air_hit_backjump` first, `is_hit` before `layground`) — then the tail (proximity block / attacking / dash / crouch / Walk) |

Every character scene (DAV / DEN / WOO) runs `player.gd`, so copy 2's head was
**unreachable in the shipped game**: the eight segments looked maintained but
could not take effect, and the fact that the two orders had drifted apart is
the proof nobody had been keeping them in sync. That is exactly the failure
mode Stage 2 exists to remove.

- ✅ **One chain, in the state layer.** `FighterState.animation_for(f,
  crouch_input, on_floor, anim_jump_dir)` is now the only definition. Its
  content is the **composite chain that actually executed** (Player's head +
  AnimationManager's tail), with each segment annotated with the
  `resolve()` state it corresponds to. Both copies are deleted:
  `Player._compute_target_state` is gone (call path is now
  `Movement._compute_target_state` → `AnimationManager` →
  `FighterState.animation_for`, one road), and `AnimationManager` keeps only
  what belongs to a *playback* layer — the `cr_down` transition side effect
  and the landing diagnostics.
- ✅ **Proven value-identical, not eyeballed.** `ci/verify_animation_chain.py`
  transcribes the old composite chain **including its unreachable branches**
  (unreachability is a conclusion of the proof, not an assumption of it) and
  the new one, then enumerates **18,874,368** combinations — 19 flag bits
  (including `crouch_input` / `on_floor`) × 6 `attack_type` values × 2
  `active_move` values × 3 `anim_jump_dir` values — with **0 mismatches**. The
  script also asserts the `is_air_hit_backjump` tail segment is genuinely
  reachable (81,408 hits), so "the order is right" is measured, not assumed.
  `test_40` pins it per-frame in the engine, `test_30`-style: the old
  composite chain is rewritten verbatim as a control group and compared every
  frame over a scripted phase (crouch / jump / land / hit) plus 600 frames of
  seeded random input (`seed=20260903`), with coverage assertions requiring
  ≥5 distinct animations.
- ✅ **The fourth attack-id list is gone.** Slice 2 consolidated three of the
  four copies and explicitly left `AnimationManager`'s inline literal list for
  later "because it is an animation-layer table". The animation layer now
  *lives* in `FighterState`, so that list reads `GROUND_ATTACK_IDS` /
  `AIR_ATTACK_IDS` / `THROW_ATTACK_TYPES` like everything else.
- ✅ **One provably-constant term dropped.** The tail's crouch branch tested
  `crouch_input and on_floor and not is_blocking`; the blocking segment
  returns earlier, so that last term is constant-true (confirmed by the
  enumeration).
- ✅ **No flags removed this slice.** As in slices 3–5, this changes what the
  control flow *reads*, not the flag count: every flag the deleted copies read
  is still read by the single chain. The reproducible member-level
  `var x: bool` count across `Movement.gd` + `fighter.gd` + `player.gd` stays
  at **32** (slice 2's rule). The two copies (~125 lines of branching between
  them) collapse into one ~64-line function.

**Disclosed findings (deliberately *not* fixed here)**

1. **Two landing diagnostics were dead and are now live.** `[LANDING_ANIMATION_PLAY]`
   and `[LANDING_BLOCKED_BY_SPMOVE]` sat inside copy 2's unreachable head, so
   they never printed. The unified version keeps the first one (it now really
   fires) and drops the second, because the spmove segment returns before
   landing in the effective order — i.e. "landing blocked by spmove" cannot
   happen in the chain that actually runs. This is log output only (`Debug` is
   off by default), disclosed rather than hidden.
2. **`animation_for()` is deliberately *not* `match resolve(f)`.** The state
   layer and the animation chain still have the two divergences disclosed in
   slice 1 (`BEING_THROWN` has no animation branch; airborne without
   `is_jumping` falls through to `Walk`). Driving animation from `resolve()`
   would change what is on screen, which ground rule 2 forbids. So the chain
   keeps the animation layer's factual order, annotated segment-by-segment
   with its `resolve()` state, and `test_26` keeps comparing the two with the
   divergences counted as explicit exemptions.

**Slice 7 — the first duplicate flag is deleted (landed)**

Slices 2–6 consolidated every *guard* and the animation chain into one definition
each, but the booleans themselves remained — duplicated by the state layer yet
still authoritative. Slice 7 starts deleting them, beginning with the cleanest
case: a flag pair that provably always holds the same value.

- ✅ **`is_wakeup_locked` deleted (32 → 31).** `is_wakeup` and
  `is_wakeup_locked` were a redundant pair: every write site set or cleared
  **both** in the same block — the two wakeup entries
  (`Player._on_animation_tree_finished`, `KnockflyHandler.reset_layground_with_health_check`)
  set both `true` together, and the two exits (`Player._physics_process`
  wakeup-timer end, `world.reset_players()`) clear both together. Verified by a
  read/write census over every `.gd`: exactly **4 write sites, all paired**,
  zero sites touching one without the other — so they can never diverge at
  runtime, and deleting one (pointing its readers at the other) is provably
  behavior-preserving. Readers rerouted to `is_wakeup`: `FighterState.resolve()`
  (WAKEUP), `FighterState.animation_for()` (`"wakeup"`),
  `FighterState.check_invariants()` (wakeup-lock invariant),
  `scripts/ui/FrameBar.gd` (frame-bar wakeup phase), and the `test_40` legacy
  control group. `ci/verify_animation_chain.py` (18,874,368 combinations) was
  re-pointed at `is_wakeup` and still reports **0 mismatches**.
- ✅ **No behavior change.** This is a pure duplicate removal; the authoritative
  wakeup duration (`wakeup_timer`) and every other read/write site are untouched.
  The wakeup paths are already covered by `test_25` (invariants), `test_26`,
  `test_34` (input-lock) and `test_40` (animation chain).
- ✅ Boolean state flags in the three core scripts: **32 → 31** (slice 2's rule).

**Disclosed finding (deliberately *not* fixed here)**

- **`is_wakeup` itself folded into `wakeup_timer > 0` — done in slice 8.** The two
  wakeup entries always seed `wakeup_timer > 0` alongside `is_wakeup = true`, and
  the exit clears both on the frame the timer crosses zero — so the flag was
  already fully derivable from the timer **except** `world.reset_players()`
  cleared `is_wakeup` while leaving `wakeup_timer` stale. Slice 8 deletes the
  flag and zeroes the timer in `reset_players()` (harmless: the stale timer only
  ever decremented as no-ops, because its side effects sat behind
  `and is_wakeup`).

**Slice 8 — the first flag folds into its own timer (landed 2026-09-04)**

Slice 7 deleted a flag that *duplicated another flag*. Slice 8 is the next kind of
deletion, and the one the "Next slices" table below is really about: a flag that
duplicates a **frame counter**, so the flag disappears and the state becomes a
property of the timer. `is_wakeup` was the cleanest case — and it is exactly the
case slice 7 had already written down as "next".

- ✅ **`is_wakeup` deleted (31 → 30); WAKEUP is now `wakeup_timer > 0`.**
  The two entry sites (`Player._on_animation_tree_finished` closing the
  `layground` animation, and `KnockflyHandler.reset_layground_with_health_check`)
  both did `is_wakeup = true` **and** seeded `wakeup_timer` in the same block;
  the only exit (`Player._physics_process`) decrements the timer and clears the
  flag on the frame it crosses zero. So the two could never disagree on any
  frame — which is precisely what the old `check_invariants()` rule ("wakeup
  implies a running timer") asserted every frame without ever firing.
- ✅ **One definition: `FighterState.is_wakeup_active(f)`.** All five read
  sites inside the state layer route through it — `resolve()` (WAKEUP),
  `can_start_ground_attack()`, `can_start_air_attack()`, `is_input_locked()`
  and `animation_for()`'s `"wakeup"` segment — plus the two readers outside it
  (`AttackExecutor`'s blocked-reason dump, `FrameBar`'s frame-bar phase).
- ✅ **The one compensation: `world.reset_players()` now zeroes
  `wakeup_timer`, not the flag.** It used to clear `is_wakeup` and leave a stale
  timer counting down. That stale countdown was provably a no-op — its only
  effect sat behind `and is_wakeup`, which is `false` after a reset — so
  zeroing the timer too costs zero frames, while *not* doing it would make a
  freshly reset fighter look like it was still getting up. `test_45` pins this
  directly (inject a timer, reset, assert `0`, then run 60 frames and assert the
  fighter never re-enters wakeup).
- ✅ **The invariant is now structural, not checked.** The "wakeup lock without
  a running timer" rule was removed from `check_invariants()`: after the fold
  that combination cannot be written. Same ending as slice 2's orphan-attack
  rule — one fewer thing to test because one more thing is unrepresentable.
- ✅ Boolean state flags in the three core scripts: **31 → 30** (slice 2's
  counting rule).

**Proof, and how it was checked in-sandbox**

The engine half is `test_45` (new): it forces the real
`take_hit(force_knockfly = true)` path (`knockfly → layground → wakeup`, the same
entry `test_18` / `test_34` use), asserts the flag is gone, then checks every
frame of the wakeup that the state layer reports WAKEUP, input is locked, ground
attacks are refused and `animation_for()` returns `"wakeup"`; that
`wakeup_timer` steps by exactly −1 per physics frame; that the state lasts
exactly as many frames as it was seeded; and that the release frame drops all of
it (with `check_invariants()` clean).

The sandbox half is `ci/verify_wakeup_fold.py` (new, ~1 s):

| Part | What it establishes |
|---|---|
| Static census | No `.gd` outside comments/strings still touches `is_wakeup`; `wakeup_timer` has exactly 2 seed sites (`player.gd`, `KnockflyHandler.gd`), 1 decrement site, 1 reset-zero site; every seed is positive (all three characters' `wakeup` animations are 0.5 s → 60 frames, read straight out of the `.tscn`; the fallbacks are 60 / 120) |
| Lifecycle equivalence | The old model (flag + timer) and the new one (timer only) are transcribed into two small state machines and compared frame by frame over **2,940 sequences** — seed × reset timing × re-entry after reset × hitstop freeze — with **0 divergences**, on both the derived wakeup state *and* whether the countdown's side effects fire |
| Self-test | Two deliberately broken new models (a `reset` that forgets to zero the timer; a countdown that releases a frame early) must each be caught — so a vacuous green is itself a failure |

That census is also why `KnockflyAnimationDebugger`'s local variable is now
called `wakeup_active` instead of `is_wakeup`: "no live code mentions this
identifier" is only worth checking if the check stays strict.

Run it with `python3 ci/verify_wakeup_fold.py`.

**Disclosed finding (deliberately *not* fixed here)**

- **`is_landing` is the same shape of fold, but not the same size.** Slice 8
  worked because wakeup has two entry sites, one exit, and no reader that needs
  the flag to outlive the timer reaching zero. `is_landing` additionally only
  has *one* direction pinned today (`test_25` asserts `is_landing →
  landing_lock_frames > 0`, not the converse), so folding it needs its reset
  sites audited the way `wakeup_timer` just was. That is its own slice.

**Next slices**: the tail of Stage 2 is still *deleting* the duplicate flags and
*folding* each family into a state field (plan DoD: flag count < 10 across the
three core scripts). The surviving flags, grouped by how they should die:

| Family | Flags (member-level `var x: bool`) | Fold target |
|---|---|---|
| Block stance | `is_holding_back`, `is_crouch_blocking`, `is_proximity_blocking` | a `block_stance` sub-field / `PROXIMITY_BLOCK` state |
| ~~Air-hit backjump~~ | ~~`is_air_hit_backjump`~~ | ✅ **simulation-core slice 2** — `air_hit_backjump_timer > 0`; the timer is zeroed when the reset ends |
| ~~Landing~~ | ~~`is_landing`~~ | ✅ **simulation-core slice 2** — `landing_lock_frames > 0` |
| ~~Wakeup~~ | ~~`is_wakeup`~~ | ✅ **done in slice 8** — `wakeup_timer > 0` via `FighterState.is_wakeup_active()`, with `reset_players()` zeroing the timer |
| ~~Hit / block reaction~~ | ~~`is_hit`, `is_blocking`~~ | ✅ **simulation-core slice 2** — hitstun / hitstop-wait / air-reset, and `blockstun_frames > 0` |
| Knockdown / knockfly | `is_layground`, `is_knockfly` | stored `State` (`KNOCKDOWN`/`KO`, `KNOCKFLY`) |
| Movement | `is_dashing`, `is_backdashing`, `is_jumping`, `is_crouching` | stored `State` (`DASH`/`BACKDASH`/`JUMP`/`CROUCH`) |
| Attack | `is_attacking`, `is_air_attacking`, `is_special_moving`, `has_air_attacked` | stored `State` (`ATTACK`/`AIR_ATTACK`/`SPECIAL_MOVE`) + a `has_air_attacked` field |
| Throw | `is_being_thrown`, `just_thrown` | stored `State` (`BEING_THROWN`) + transient `just_thrown` |
| Physical / derived (stay as members) | `is_opponent_proximity`, `was_in_air`, `was_crouching_last_frame`, `was_hit_while_crouching`, `just_jumped`, `is_immune_to_floor_snap`, `landing_facing_lock`, `is_facing_locked`, `is_knockfly_animation_finished`, `waiting_for_hit_stop_end`, `_landing_checkpoint_executed` | not state flags (physical detection / per-frame caches / facing locks) |

The two disclosed state/animation divergences are the behavior-changing part and
still need their own slice.

### Stage 3 — Consolidate frame data 🔄 (slice 1 landed 2026-09-02)

**Completed in this slice — source routing before data migration:**

- ✅ DEN `fireball` no longer embeds a second partial `SpecialMoveData` in
  `characters/DEN.tscn`; its `smd_fireball` export now references
  `data/specials/den_fireball.tres` directly.
- ✅ The external resource preserves the values that were actually effective in
  the scene (damage `8.0`, knockback `30.0`, hitstun/blockstun `18/10`,
  `duration_frames=0`, projectile behavior, and `FireballCallPlayer`). This is
  a routing-only change; no gameplay behavior is intentionally changed.
- ✅ `ci/check_special_move_sources.py` reports the selected source for every
  scene-configured special and fails if an externalized export points at a
  different fallback. `test_41_den_fireball_resource_source.gd` checks the
  loaded runtime resource and its frame-data values.
- ✅ `docs/systems/FRAME_DATA_TABLE.md` now records the completed slice and the
  remaining embedded-source count instead of implying that every fallback is
  active.

**Still pending — this is the next work, not Stage 2:**

1. Compare and reconcile the remaining effective scene values before changing
   them: DAV `powerkk`, `dpL/M/H`, `fireballL/M/H`, `100p`; DEN `spnk`/`hdk`;
   and WOO `214K`/`623K` still have embedded resources (the routing check lists
   all of them).
2. Add the shared `FrameData` resource shape for startup/active/recovery,
   damage/stun/knockback, movement, projectiles, and multi-hit phases; then
   migrate one character/move at a time. `duration_frames=0` must continue to
   mean “use the animation length” until an equivalent explicit duration is
   verified.
3. Move active hitbox windows out of AnimationPlayer tracks only after a
   frame-test comparison exists; animation remains visual until that slice is
   proven.
4. Add per-move frame tests, including the four `100p` phases, and decide
   whether WOO ships or stays explicitly WIP.
5. Only after those tests are green, generate `FRAME_DATA_TABLE.md` from the
   authoritative resources and remove the obsolete `data/attacks/*.tres` files.

The known corrupt entries (DEN `spnk`, DAV `dpM`/`dpH` zero-length animations)
are deliberately **not** “fixed” in this slice: fixing their timing may change
behavior and requires its own measured slice.

### Stage 4 — Converge input handling 🔄 (收攏 #1 已落地)

Collapse `InputManager` and `PlayerController` into a single `ActionMapper` with
one buffering policy, then add motion-input tests (QCF, DP, throw windows) and an
AI-symmetry test.

**收攏 #1（已落地, 2026-08-30）: AI 取消窗口恢復**
Stage 2 切片 2 披露的 finding #3 —— `check_cancel(input_data.attack_type, ...)`
對 CPU 永遠是 "none"（AI 的 `_neutral_input()` / `_compute_ai_input()` 完全
沒帶 `attack_type` 鍵），導致命中確認取消（hit-confirm cancel）對 AI 失效。
修法：把 `PlayerController.get_input_data()` 內聯的 17 行優先級鏈抽成
`static func resolve_attack_type(d)`，`Player.get_input()` 在 AI merge 之後
補上正確的 `attack_type` 與 `character_id`（65,536 種按鍵 × 角色組合與
舊鏈值等價，Python 暴力窮舉）。人類路徑也改用同一份 helper，行為一幀不變。
新增 `test_32` 釘住「AI 與人類兩條路徑的 input 字典都帶 `attack_type` 且值正確」。
**未動**: `InputManager` 與 `PlayerController` 的拆分、`MoveSet._handle_input`
的 150 行 if 鏈、方向指令宏的輸入合成 —— 等後續切片。

### Stage 5 — Cleanup ⏳

Remove the `backup(for reference only do not change)/` tree, stale diagnosis
cards, a 284 KB stray `.patch`, the unused `godot_state_charts` plugin, and
duplicated AI scripts. Split the oversized character `.tscn` files. Consolidate
the 70 markdown files under `docs/`.

---

## Testing

The safety net is a headless frame-test harness: each case spawns its own world,
feeds synthetic input, and asserts on exact physics-frame counts.

```bash
# Run all frame tests (requires Godot 4.7.2 on PATH, or set GODOT_BIN)
bash tests/frame_tests/run_frame_tests.sh

# Static parse of every GDScript file
pip install "gdtoolkit==4.*"
find scripts ai tests characters data -name '*.gd' | sort | xargs gdparse
```

**CI is active.** [`.github/workflows/frame-tests.yml`](.github/workflows/frame-tests.yml)
runs on every push and pull request, in two jobs:

| Job | What it runs |
|---|---|
| `static-check` | `gdparse` over every `.gd`, plus `ci/check_signatures.py` and `ci/check_special_move_sources.py` — override signatures and Stage 3 scene/fallback routing are checked before the engine job |
| `frame-tests` | The full harness on real Godot 4.7.2 headless, in `barichello/godot-ci:4.7.2` |

This is what makes the agent-sandbox limitation below stop mattering: the
physics-frame assertions now get verified by the engine on every push, not by
hand.

**When writing new cases**, read [`tests/frame_tests/README.md`](tests/frame_tests/README.md) first.
The rules that bite hardest:

- `await` every coroutine helper — a missing `await` produces a silent false pass.
- Lambdas may only capture locals (`var me = p1`, then pass `me`).
- Measure in physics frames, never seconds. 1 logical frame = 2 physics frames.
- Leave generous wait windows around hits — hitstop slows physics-frame advance by 50×.

Frame tests currently cover 44 cases (`test_01`–`test_32`, `test_34`–`test_45`); the redundant dash-smoke `test_33` was removed because that feature is already stable. `test_42`–`test_44` cover the gameplay work that landed between the Stage 2 slices (`test_42` dash/backdash commitment, `test_43` the WOO fireball path, `test_44` the global air-reset / flip-out rules). `test_37`–`test_39` cover the hitstop rework (animation freeze instead of `Engine.time_scale`, no double-trigger on long hitstop, attacker pose frozen on the connecting frame). Stage 1 contributed
the landing, PushManager stun-lock and conversion-boundary families (`test_21`
combo-window frame counting, `test_22` the three conversion boundaries including
the "families must not be swapped" guard, `test_23` AI decision/commitment tick
semantics, `test_24` the 36-tick double-tap window). Stage 2 adds:

- **`test_25`** — 600 frames of seeded random input (`seed=20260827`, so a
  failure is reproducible). Every frame it asserts the resolver is a pure
  function, returns a defined state, and that the structural invariants hold
  (dash/backdash mutually exclusive; `is_landing` always accompanied by lock
  frames; since slice 2, `is_attacking` always accompanied by a legal
  `attack_type`). The former wakeup rule was **removed** in slice 8: with
  `is_wakeup` gone, WAKEUP *is* `wakeup_timer > 0`, so the rule became a
  tautology rather than something worth asserting every frame.
  It also prints the observed state distribution and requires ≥4 distinct
  states — otherwise "standing still" would pass it trivially.
- **`test_26`** — frame-by-frame comparison of the state layer against the
  animation layer, so the two priority chains cannot silently drift.
- **`test_27`** / **`test_28`** — landing behavior regressions: cross-up facing
  must not flip until the landing animation finishes, and landing while holding
  an action must skip the landing lock entirely (zero stun).
- **`test_29`** (slice 2) — the attack state must be *paired*. Part 1 reproduces
  the removed legacy entry point's exact window: jump, land with no input, then
  put `st_mp` in the buffer on the very next physics frame (it is seeded
  directly into `InputBuffer` because a child node's `_physics_process` runs
  after its parent's, so a same-frame keypress would land one frame late and
  miss the window). It asserts no orphan attack appears and that the press still
  produces the attack — removing the second entry point must not eat input.
  Part 2 runs 600 frames of seeded random input (`seed=20260829`) asserting
  `check_invariants()` is clean every frame, and prints the attack distribution
  (≥3 distinct attacks required, so a green run cannot mean "never attacked").
- **`test_30`** (slice 2) — the consolidated attack gates must stay
  **value-identical** to the flag expressions they replaced. The legacy
  expressions are rewritten verbatim in the test as a control group and compared
  every frame against `FighterState.can_start_ground_attack()` /
  `can_start_air_attack()` / `is_throw_in_progress()`; it also requires the
  ground and air gates to be true at least once, so "both always false" cannot
  pass. The control group must *not* be refactored to call `FighterState` —
  that would make the test compare itself against itself.
- **`test_31`** (slice 3) — the consolidated movement gates (`can_walk` /
  `can_dash` / `can_jump`) must stay **value-identical** to the flag expressions
  they replaced. Same `test_30` pattern: 600 frames of seeded random input
  (`seed=20260831`), the legacy expressions are rewritten verbatim as a control
  group and compared every frame against `FighterState.can_walk` /
  `can_dash` / `can_jump`. The control group is exhaustive-verified in Python
  (262,144 combinations of 17 relevant flags × 2 jump_pressed values, 0
  mismatches) **and** pinned per-frame in-engine by `test_31`. All three
  predicates must be true at least once, so "all always false" cannot pass.
- **`test_32`** (Stage 4 parity fix) — the AI input path must now produce
  `attack_type` in the same shape as the human path (the key used to be
  missing for AI, breaking hit-confirm cancels on CPU fighters — the
  finding #3 disclosed in slice 2). The test sets `p1.is_ai_controlled = true`
  / `p2.is_ai_controlled = false`, runs 600 frames of random button presses
  on both, asserts every frame that (a) `p1.get_input().has("attack_type")` and
  `p2.get_input().has("attack_type")` are both true, and (b) the value of
  `attack_type` matches `PlayerController.resolve_attack_type(input_data)` for
  both paths. The same attack_type is observed on both paths ≥ 3 times, and
  the AI path's `attack_type` is non-`"none"` at least once — otherwise the
  test would silently pass on inputs that never trigger an attack.
- **`test_34`** (slice 4; coverage phase added in slice 6) — the consolidated **hit-reaction** guards
  (`is_input_locked` / `is_combo_stunned` / `can_initiate_throw` /
  `can_be_thrown`) must stay **value-identical** to the flag expressions they
  replaced. Same `test_30`/`test_31` pattern: 600 frames of seeded random input
  (`seed=20260901`, both fighters genuinely getting hit / blocking / knockflying
  / knocked down / waking), the legacy expressions rewritten verbatim as a
  control group and compared every frame against `FighterState`. The control
  group is exhaustive-verified in Python (384 / 64 / 192 / 4 flag combinations
  per predicate, 0 mismatches). Coverage assertions require each guard's true
  and false sides to actually occur, so "all always the same" cannot pass.
  Slice 6 added a deterministic phase 1 in front of the random run: the
  `can_be_thrown = false` side needs a knockfly, and 600 frames of random
  input did not reliably produce one in CI (the case was failing on the
  *coverage* assertion, never on equivalence). Phase 1 now forces it via
  `take_hit(..., force_knockfly = true)` — the same entry point `test_18`
  uses — so the sample is guaranteed, exactly like `test_36`'s scripted
  blockstun phase.
- **`test_35`** (slice 4, the disclosed behavior fix) — a crouching AI must not
  backdash. It forces the AI's committed input to `backdash` (with the crouch
  flag driven through the AI input dict, since `is_crouching` for an AI comes
  from there, not the human InputMap) and asserts `is_backdashing` never fires
  while crouching but **does** fire while standing. Before the fix the loose
  `_ai_backdash_can_dash` guard (missing `not is_crouching`) fired the backdash
  in phase A; the standing control case proves the injection works and the
  guard isn't just always-false.
- **`test_36`** (slice 5) — the consolidated **block-stance** guards
  (`can_enter_block_stance` / `can_release_block_stance`) must stay
  **value-identical** to the flag expressions they replaced. Same
  `test_30`/`test_31`/`test_34` pattern: phase 1 deterministically forces P2
  into blockstun (P2 holds back, P1 `st_mp` hits — the test_06 layout) so the
  blockstun re-sampling path (`is_blocking` true while the entry guard is also
  true) is guaranteed to be observed; phase 2 runs 600 frames of seeded random
  input (`seed=20260902`) with the legacy expressions rewritten verbatim as a
  control group, compared every frame against `FighterState`. The control
  group is exhaustive-verified in Python (256 / 16 combos, plus a 512-combo
  `is_blocking` sensitivity sweep, 0 mismatches). Coverage assertions require
  each guard's true and false sides to occur, and ≥1 re-sampling frame — the
  re-sampling assertion is what a future "fix" adding `is_blocking` to the
  entry guard would fail while the pure equivalence check would still pass.

- **`test_40`** (slice 6) — the unified **animation chain**
  (`FighterState.animation_for`) must stay **value-identical** to the two
  copies it replaced. Same `test_30`/`test_31`/`test_34`/`test_36` pattern:
  the old composite chain (Player's head + AnimationManager's tail) is
  rewritten verbatim as a control group and compared every frame, first over
  a scripted phase (crouch → jump → land → connect a hit, so the high-priority
  segments are guaranteed to be sampled) and then over 600 frames of seeded
  random input (`seed=20260903`). Coverage assertions require ≥5 distinct
  animations including `Walk` and a `Jump_*`, so "everything is Walk" cannot
  pass green. The exhaustive half of the proof lives in
  `ci/verify_animation_chain.py` (18,874,368 combinations, 0 mismatches).
- **`test_41`** (Stage 3 slice 1) — DEN's `smd_fireball` must resolve through
  `data/specials/den_fireball.tres`, not a scene-local copy, while preserving
  its effective 8.0 damage / 30.0 knockback / 18-and-10 stun values,
  `duration_frames=0`, projectile flag, and sound node. The static
  `ci/check_special_move_sources.py` check covers all DAV/DEN/WOO mappings and
  reports the 12 embedded SpecialMoveData resources that remain for later
  slices.

- **`test_45`** (Stage 2 slice 8) — WAKEUP's only authority is `wakeup_timer`,
  not a flag. Phase 0 asserts `is_wakeup` is gone from the player entirely, so
  nobody can quietly re-add it through a scene override. Phase 1 forces the real
  `take_hit(force_knockfly = true)` path — `knockfly → layground → wakeup`, the
  same entry `test_18` / `test_34` use — because random input does not reliably
  produce a knockdown. Phase 2 checks every frame of the wakeup that
  `FighterState.is_wakeup_active()` is true, the resolver returns `WAKEUP`,
  input is locked, ground attacks are refused and `animation_for()` returns
  `"wakeup"`; that `wakeup_timer` steps by exactly −1 per physics frame; that
  the state lasts exactly as many frames as it was seeded; and that the release
  frame drops all of it (with `check_invariants()` clean). Phase 3 pins the
  slice's one compensation: inject a timer to simulate a reset mid-wakeup, call
  `world.reset_players()`, assert `wakeup_timer == 0`, then run 60 frames and
  assert the fighter never re-enters wakeup (a stale timer would).

### Known flakiness (honest disclosure)

- **`test_17_ai_toggle_drives_player` can be flaky, and it is not the
  harness's fault.** It asserts on an AI *decision*: the AI must produce
  non-neutral input at round-start distance. The AI spec
  (`ai/specs/ai_behavior.gd`) rolls `randf()` **without seeding**, so the
  decisions differ run to run. `test_17` now polls for up to 120 physics
  frames, which reduces the flake but still depends on a live decision.
  `test_23` no longer asserts on decision content: it checks that the
  cooldown drops by 1, reseeds after it hits 0, and that a direct
  `_commit_action("walk_forward", 0.3)` converts to physics frames. A red
  `test_17` run should not be misread as a regression until that case is
  made deterministic.

### Not yet covered (honest disclosure)

- Motion-input macros (Stage 4)
- Full air-attack / throw / knockfly flows (Stages 2–4)
- Corner-pushing and other extreme coordinate cases (after Stage 3)
- The two disclosed state/animation divergences above are *documented and
  skipped*, not fixed — they are behavior changes, so they belong to a later
  Stage 2 slice

### Why the agent sandbox cannot run the engine (and what it does instead)

Verified in-sandbox while landing the Stage 1 closing slice (PR #19) — recorded so
nobody re-litigates it, and so PR descriptions honestly say *how* they were checked.
A Linux agent sandbox cannot substitute for the harness; **only real CI (or your
machine) can**:

| Gate | Measured fact |
|---|---|
| Binary download | The sandbox egress allowlist permits `github.com` / `api.github.com` / `codeload` / PyPI / npm — nothing that serves the engine. Release-asset CDNs, `godotengine.org`, `downloads.tuxfamily.org`, Docker registries and apt mirrors all die mid-TLS (`SSL_ERROR_SYSCALL`). No PyPI/npm package ships a Godot binary either |
| Windows `.exe` | The sandbox is Linux x86_64 without Wine → an uploaded `Godot.exe` would *arrive* (repo files flow over the permitted git hosts) but could never *execute* |
| Linux build, committed to the repo | Deliverable inside GitHub's 100 MB per-file limit **only as the zip** (~60 MB; the ~150 MB binary does not qualify). It still will not start: `godot --headless` hard-links `libXcursor`, `libXinerama`, `libXi`, `libGL`, `libxkbcommon` (+ `libdrm`/`libgbm`/`libharfbuzz`), which this container lacks with no reachable package source to install them |
| Source build | No X11/Wayland dev headers, no `pkg-config`, apt sources dead |

**What automated review can honestly claim in-sandbox**: `gdtoolkit`
`gdparse`/`gdlint`, `ci/check_signatures.py`, and exhaustive *logic simulations*
in Python — float64-identical conversion checks (Python doubles ≡ Godot floats,
used in PR #19 to prove every routed seed reproduces the old tick counts), and
in Stage 2 a brute-force of the state resolver against both animation chains
across 55k+ flag combinations, which is what surfaced the two divergences
disclosed above, and in slice 6 `ci/verify_animation_chain.py` — 18,874,368
combinations proving the unified animation chain equals the two copies it
replaced (run it with `python3 ci/verify_animation_chain.py`; ~7 s — it is a
standalone proof artifact, not a CI gate, because the sandbox's GitHub App
cannot edit workflow files), and in slice 8 `ci/verify_wakeup_fold.py`
(`python3 ci/verify_wakeup_fold.py`) — a static write-site census plus a
2,940-sequence lifecycle equivalence proof, with a self-test that fails the run
if two deliberately broken variants are *not* caught. **What only the engine can
claim**: the physics-frame assertions themselves.

Since the workflow was activated that gap is closed automatically — every push
runs the full harness on real Godot 4.7.2, so the sandbox's inability no longer
gates correctness.

---

## Project layout

```
scripts/core/        Player, Fighter, Movement, FighterState, World, PushManager, TimerManager
scripts/handlers/    Per-concern handlers (timers, landing, dash, jump, gravity, animation…)
scripts/combat/      Move sets, attack execution, cancel windows, hit response, throws
scripts/input/       InputManager, PlayerController, InputBuffer
ai/                  Behavior tree, decision layers, combo system, threat assessment
characters/          DAV / DEN / WOO scenes
tests/frame_tests/   Deterministic frame-accurate test harness and cases
docs/                Design and system documentation
plan_game.md         The full six-stage refactor plan
```

---

## Known limitations

- **Hitstop no longer uses `Engine.time_scale`.** It now freezes the fighters' animation and action layers directly (`HitStopController`), so effects keep playing at normal speed; `test_37`–`test_39` pin the freeze, the attacker's frozen pose, and the "one swing hits once" rule on long hitstop values. The historical exposure — gameplay timers stretching with a scaled `delta` — is gone twice over, since Stage 1 also moved every gameplay timer to physics-tick counting.
- **The state layer drives attacks, movement, hit reactions, blocking and the
  animation chain — but the booleans themselves still exist.** Since slice 2
  the attack gates, since slice 3 the Walk/Dash/Jump gates, since slice 4 the
  hit-reaction gates ("is input swallowed", "is the target still
  combo-stunned", "can a throw start / land"), since slice 5 the block-stance
  entry/release gates, and since slice 6 the animation priority chain itself
  ("which animation plays this frame") all live in `FighterState`, and the
  orphan-attack state is structurally impossible. Slice 7 deleted the first
  duplicate flag (`is_wakeup_locked` ≡ `is_wakeup`, 32 → 31) and slice 8 folded
  the first flag into its own frame counter (`is_wakeup` ≡ `wakeup_timer > 0`,
  31 → 30) — the pattern the rest of the tail follows. What remains for
  the tail of Stage 2 is *deleting* the rest of the now-duplicated boolean
  flags: the guards and the chain read them through one definition each, so the
  read sites are finally few enough to retire a flag family at a time (the
  fold order is tabulated under "Next slices"). Until then the illegal flag
  combinations remain *detectable* (and are detected by `test_25`) rather than
  *unrepresentable*.
- **AI crouch-backdash** ✅ (fixed in Stage 2 slice 4) — the AI's direct
  backdash branch used a looser guard missing `not is_crouching`; both AI dash
  branches and the human double-tap path now share `FighterState.can_dash`
  (pinned by `test_35`).
- **Two state/animation divergences are known and unfixed** — `is_being_thrown`
  has no animation branch, and being airborne without `is_jumping` falls through
  to the walk animation. This is also why `animation_for()` is a documented
  mirror of `resolve()`'s priority rather than a `match` on it: driving
  animation from the state enum would change what is on screen. Documented in `FighterState.gd`, skipped-with-counting
  in `test_26`; fixing them changes behavior, so they wait for their own slice.
- **Some flag overlaps are still reachable** — e.g. `hitstun_frames` and
  `blockstun_frames` can both be non-zero (getting hit during blockstun).
  `FighterState.known_illegal_overlaps()` enumerates these as a Stage 2 to-do
  list rather than pretending they are already impossible.
- **`current_damage` is effectively write-only** — every read overwrites it in
  the same expression, so the field only looks like a source of truth. It goes
  away with Stage 3's frame-data consolidation.
- **Hit-confirm cancels** ✅ (fixed in Stage 4 收攏 #1) — `check_cancel()` reads
  `input_data.attack_type`, which `PlayerController` now shares with the AI path
  via `PlayerController.resolve_attack_type()` (see Stage 2 切片 3 / Stage 4 收攏 #1).
- **`get_input()` runs 3–4× per physics frame**, and for AI-controlled fighters
  each call re-queries `get_ai_input()`. Harmless for the buffered human path,
  unverified for the AI path. Stage 4.
- **WOO is incomplete** and its future is a Stage 3 decision.
- **Some frame data is wrong** — see the "known data issues" section of `FRAME_DATA_TABLE.md`.

### Frame-test reliability fixes (2026-08-31)

- AI input parity now keeps `attack_type` / `character_id` present on locked input, resolves character-specific specials only after injecting the character ID, and tests the AI path through an `AIBehavior` stub instead of the human-only `InputMap` path.
- Dynamically spawned players no longer lose AI dash/backdash requests when Godot leaves the scene root `owner` unset; `Movement` safely falls back to the `Player` instance itself. This restores the standing backdash control case while `FighterState.can_dash` continues to block crouching backdash.
- The ground-attack frame test waits for both gameplay state and the asynchronous AnimationTree transition before measuring recovery, avoiding a version-dependent one-frame sampling race.
- The redundant `test_33_dash_smoke_one_shot` case was removed; the suite now contains 40 cases, including Stage 3 `test_41_den_fireball_resource_source`.
- Stage 3 source routing now has a CI guard: DEN `fireball` uses the external resource that preserves the former scene-effective values; the remaining embedded special resources are intentionally listed as next slices rather than silently treated as fallbacks.

### Frame-test reliability fixes (2026-09-04)

- **`main` was red and is green again.** Since PR #61 the `frame-tests` job failed
  on `test_30`'s *coverage* assertion — "the air-attack gate must be true at least
  once" — never on the equivalence comparison. The air gate needs
  "airborne + `is_jumping` + not `has_air_attacked`", and after dash commitment
  (PR #57) and the air-reset work (PR #59/#61), seeded random input now almost
  always holds an attack button on the very frame the fighter leaves the ground,
  so `has_air_attacked` flips true immediately. Fixed the way `test_34` and
  `test_36` fixed theirs: a deterministic phase 0 presses **only** the jump
  buttons (no attack buttons) and samples every frame of the hop. The assertion
  was not weakened. `main` is 44/44 green again.
- **The sampling code now lives in `_sample()`** so the legacy control-group
  expressions exist exactly once — copying them per phase would recreate the
  "two copies of one definition" bug inside the test that is supposed to catch it.
- **`test_45`** (Stage 2 slice 8) and **`ci/verify_wakeup_fold.py`** join the
  safety net; see the Stage 2 slice 8 section above.

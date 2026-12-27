# Frame Tests（Stage 0/1 安全網）

確定性物理幀測試框架。格鬥遊戲的邏輯建立在固定 120 FPS 物理 tick 上，
本框架用「腳本化輸入 → 斷言物理幀狀態/位置/血量」的方式鎖定遊戲行為，
是後續 Stage 1（統一時間域）、Stage 2（狀態機重構）的安全網。

## 執行

```bash
# 需要 Godot 4.7.x CLI（在 PATH 或用 GODOT_BIN 指定）
bash tests/frame_tests/run_frame_tests.sh              # fast tier（CI 預設，14 用例）
bash tests/frame_tests/run_frame_tests.sh --tier=full  # 全套（78 用例）
FRAME_TEST_TIER=full bash tests/frame_tests/run_frame_tests.sh
bash tests/frame_tests/run_frame_tests.sh --case=test_48
# 直接跑 runner 唔加 --tier 預設 full:
godot --headless --fixed-fps 120 --path . -s res://tests/frame_tests/run_tests.gd -- --tier=fast
```

分層（F3）：fast = 5 條 golden trace（48/59/73/74/75）+ 核心行為
（01/05/06/46/63/64/67）+ AI 縮減（58 snapshot、77 異常規則合成測試）；
full = `run_tests.gd` CASES 全部，含 AI 長跑 gate（79）。CI 既有
frame-tests job 經 `run_frame_tests.sh` 跑 fast，唔使改 workflow；
合併前或改核心邏輯時本地跑 full。

退出碼: `0` = 全部通過，`1` = 有失敗，`2` = 載入/環境錯誤。

## 現有用例

| 用例 | 驗證內容 |
|---|---|
| test_01_world_spawn | 雙玩家生成、血量 100、面向、初始動畫 Walk |
| test_02_walk_movement | 走速 360 px/s（24 物理幀 = 72px）、按住不觸發 dash、放開即停 |
| test_03_jump_and_landing | 跳躍離地、apex、landing 狀態進出、is_jumping 清除 |
| test_04_ground_attack_frames | st_mp 啟動/動畫狀態/48 物理幀內結束、攻擊不誤傷 500px 外的 P2 |
| test_05_hit_damage_hitstun | st_mp 命中: 傷害 6.0、hitstun 48 物理幀、無 knockfly、恢復 |
| test_06_block_no_damage | 後退格擋: blockstun 32 物理幀、不扣血、恢復 |
| test_07_fireball_spawn | fireballM 在動畫 Call Method 時間點生成、spmove 狀態恢復 |
| test_08_frame_counter_determinism | FrameCounter 60 物理幀精確推進、邏輯幀換算 |
| test_09_debug_logger_default_off | Debug logger 預設關閉（Stage 0 新不變式） |
| test_10_hitstun_decrement | hitstop 期間凍結、之後 48 次逐幀遞減至 0 |
| test_11_landing_lock_frames | 無輸入著地狀態精確持續 26 物理幀 |
| test_12_dash_frames | 雙擊前衝精確持續 42 物理幀 |
| test_13_combo_requires_active_stun | 非 hitstun 內的下一次命中不可延續 combo counter |
| test_14_dash_window_expires | double-tap dash window 36 物理幀後必須清除 |
| test_15_vfx_preloader_character_vfx | 遊戲載入時預載/預熱 hit、block、spawnfire、火球 VFX |
| test_16_landing_lock_is_frame_based | `seconds_to_lock_frames` 公式 + landing 每幀 -1 |
| test_17_ai_toggle_drives_player | AI 開關能驅動角色 |
| test_18_stun_lock_is_frame_based | knockfly 0.4s→49 幀、每物理幀 -1 |
| test_19_hit_lock_freezes_in_hitstop | `hit_lock_frames` 與 hitstun 對齊，hitstop 期間凍結 |
| test_20_block_lock_is_frame_based | `block_lock_frames` 與 blockstun 對齊，hitstop 期間凍結 |
| test_21_combo_window_is_frame_based | `combo_reset_frames` 種子 73 幀、每幀恰 -1、歸零當幀 reset_combo |
| test_22_time_conversion_boundaries | 三個轉換邊界（lock 式 floor+1 / 種子式 round / 邏輯×2）釘死，兩族不可互換 |
| test_23_ai_decision_timers_in_frames | AI `decision_cooldown_frames`/`commitment_frames` 為 int 幀，冷卻路徑每呼 -1、歸零後重種 |
| test_24_double_tap_window_frames | 雙擊窗口恰 36 個物理 tick，歸零同幀清除 `last_input_dir` |
| test_25_state_machine_invariants | 固定種子隨機輸入 600 幀：解析器為純函數、狀態已定義、結構性互斥不變式成立；並要求覆蓋 >=4 種狀態 |
| test_26_state_matches_animation_chain | 狀態層 vs 動畫層逐幀對齊（兩處已知分岔以明確條件跳過並計數） |
| test_27_crossup_facing_after_landing | cross-up 前跳越過對手：空中與 landing 鎖期間都不翻面，著地動畫播完才翻 |
| test_28_landing_input_instant_skip | 著地瞬間已有輸入 → 完全不進入 landing 鎖（零硬直），下一幀仍不得殘留鎖 |
| test_29_attack_state_is_paired | Stage 2 切片 2：`is_attacking` 為真時 `attack_type` 必須合法（孤兒攻擊不可達）；含舊第二攻擊入口窗口的針對性重現 + 600 幀隨機壓力 |
| test_30_attack_gates_match_legacy | Stage 2 切片 2：`FighterState` 出招守衛與它取代的舊旗標表達式逐幀等價（對照組刻意保留舊寫法） |
| test_31_movement_gates_match_legacy | Stage 2 切片 3：`FighterState` 移動守衛（can_walk / can_dash / can_jump）與它取代的舊旗標表達式逐幀等價（對照組刻意保留舊寫法） |
| test_32_ai_attack_type_parity | Stage 4 收攏：AI 與人類兩條輸入路徑共用 `PlayerController.resolve_attack_type`，hit-confirm cancel 對 CPU 恢復作用 |
| test_34_hit_reaction_gates_match_legacy | Stage 2 切片 4：`FighterState` 受擊守衛（is_input_locked / is_combo_stunned / can_initiate_throw / can_be_thrown）與它取代的舊旗標表達式逐幀等價（對照組刻意保留舊寫法） |
| test_35_ai_backdash_blocked_while_crouching | Stage 2 切片 4：蹲下時 AI 直接後衝必須被 `can_dash` 擋下、站立時必須發動（切片 3 披露的 backdash 守衛 bug 修復） |
| test_36_block_gates_match_legacy | Stage 2 切片 5：`FighterState` 格擋守衛（can_enter_block_stance / can_release_block_stance）與它取代的舊旗標表達式逐幀等價；階段 1 確定性逼出 blockstun 重取樣路徑（對照組刻意保留舊寫法） |
| test_37_hitstop_decoupled | hitstop 直接凍結角色動畫/行動層，不再依賴 `Engine.time_scale` |
| test_38_long_hitstop_single_attack | 長 hitstop 期間單次揮擊對同一目標只命中一次 |
| test_39_attacker_pose_frozen_on_hit | 命中連接幀攻擊者姿勢保持凍結 |
| test_40_animation_chain_matches_legacy | Stage 2 切片 6：統一後的動畫判定鏈與舊合成鏈逐幀等價 |
| test_41_den_fireball_resource_source | Stage 3 slice 1：DEN `fireball` 使用外部 `SpecialMoveData`，且保留原本生效的命中資料 |
| test_42_dash_commitment | 衝刺承諾：dash / backdash 期間所有行動守衛關閉，且不得觸發格擋（含受擊瞬間） |
| test_43_woo_fireball | WOO 火球端到端（一鍵 SPM2 路徑）：資源、move library、Call Method 生成投射物與收招 |
| test_44_air_reset | 全局空中重置（Air Reset / Flip-out）五條規則：非擊倒空中受擊進 backjump、清除原動量、取消出招、水平速度單調收斂、落地解除 |
| test_45_wakeup_folded_into_timer | Stage 2 切片 8：`is_wakeup` 已刪除，WAKEUP 的唯一權威是 `wakeup_timer > 0`（含 reset 歸零補償） |
| test_48_golden_trace | DAV vs DEN 固定輸入逐物理幀 golden trace；比對容差只到浮點誤差 |

## 設計規則（寫新用例時請遵守）

1. **狀態隔離**: 每個用例由 runner 生成全新 world，用例不需要清理。
2. **計時用物理幀**: `await_frames(n)` 等 n 個物理幀（120 FPS）。
   1 邏輯幀（60 FPS 幀數據）= 2 物理幀。不要用真實秒數斷言。
3. **輸入**: `tap(action)` / `hold(action, n)` 餵 `Input.action_*`。
   P2 的 action 帶 `_p2` 後綴（如 `move_right_p2`）。
4. **hitstop 影響**: 命中會觸發 `Engine.time_scale=0.02` 約 0.13 秒真實時間，
   物理幀推進變慢 → 命中相關用例的等待窗口要留足（現行用 300 幀上限）。
5. **lambda 限制**: `wait_until()` 的條件 lambda 只能 capture 局部變數，
   不能直接寫 `p1`（self 成員）。先 `var me = p1` 再傳 lambda。
6. **輸出**: 測試結果直接 `print`（不經過 Debug logger），確保 runner 輸出一定可見。
7. **禁止**: 用例中修改全局設定、載入其他場景、依賴用例執行順序。
8. **輸入務必成對釋放**: 每個 `Input.action_press` 都要有對應的 `action_release`
   （含提早 `return` 的路徑）。runner 雖然在用例之間會 `_release_all_inputs()`，
   但同一用例內殘留的按鍵會污染後續斷言。
9. **隨機輸入請固定種子**: 用 `RandomNumberGenerator` 並明確設 `seed`（見 test_25），
   否則失敗無法重現，違反守則第 6 條「先確定性重現再修」。
10. **不要斷言「第 1 幀就生效」**: 輸入送出後，速度/狀態要等對應 handler
    在該物理幀跑過才更新。取樣前先 `await await_frames(n)`（n>=2）。

## 新增用例步驟

1. 在 `cases/` 建 `test_NN_描述.gd`，明確 `extends "res://tests/frame_tests/frame_test_case.gd"`，實作 `run() -> bool`。
2. 把路徑加進 `run_tests.gd` 的 `CASES` 陣列（維持編號順序）。
3. 跑 `bash tests/frame_tests/run_frame_tests.sh --tier=full` 確認全綠；新用例屬核心/golden/AI 規則先入 fast tier（`FAST_CASES`）。

重新產生 golden trace（會先跑兩次並要求逐幀一致）：

```bash
godot --headless --path . --import
godot --headless --fixed-fps 120 --path . -s res://tests/frame_tests/generate_golden_trace.gd
```


## 已知限制

- 方向指令宏（QCF、DP 等）的輸入模擬尚未納入（test_07 用直接呼叫代替）。
- 空中攻擊、dash、摔投、knockfly 完整流程的 frame 斷言留待後續階段擴充。
- 多段招式（100p）的每段 hitstun 斷言尚未納入。
- `test_26` 有兩處**已知分岔**被刻意跳過（被摔投時動畫層無對應分支；
  在空中但 `is_jumping`/`is_air_attacking` 皆假時動畫層掉回 `Walk`）。
  跳過次數會印出來，避免真正的新分岔藏在豁免裡。詳見 `FighterState.gd` 檔頭。
- `test_30` 的對照組是「舊寫法的逐字重寫」，**不要**把它重構成呼叫
  `FighterState` —— 否則用例會變成自己跟自己比，失去防漂移動力。
- `test_29` 第一段直接把按鍵塞進 `InputBuffer`（而非只用 `Input.action_press`）：
  `PlayerController` 是 `Player` 的子節點，子節點的 `_physics_process` 在父節點
  之後跑，所以「這一幀按下的鍵」要到下一幀才進 buffer，會剛好錯過
  「著地後第 1 物理幀」這個一個幀寬的窗口。

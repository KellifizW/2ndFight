# Frame Data 表（Stage 0 行為基準；Stage 3 外部資源已收攏）

> 建立日期: 2026-08-21。本表是 Stage 0 產物，用途:
> 1. 重構（Stage 1 統一時間域、Stage 2 狀態機）前後比對「遊戲手感是否改變」的基準
> 2. frame 測試（`tests/frame_tests/`）斷言值的來源
>
> **現況（`main` `5e7d39d` 之後的 live 值，2026-12-26 核對）**:
> 16 個特殊招式全部由場景 `smd_*` 直接引用 `data/specials/*.tres`。
> `data/json/{dav,den,woo}.json` 是從這些 `.tscn` / `.tres` 抽出的唯讀副本，
> 由 `ci/check_character_json.py` 做零漂移檢查；JSON 目前尚未接入執行期。
> 普通攻擊仍來自各角色場景的 `attack_data` 資源。
>
> **單位慣例**: 所有幀數為 **60 FPS 邏輯幀**（業界 frame data 慣例）。
> 物理執行為 120 FPS → **1 邏輯幀 = 2 物理幀**。
>
> **欄位**:
> - `total` = 動畫總長（tscn 動畫 `length`）
> - `startup` = hitbox 開啟幀（動畫 `Hitbox/HitShape:disabled` 由 true→false 的 key 時間）
> - `active` = hitbox 有效窗口 `[on, off)`；`-` 表持續到動畫結束
> - `recovery` = `total - active_off`（可被取消/受擊的恢復期）
> - 傷害/hitstun/blockstun/knockback 來自 `AttackData`（普通攻擊）或 `SpecialMoveData`（特殊招式）
> - `.tres` 省略的欄位等於 `SpecialMoveData.gd` 預設值；JSON `data` 已把這些預設值寫出來
>
> **數據來源（目前生效）**:
> - 普通攻擊: `characters/<X>.tscn` 的 `attack_data` → DAV `data/p1_attack_data.tres`、DEN `data/p2_attack_data.tres`、WOO `data/woo_attack_data.tres`，未寫欄位用 `data/AttackData.gd` 預設值
> - 特殊招式: 場景 `MoveSet` 的 `smd_*` 全部指向 `data/specials/*.tres`。腳本 fallback 路徑只在 export 為空時使用；目前 16 招都是 external，`ci/check_special_move_sources.py` 確認 embedded 剩 0。
> - 對照副本: `data/json/dav.json`、`data/json/den.json`、`data/json/woo.json`

---

## DAV（attack_data = p1_attack_data.tres）

### 站姿攻擊

| 招式 | total | startup | active | recovery | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|---|
| st_lp | 13 | 3 | 3–6 | 7 | 3.0 | 14 | 12 | 60 |
| st_mp | 24 | 5 | 5–7 | 17 | 6.0 | 24 | 16 | 70 ←p1覆蓋 |
| st_hp | 30 | 9 | 9–13 | 17 | 9.0 | 27 ←p1覆蓋 | 20 | 100 ←p1覆蓋 |
| st_lk | 12 | 5 | 5–7 | 5 | 3.0 | 11 ←p1覆蓋 | 8 ←p1覆蓋 | 60 ←p1覆蓋 |
| st_mk | 28 | 9 | 9–13 | 15 | 6.0 | 33 | 18 | 130 |
| st_hk | 42 | 12 | 多段 12–15, 23–26 | 16 | 9.0 | 20 | 22 | 110 |

### 蹲姿攻擊

| 招式 | total | startup | active | recovery | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|---|
| cr_lp | 12 | 3 | 3–5 | 7 | 2.0 | 15 | 10 | 70 |
| cr_mp | 24 | 8 | 8–12 | 12 | 6.0 | 21 | 14 | 80 |
| cr_hp | 24 | 8 | 8–12 | 12 | 9.0 | 30 | 18 | 80 |
| cr_lk | 17 | 4 | 4–6 | 11 | 2.0 | 15 | 12 | 100 |
| cr_mk | 29 | 8 | 8–11 | 18 | 6.0 | 30 | 16 | 140 |
| cr_hk | 30 | 8 | 8–11 | 19 | 9.0 | 39 | 20 | 150 |

### 空中攻擊

| 招式 | total | startup | active | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|
| jump_lp | 14 | 4 | 4–8 | 3.0 | 18 | 12 | 80 |
| jump_mp | 24 | 8 | 8–12 | 6.0 | 24 | 16 | 110 |
| jump_hp | 24 | 8 | 8–14 | 9.0 | 30 | 20 | 120 |
| jump_lk | 18 | 4 | 4–8 | 2.0 | 24 | 14 | 60 |
| jump_mk | 30 | 6 | 6–12 | 5.0 | 30 | 18 | 60 |
| jump_hk | 30 | 6 | 6–12 | 9.0 | 36 | 22 | 70 |

### 特殊招式（生效值 = `data/specials/dav_*.tres`，場景 smd_* 直接引用）

| 招式 | total | startup | active | 傷害 | hitstun | blockstun | knockback | 備註 |
|---|---|---|---|---|---|---|---|---|
| powerkk | 56 | 18 | 18–22 | 0.0 | 18 | 10 | 0.0 | 來源 `dav_powerkk.tres`；`duration_frames=0` 用動畫長；位移 400px；curve=2（decelerate）；`character_requirement=*`；省略欄位為 script 預設 |
| super | 150 | 6 | 多段，最後窗 132–144 | 5.0 | 27 | 18 | 200 | 來源 `dav_super.tres`；freeze；`duration_frames=156` |
| dp | 47 | — | — | 5.0 | 39 | 23 | 100 | 來源 `dav_dp.tres`；generic fallback，場景同時掛 dpL/M/H |
| dpL | 47 | 5 | 5–15 | 8.0 | 24 | 14 | 100 | 來源 `dav_dpL.tres`；launcher；jump_delay 8f, jump -1500 |
| dpM | 0 ⚠️ | 5 | 5–15 | 10.0 | 39 | 23 | 0.0 | 來源 `dav_dpM.tres`；動畫長 0f，timer 用 `duration_frames=56` |
| dpH | 0 ⚠️ | 5 | 5–15 | 11.0 | 18 | 10 | 0.0 | 來源 `dav_dpH.tres`；動畫長 0f；hitstun/blockstun/knockback 為 script 預設 |
| fireballL | 47 | — | — | 6.0 | 18 | 10 | 30 | 來源 `dav_fireballL.tres`；`is_projectile=true`；16f 時 `_spawn_fireball` |
| fireballM | 47 | — | — | 7.0 | 18 | 10 | 40 | 來源 `dav_fireballM.tres`；JSON `is_projectile=false`；16f 時 `_spawn_fireball` |
| fireballH | 47 | — | — | 8.0 | 18 | 10 | 50 | 來源 `dav_fireballH.tres`；JSON `is_projectile=false`；16f 時 `_spawn_fireball` |
| 100p | 74 | 10 | 多段 | 3.0×4 | 見下 | 見下 | 50/120 | 來源 `dav_100p.tres`；multi-hit；位移 200px |

**100p 多段 phases**（每段獨立 hitstun/blockstun；來源 `dav_100p.tres`）:

| phase | 幀 | 傷害 | hitstun | blockstun | knockback | 備註 |
|---|---|---|---|---|---|---|
| 1 | 10 | 3.0 | 18 | 12 | 50 | |
| 2 | 24 | 3.0 | 18 | 12 | 50 | |
| 3 | 40 | 3.0 | 18 | 12 | 50 | |
| 4 | 54 | 3.0 | 30 | 20 | 120 | force_knockfly（launcher 收尾） |

### 其他動畫（DAV）

| 動畫 | 長度 |
|---|---|
| hit / cr_hit | 27 / 17f |
| knockfly | 25f |
| layground | 12f |
| wakeup | 30f |
| landing | 12f |
| throw_enter / throw_seq | 30 / 67 |
| block / cr_block | 15 / 15f |
| dash / backdash | 21 / 24f |

---

## DEN（attack_data = p2_attack_data.tres）

### 站姿攻擊（除 p2 明示覆蓋外，其餘為 AttackData.gd 預設）

| 招式 | total | startup | active | recovery | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|---|
| st_lp | 13 | 3 | 3–5 | 8 | 3.0 | 14 | 12 | 60 |
| st_mp | 23 | 6 | 6–9 | 14 | 6.0 | 24 | 16 | 120 |
| st_hp | 31 | 10 | 10–15 | 16 | 9.0 | 33 | 20 | 120 ←p2覆蓋 |
| st_lk | 20 | 6 | 6–8 | 12 | 3.0 | 30 | 14 | 130 |
| st_mk | 30 | 9 | 9–12 | 18 | 6.0 | 33 | 18 | 130 |
| st_hk | 33 | 14 | 14–18 | 15 | 9.0 | 20 | 16 ←p2覆蓋 | 110 |

### 蹲姿攻擊

| 招式 | total | startup | active | recovery | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|---|
| cr_lp | 14 | 3 | 3–6 | 8 | 2.0 | 15 | 10 | 70 |
| cr_mp | 18 | 4 | 4–6 | 12 | 6.0 | 21 | 14 | 80 |
| cr_hp | 18 | 4 | 4–6 | 12 | 9.0 | 30 | 18 | 80 |
| cr_lk | 21 | 8 | 8–14 | 7 | 2.0 | 15 | 12 | 100 |
| cr_mk | 24 | 7 | 7–13 | 11 | 6.0 | 30 | 16 | 140 |
| cr_hk | 40 | 12 | 12–20 | 20 | 9.0 | 39 | 14 ←p2覆蓋 | 40 ←p2覆蓋 |

### 空中攻擊

| 招式 | total | startup | active | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|
| jump_lp | 18 | 4 | 4–8 | 3.0 | 18 | 12 | 80 |
| jump_mp | 30 | 6 | 6–10 | 6.0 | 24 | 16 | 110 |
| jump_hp | 30 | 12 | 12–18 | 9.0 | 30 | 20 | 120 |
| jump_lk | 30 | 5 | 5–11 | 2.0 | 24 | 14 | 60 |
| jump_mk | 28 | 6 | 6–12 | 5.0 | 30 | 18 | 60 |
| jump_hk | 36 | 10 | 10–16 | 9.0 | 36 | 22 | 70 |

### 特殊招式（生效值 = `data/specials/den_*.tres`，場景 smd_* 直接引用）

| 招式 | total | startup | active | 傷害 | hitstun | blockstun | knockback | 備註 |
|---|---|---|---|---|---|---|---|---|
| spnk | 0 ⚠️ | 14 | 多段 14–16, 30–32 | 5.0 | 20 | 10 | 70 | 來源 `den_spnk.tres`；動畫長 0f、`duration_frames=0`；位移 200px |
| hdk | 66 | 6 | 多段 6–10, 20–24, 34–40, 44–54 | 0.0 | 18 | 10 | 0.0 | 來源 `den_hdk.tres`；`.tres` 只寫 `move_id`，傷害與其餘戰鬥欄位都是 `SpecialMoveData.gd` 預設（**damage 0.0**）。`DENMoveSet.gd` 裡未使用的 fallback 常數 3.0 / 290 不會生效 |
| fireball | 42 | — | — | 8.0 | 18 | 10 | 30 | 來源 `den_fireball.tres`；`projectile_speed=0` 仍由 runtime fallback 為 800；`duration_frames=0` 仍依動畫長度；16f 時 `_spawn_fireball` |

### 其他動畫（DEN）

| 動畫 | 長度 |
|---|---|
| hit / cr_hit | 17 / 17f |
| knockfly | 26f |
| layground | 12f |
| wakeup | 30f |
| landing | 12f |
| throw_enter / throw_seq | 30 / 60f |
| dash / backdash | 18 / 24f |

---

## WOO（attack_data = woo_attack_data.tres）

- **MoveSet**: `WOOMoveSet.gd` 載入 `214K`、`623K`、`fireball`。
- 普通攻擊數值來自 `data/woo_attack_data.tres`。
- 場景 `dp` / `powerkk` / `super` 動畫存在，但 `WOOMoveSet` 沒有對應 `smd_*`，這些動畫本身不是 WOO 的特殊招式資料來源。

### 站姿攻擊

| 招式 | total | startup | active | recovery | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|---|
| st_lp | 13 | 3 | 3–6 | 7 | 3.0 | 14 | 12 | 60 |
| st_mp | 24 | 5 | 5–7 | 17 | 6.0 | 24 | 16 | 70 |
| st_hp | 38 | 10 | 10–14 | 24 | 9.0 | 27 | 20 | 100 |
| st_lk | 12 | 5 | 5–7 | 5 | 3.0 | 11 | 8 | 60 |
| st_mk | 28 | 9 | 9–13 | 15 | 6.0 | 33 | 18 | 130 |
| st_hk | 36 | 12 | 12–17 | 19 | 9.0 | 28 | 22 | 70 |

### 蹲姿攻擊

| 招式 | total | startup | active | recovery | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|---|
| cr_lp | 18 | 3 | 3–5 | 13 | 2.0 | 15 | 10 | 70 |
| cr_mp | 24 | 6 | 6–10 | 14 | 6.0 | 21 | 14 | 80 |
| cr_hp | 33 | 8 | 8–12 | 21 | 9.0 | 30 | 18 | 80 |
| cr_lk | 17 | 4 | 4–6 | 11 | 2.0 | 15 | 12 | 100 |
| cr_mk | 29 | 8 | 8–11 | 18 | 6.0 | 30 | 16 | 140 |
| cr_hk | 30 | 8 | 8–11 | 19 | 9.0 | 39 | 10 | 100 |

### 空中攻擊

| 招式 | total | startup | active | 傷害 | hitstun | blockstun | knockback |
|---|---|---|---|---|---|---|---|
| jump_lp | 14 | 4 | 4–8 | 3.0 | 18 | 12 | 80 |
| jump_mp | 24 | 8 | 8–12 | 6.0 | 24 | 16 | 110 |
| jump_hp | 24 | 8 | 8–14 | 9.0 | 30 | 20 | 120 |
| jump_lk | 18 | 4 | 4–8 | 2.0 | 24 | 14 | 60 |
| jump_mk | 30 | 6 | 6–12 | 5.0 | 30 | 18 | 60 |
| jump_hk | 30 | 6 | 6–12 | 9.0 | 36 | 22 | 70 |

### 特殊招式（生效值 = `data/specials/woo_*.tres`，場景 smd_* 直接引用）

| 招式 | total | startup | active | 傷害 | hitstun | blockstun | knockback | 備註 |
|---|---|---|---|---|---|---|---|---|
| 214K | 72 | 16 | 多段 16–18, 32–34, 48–50 | 10.0×3 | 見下 | 見下 | 40 | 來源 `woo_214K.tres`；`duration_frames=80`；位移 300px |
| 623K | 54 | 14 | 14–16 | 30.0 | 18 | 10 | 200 | 來源 `woo_623K.tres`；launcher；`duration_frames=22`；jump_delay 10f, jump -1500 |
| fireball | 48 | — | — | 10.0 | 24 | 14 | 80 | 來源 `woo_fireball.tres`；`projectile_speed=800`；16f 時 `_spawn_fireball` |

**214K 多段 phases**（來源 `woo_214K.tres`）:

| phase | 幀 | 傷害 | hitstun | blockstun | knockback | 備註 |
|---|---|---|---|---|---|---|
| 1 | 16 | 10.0 | 30 | 20 | 40 | |
| 2 | 34 | 10.0 | 20 | 20 | 40 | |
| 3 | 48 | 10.0 | 20 | 20 | 40 | force_knockfly |

### 其他動畫（WOO）

| 動畫 | 長度 |
|---|---|
| hit / cr_hit | 17 / 17f |
| knockfly | 23f |
| layground | 12f |
| wakeup | 30f |
| landing | 12f |
| dash / backdash | 21 / 24f |
| st_mk / cr_mp / cr_mk | 28 / 24 / 29f |

---

## 系統狀態計時（非招式動畫）

| 狀態 | 時長（邏輯幀 / 物理幀） | 來源 |
|---|---|---|
| landing（無輸入） | 13f / 26 物理 | TimerHandler 幀鎖：著地 tick 種入 5f 強制鎖 → 第 2 個 timer tick checkpoint 換成 0.2s = 25f（`seconds_to_lock_frames`）→ 每物理幀 -1 歸零才清 `is_landing`（test_11/test_16） |
| landing（有輸入中斷） | 2f 強制 + checkpoint 設 1f 後同 tick 歸零 | TimerHandler checkpoint |

> 注意：landing「動畫」12f（0.2s）比狀態鎖先播完；動畫播完不再提前結束狀態
> （`_reset_landing_anim` 有 lock guard），狀態時長一律以幀鎖為準。

---

## ⚠️ 已知數據問題（重構時必須處理）

1. **特殊招式來源已收攏為外部 `.tres`**: 16 招的場景 `smd_*` 都指向
   `data/specials/*.tres`，JSON 副本的 `source_kind` 全是 `external`。
   執行期仍讀 `.tres`；JSON 尚未接入。部分 `.tres` 仍省略戰鬥欄位，
   live 值就是 `SpecialMoveData.gd` 預設，例如 `den_hdk` 傷害 **0.0**、
   `dav_powerkk` 傷害 **0.0**。
2. **動畫長 0f**: DAV dpM/dpH、DEN spnk（及 DEN fireball 的 `fw_mp`）動畫 length=0，
   但 hitbox 軌道 key 仍在。dpM 靠 `duration_frames=56` 撐住 timer；dpH 與 DEN spnk
   的 `duration_frames=0`，動畫長也是 0。
3. **DAV super**: 動畫長 150f，`duration_frames=156`。JSON 解析出 10 個 hitbox 窗口，
   第一窗從第 6 幀開始。
4. **孤兒資源**: `data/attacks/st_mk_p1.tres` 等引用不存在的 `res://AttackData.gd`（舊格式 startup/active/recovery 欄位），已無代碼引用。`data/specials/dav_fireball.tres` 未被場景使用。
5. **DAV 動畫庫標籤**: `st_LP`（大寫）是 `st_lp` 動畫的顯示標籤；`st_mp` 狀態綁定的動畫標籤是 `davis_atk`。名稱混亂但功能正常（樹狀態名 → 動畫鍵映射正確）。
6. **hitbox 由動畫軌道驅動**: active 窗口 = 動畫 `Hitbox/HitShape:disabled` 的 key 時間，
   與 frame data（hitstun/damage）分開存放。Stage 3 優先 3 才會把執行期改由 JSON 驅動。

## 驗證方式

本表的命中相關數值（st_mp 傷害 6.0、hitstun 24 邏輯幀 = 48 物理幀、blockstun 16 邏輯幀 = 32 物理幀）
已由 `tests/frame_tests/cases/test_05_hit_damage_hitstun.gd` 與
`test_06_block_no_damage.gd` 自動化驗證（需 Godot 4.7.2 CLI 執行，見 `tests/frame_tests/README.md`）。

特殊招式來源與 JSON 副本可用：

```bash
python3 tools/extract_character_json.py --check
python3 ci/check_character_json.py
python3 ci/check_special_move_sources.py
```

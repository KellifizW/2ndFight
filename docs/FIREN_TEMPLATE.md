# Firen 角色模版（佔位清單）

Firen 係第 4 個可選角色。呢個模版嘅目的係**先接通全部管線**
（選角 → 入對戰 → 純核心 → AI → frame_data_editor → CI 檢查），
招式同動畫之後逐樣換真。結構複製 WOO（最近嘅完整角色）。

## 已接通

| 部分 | 檔案 |
|---|---|
| 角色資源 | `characters/FIREN.character.tres`（display_name `Firen`、short_id `FIREN`） |
| 角色場景 | `characters/FIREN.tscn`（複製 WOO.tscn 節點結構） |
| 幀數據 JSON | `data/json/firen.json`（extractor 已納入 `CHARACTER_SPECS`） |
| 普通技數據 | `data/firen_attack_data.tres`（複製 woo_attack_data.tres） |
| SpriteFrames | `assets/sprite_frames/FIREN.tres`（動畫名/幀數同 WOO 一致） |
| 選角畫面 | `scripts/ui/CharacterSelect.gd` 第 4 格 Btn3、游標 wrap 用 `characters.size()` |
| 立繪/頭像 | `assets/cover/firen1.webp`（全身立繪）、`assets/cover/mini_char/firen1.webp`（頭像） |
| 遊戲內 sprite | `assets/HD_Firen/firen_idle.webp`（定稿圖去白底裁切，400×682）；idle 已換綠幕影片幀 `assets/HD_Firen/idle_firen_video.webp`（682×682 格、43 顯示幀持 2 邏輯幀、86 邏輯幀循環）；back walk（`walkB`/`move_b`）已換綠幕影片幀 `assets/HD_Firen/walk_b_firen_video.webp`（682×682 格、22 顯示幀持 4 邏輯幀、88 邏輯幀循環） |
| 一鍵招路由 | `PureSimCore` / `PlayerController` / `TouchControls`：SPM1→214K、SPM3→623K、SPM2→fireball（同 WOO） |
| 投射物 | `scenes/projectiles/FIREN_fireball.tscn`（專屬場景，見下「火球」） |
| AI | `ai/HitboxCache` KNOWN_CHARACTERS 已加 FIREN；AI 行為通用，唔使專屬邏輯 |
| 編輯器 | `addons/frame_data_editor` 角色清單已加 FIREN（可微調 firen.json） |
| CI | `ci/check_character_json.py`（extractor parity）、`ci/check_special_json_parity.py`（FIREN specials） |
| 測試 | `tests/frame_tests/cases/test_80_firen_template_selectable.gd`（fast tier） |

定稿圖來源：`red-fighter-idle-square-85.png`（1600×1600 白底）。
去底方法：由邊界 flood-fill 近白色背景轉透明 + 邊緣羽化，
再裁切全身立繪 / 頭肩頭像 / 遊戲內 sprite。冇新生成圖片。

## TODO 佔位（未做真）

1. **招式幀數據**：`firen.json` 嘅 animations（44 個）、boxes、
   events、sounds、moves.specials（214K / 623K / fireball）同
   normals/throws 全部複製 WOO，係佔位。Firen 真招式定咗之後
   用 frame_data_editor 或直接改 JSON（JSON 係唯一真相）。
2. **動畫 sprite**：idle 已換綠幕影片幀（源片 960×960/24fps，
   取 src68–110 兩個彈跳周期、43 顯示幀持 2 邏輯幀、86 邏輯幀
   無縫循環，sheet `idle_firen_video.webp` 9×5 格 682×682）；
   back walk 已換綠幕影片幀（源片 960×960/24fps/193 幀，取
   src64–107 一個完整步行周期、隔幀抽 22 顯示幀持 4 邏輯幀、
   88 邏輯幀無縫循環，src108 與 src64 同相位作尾幀抽走，
   sheet `walk_b_firen_video.webp` 6×4 格 682×682，腳底對齊
   idle）。
   其餘動畫仍係同一張定稿立繪（`firen_idle.png`）靜態滑動；
   真 sprite sheet 入嚟時換 `FIREN.tres` 幀貼圖 +
   `firen.json` sprite_timeline。
3. ~~投射物場景~~：已完成（見下「火球」）。
4. **音效**：sounds 複製 WOO（grunt/whoosh 等），未有 Firen 專屬聲。
5. **Super**：Firen 未有 super（同 WOO/DEN 一樣未註冊 super special）。
6. **AI 長跑名單**：`tests/ai_longrun_driver.gd` 預設
   `CHARACTERS = [DAV, DEN, WOO]` 未加 FIREN，避免佔位招式
   污染長跑統計；test_80 有 Firen 鏡像短跑（3600 幀）守住
   hard failure。真招式完成後再加入預設名單跑全 matchup。
7. **平衡/體型**：pushbox/hurtbox、行速、跳躍等全部跟 WOO，
   未按 Firen 設定調整。

## 火球（Firen 專屬，建議數據等 Wan 調）

- 數據（`data/json/firen.json` `smd_fireball`，JSON 唯一真相）：
  damage 12 / projectile_speed 700 / hitstun 26 / blockstun 16 /
  knockback 100。對照 WOO 10/800/24/14/80、DAV 6、DEN 8——
  Firen 定位係重但慢。**呢啲係建議值，Wan 直接改 JSON 或用
  frame_data_editor 微調。**
- 出招：SPM2 / QCF+P，動畫 48 邏輯幀、第 16 幀生成投射物
  （startup 16 / recovery 32，同 WOO）。**TODO：出招姿勢仍係
  靜態立繪佔位**，真 sprite sheet 入嚟時換 `FIREN.tres` +
  `firen.json` sprite_timeline。
- 投射物：`FIREN_fireball.tscn`，行為跟現有系統（pure core
  結算命中/防禦/相殺，相殺無強度分級；live 場景只做呈現）。
  外觀：**純粒子 + shader，唔靠 sprite sheet**（Wan 2026-12-28
  要求）。Dhalsim Yoga Flame 版還原唔理想，改跟 Wan
  2026-12-28 上傳參考圖（圓潤白黃火頭 + 橙色紋理 + 黑色煙尾
  帶 erosion 孔洞 + 橙色 glow；上傳檔實際係單幀 JPEG，唔係
  GIF，無逐幀資料），用 godot_particles + scenario_godot_vfx
  兩個 skill 重調：火頭唔係
  粒子，係 `Head` Polygon2D shader mesh
  （`assets/shaders/firen_fire_head.gdshader`，scrolling FBM noise
  erosion + 白黃核心→橙→深紅 heat ramp，圓頭半圓鼻、火舌向後）；
  `BlackTail` Polygon2D shader mesh
  （`assets/shaders/firen_black_tail.gdshader`，alpha blend 近黑
  漸尖煙尾、向尾部增強嘅 erosion 孔洞、橙色 ember 斑點）；
  粒子層用 `firen_erode_add/mix.gdshader` 做湍流侵蝕邊緣，黑煙
  HeadSmokeBack/Front 包住火頭（alpha blend，火層 additive），
  Smoke/run/Sparks `local_coords=false` 留世界座標。唔開
  turbulence（Web/GL Compatibility 成本）、唔用 sub-emitter/trails
  （Compatibility 不支援）。粒子貼圖係程序化 GradientTexture2D，
  零圖片資產。層次：Smoke/HeadSmokeBack/BlackTail/Glow/TongueTop/
  TongueBottom/Core/Head/InnerCore/HeadLick/Sparks/
  HeadSmokeFront/run 拖尾/hit+hitexp+hitsmoke 爆發。調參：場景
  root export（head_*/core_*/jet_speed_*/tongue_*/smoke_*/
  headsmoke_amount/trail_*/sparks_amount/glow_amount/
  burst_amount/black_tail_*）、Head/BlackTail shader 參數，或直接改
  ParticleProcessMaterial。
  發射/命中音效暫用現有 fireball 聲（pitch 0.9/0.95）。
- 測試：`test_81_firen_fireball`（fast tier）驗數據、發射、
  命中扣 12、vs DAV 相殺唔扣血，兼 VFX 靜默失敗審計
  （visibility_rect、ramp alpha 結尾 0、emission shape 非 point、
  無 turbulence/amount_ratio、one-shot 初始 emitting=false）。

## 手測要點

- 選角畫面：P1/P2 游標可以移到第 4 格 Firen，頭像/立繪/名字正確，
  兩邊確認後入對戰。
- 對戰：Firen 行走、跳躍、普通技、SPM1/SPM2/SPM3 出到招唔 crash
  （姿勢係靜態立繪，屬預期佔位）。
- 鏡像 Firen vs Firen 同 Firen vs 其他角色各打一場。

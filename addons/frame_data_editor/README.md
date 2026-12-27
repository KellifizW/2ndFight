# Frame Data Editor (Godot plugin)

喺 Godot 編輯器入面微調 sprite 幀數值（scale / offset / body offset / rotation / flip），
存檔寫返 `data/json/{dav,den,woo}.json`。JSON 仍然係單一真相來源，
plugin 只係編輯介面，唔改遊戲運行 code，export 唔受影響。

## 開啟

Plugin 已喺 `project.godot` 啟用。開 Godot 編輯器後，右邊 dock 會多咗
**「Frame Data」** 分頁（同 Inspector 同一邊）。如果唔見，去
Project → Project Settings → Plugins 確認 "Frame Data Editor" 已勾選。

## 使用

1. 頂部揀角色（DAV / DEN / WOO），再揀動畫（例如 WOO 嘅 `623K`）。
2. 預覽區顯示當前幀：綠線係地面，半透明係 idle 守勢對照
   （睇大小同腳底位置銜接），紅框 hitbox、綠框 hurtbox。
3. 下面清單逐幀揀（logic 幀 + sprite 縮圖），或者撳 **▶ Play**
   按遊戲幀時長循環播放成招。
4. 用 slider 或數值欄改 Scale X/Y、Offset X/Y、Body Offset X/Y、
   Rotation、Flip H。Body Offset 係成個角色顯示位置（game px，
   正 Y 向下），用嚟修正本體同動畫高度脫節（例如 623K 著地段）；
   預覽黃色 BODY 標記係物理本體原點，藍色 FOOT 線係 sprite 腳底，
   兩者同地面線對照就睇得出有無浮起/沉地。Body Offset 只改顯示，
   唔改物理判定同 boxes。
   預覽即時更新。改邊一幀，就喺嗰幀嘅 logic frame 寫入/更新
   `sprite_tracks` key；之後嘅幀沿用新值直到下一個 key，
   所以想只改一幀，記得喺下一幀再 set 返原值。
5. 撳 **💾 Save JSON** 存檔。寫入係定點文字改寫，只改你郁過嘅數值，
   唔會全檔重排，git diff 好細。存檔前舊版自動備份去
   `user://frame_data_editor_backups/`。
6. **↩ Revert** 放棄未存檔嘅改動，回復到磁碟上嘅版本。

## Special 招式參數編輯

Dock 下半部 **「Special Move」** 區直接編輯 JSON `moves.specials`
（16 招，JSON 係唯一真相來源，無 .tres）。揀招之後：

- **曲線預覽**：黃線係本體高度、藍線係移動距離，底色分段係
  startup（藍）/ active（紅）/ recovery（綠），標住 apex 高度同
  落地幀。改參數曲線即時更新，睇本體曲線同動畫分段對唔對齊。
- **常用欄位**：Caster Jump 開關、Jump Delay、Jump Speed Y、
  Jump Gravity、Duration、Movement Duration、Move Distance、
  Damage、Hitstun、Blockstun、Knockback，slider 或數值欄改。
- **進階欄位**（勾選展開）：加速曲線同三段 ratio、projectile、
  knockfly 等其餘欄位。
- 存檔同上面一樣：💾 Save JSON 定點改寫，只改郁過嘅數值，
  diff 好細；Revert 一併回復 sprite 同 special 改動。

### 範例：調 WOO 623K 跳躍曲線

揀 WOO → Special 揀 `smd_623K`。想早啲起跳就減 Jump Delay
（現時 10 幀）；想飛高啲就 Jump Speed Y 更負（現時 -1500）
或減 Jump Gravity（現時 8000000）；睇黃線 apex 同落地幀係咪
對齊 active 紅帶（14–16 幀）同著地動畫段，調到啱撳 Save JSON。
改完重新運行遊戲生效。

## 注意

- 改完存檔後，遊戲要重新運行先見到效果（JSON 喺開局時載入）。
- 改高度（Scale Y）之後腳底會移位，用 Offset Y 補償，
  對住 idle ghost 嘅腳底調到貼地面線。
- 唔好同時用文字編輯器改同一 JSON 檔，存檔會覆蓋。

## 測試

```sh
godot --headless --path . -s res://addons/frame_data_editor/tests/test_json_roundtrip.gd
```

驗證 JSON 讀寫 round-trip、diff 大小同 revert（用 temp 副本，唔掂真檔）。

# Looks — 驗收清單

每一項都要有機器可驗的證據。證據存在 `out/acceptance/`，由驗收報告引用。沒通過的項目不准寫成通過，要在報告列出卡在哪。

## 指令

```
swift test --package-path Packages/LooksEngine
xcodegen generate
xcodebuild -project Looks.xcodeproj -scheme Looks-macOS -destination 'platform=macOS' test CODE_SIGNING_ALLOWED=NO
xcodebuild -project Looks.xcodeproj -scheme Looks-iOS -destination 'platform=iOS Simulator,name=Looks iPhone 17 Pro' test
swift run --package-path Packages/LooksEngine looks contact-sheet samples/photos out/contact
swift run --package-path Packages/LooksEngine looks analyze samples/photos out/analysis.json
```

## A. 引擎

| # | 項目 | 證據 |
|---|---|---|
| A1 | 每個階段中性值不改圖（每通道誤差 ≤ 2/255） | 單元測試 |
| A2 | 每個參數取極值不產生 NaN、不產生負值、不當掉 | 單元測試 |
| A3 | 曲線永遠單調；8 個控制點任意位置都成立 | 性質測試 |
| A4 | 混色器只改目標色帶：改藍色時，紅、橙色塊色差 ≤ 1 | 合成色塊測試 |
| A5 | 色環只改目標亮度區間：改暗部時，亮度 > 0.8 的色塊色差 ≤ 1 | 合成色塊測試 |
| A6 | 強度 0 等於沒套 Look；強度 1 等於完整 Look；中間值單調 | 單元測試 |
| A7 | `.look` 來回編碼相等；舊 `schemaVersion` 可讀 | 單元測試 |
| A8 | `.cube` 解析正確；格式錯誤丟出明確錯誤 | 單元測試 |
| A9 | 輸出為 HEIC、Display P3、8-bit，EXIF 時間地點保留，方向正確 | 讀回檔案屬性的測試 |
| A10 | 六個內建 Look 的黃金圖比對通過 | 黃金圖測試 |
| A11 | 4800 萬像素照片可完成渲染與存檔 | 測試（合成大圖） |
| A12 | 查色表尾端：曝光 +1、壓黑時亮部與暗部保有層次，軟肩膀不改色相，中性參數不觸發 | `TailsTests`（設 `LOOKS_NO_ROLLOFF=1` 時會失敗） |
| A13 | Look 不含光線：舊檔的光線參數換算成亮度曲線，灰階 L 差 < 0.01；顏色參數保留 | `lookFileFoldsLightIntoCurve`、`LookFileCompatTests` |
| A14 | 找風格：中性向量不改 Look；八個方向彼此夠遠；只動第二段 | `StyleExplorerTests` |
| A15 | 整批套用穩定：20 張樣本套每個內建 Look 與找風格的方向，「比原圖更糟」（過曝 +2% 或死黑 +4%）的張數 | `looks transfer-report`；目前只有墨影 5 張、找風格黑白 1 張，都是高對比黑白的暗照片 |

## B. 自動校正與批次分析

| # | 項目 | 證據 |
|---|---|---|
| B1 | 合成的色偏圖（±洋紅、±綠）校正後中性灰色差 ≤ 3 | 測試 |
| B2 | 夕陽樣本保留暖色：校正後仍比中性暖 | 測試＋對照圖 |
| B3 | 夜景樣本不被拉亮：曝光修正 ≤ +0.3 EV | 測試＋對照圖 |
| B4 | 逆光樣本主體亮度進入目標範圍，天空亮度變化 ≤ 5% | 測試＋對照圖 |
| B5 | 遮罩邊緣沒有光暈：邊緣兩側 10 像素內沒有過衝 | 測試 |
| B6 | 把握度標記符合 `expectations.json` 的預期清單 | 測試 |
| B7 | 分組：白天＋夜騎混合的批次至少分成 2 組，夜組強度低於日組 | 測試 |
| B8 | 代表照 3–5 張，涵蓋每一組 | 測試 |
| B9 | `samples/photos` 每張的「原圖｜校正後｜6 個 Look」對照圖 | `out/contact/` |

## C. 參考圖

| # | 項目 | 證據 |
|---|---|---|
| C1 | Hald 來回：identity 圖過一個已知查色表再擷取，與原查色表每通道誤差 ≤ 2/255 | 測試 |
| C2 | 成對擬合：用內建 Look 產生前後圖再擬合，套到另一張照片與真值平均色差 ≤ 2 | 測試 |
| C3 | 被縮放或裁切的 Hald 圖會被偵測並警告 | 測試 |
| C4 | 單張相近：輸出是合法的 `Look`，所有參數在範圍內；對 `samples/references` 每張產生對照圖 | 測試＋對照圖 |

## D. 介面（iPhone 模擬器與 Mac 各跑一次）

| # | 項目 | 證據 |
|---|---|---|
| D1 | 單張流程走完：選照片 → 校正 → Look → 存檔，相簿多一張 | 介面測試＋截圖 |
| D2 | 批次流程走完（至少 12 張）：校正 → Look → 存檔，張數正確 | 介面測試＋截圖 |
| D3 | 六個工具都能打開、調整、看到預覽變化（截圖前後像素不同） | 介面測試 |
| D4 | 步驟一按住看原圖；步驟二按住看沒套 Look | 介面測試 |
| D5 | 批次單張例外：改一張後再改整批強度，該張仍保有差異 | 介面測試 |
| D6 | 存成 Look → 回首頁看得到 → 套到另一張照片 | 介面測試 |
| D7 | 復原與重做 | 介面測試 |
| D8 | 離開再回來，未完成的工作可繼續 | 介面測試 |
| D9 | 每個畫面的文字量：編輯畫面上非控制項名稱的文字為 0 行 | 截圖人工檢視，自用循環檢查 |
| D10 | 所有控制項有無障礙標籤 | 介面測試（查無標籤元件數為 0） |
| D11 | 直式與橫式照片都不被面板擋住 | 截圖 |
| D12 | Mac 縮圖牆整批同步變化 | 介面測試＋截圖 |
| D13 | Mac 拖資料夾進視窗可開啟、存到 `Looks` 子資料夾 | 介面測試 |
| D14 | 光線與遮罩只改這張：整批範圍下拉陰影、加遮罩，別張不變，換 Look 後仍在 | `testLightAndMasksBelongToThePhoto` |
| D15 | 找風格：挑方向 → 環形對照兩次 → 換軸 → 套用，Look 顯示已修改、可存成 Look | `StyleExplorerFlowTests`；Mac 實機以無障礙樹操作走過一次（2026-12-14） |
| D16 | 快速出圖：選照片直接到存檔頁，套上次匯出的 Look；慢慢調：開啟後直接進找風格 | `testQuickStartRemembersLastExportLook`；Mac 實機以 `-open <資料夾> -mode quick`（20 張直接到存檔頁）與 `-mode play`（找風格自動打開）走過（2026-12-14）。首頁按鈕經系統開檔面板那段沒自動化 |

## E. 效能

| # | 項目 | 證據 |
|---|---|---|
| E1 | 單張預覽更新每幀 ≤ 16 ms | 效能測試（Mac 實測；模擬器數字僅供參考） |
| E2 | Mac 縮圖牆 50 張每幀 ≤ 33 ms | 效能測試 |
| E3 | 50 張批次分析 ≤ 30 秒 | 命令列計時 |
| E4 | 單張存檔 ≤ 2 秒 | 測試 |

## F. 自用循環

| # | 項目 | 證據 |
|---|---|---|
| F1 | 至少完成 3 輪，最後連續 2 輪沒有新問題 | `out/dogfood/log.md` |
| F2 | 每個問題有：情境、截圖、判斷、處置、改動的檔案 | 同上 |
| F3 | 動到已討論流程或功能的改動另列一節 | 同上 |
| F4 | 情境清單每一條都至少跑過一次 | 同上 |

## G. 早上交付物

| # | 交付物 | 位置 |
|---|---|---|
| G1 | Mac app 可直接開啟 | 報告內寫開啟指令 |
| G2 | iPhone 版在模擬器可用 | 報告內寫啟動指令 |
| G3 | 產品介紹報告 | `out/report/intro.html` |
| G4 | 一頁驗收報告：本清單每項的通過與否、證據連結、未完成與卡點 | `out/report/acceptance.html` |
| G5 | 前後對照圖 | `out/contact/` |
| G6 | 自用循環紀錄 | `out/dogfood/log.md` |

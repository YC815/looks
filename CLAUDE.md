# Looks

原生 iPhone 與 Mac 調色 app：精簡的專業調色面板加智能輔助，調出個人風格（Look），存起來套到單張或整批照片。只有專案擁有者自己用，只做繁體中文。

## 文件

動手前先讀對應的文件。行為與文件不一致時，以文件為準；要改行為就同步改文件。

| 檔案 | 內容 |
|---|---|
| `docs/PRD.md` | 定位、範圍、不做的事、調色原則 |
| `docs/screens.md` | 每個畫面、狀態、手勢、鍵盤操作 |
| `docs/tech-design.md` | 架構、管線順序、演算法、資料模型、待驗證清單 |
| `docs/acceptance.md` | 驗收項目與證據 |
| `docs/overnight-plan.md` | 階段順序、自用循環、早上交付物 |

## 目錄

| 路徑 | 內容 |
|---|---|
| `Packages/LooksEngine/` | 調色引擎（Swift Package）與命令列工具 `looks` |
| `App/Shared/` | 兩個平台共用的狀態與元件 |
| `App/iOS/`、`App/macOS/` | 各平台的畫面 |
| `project.yml` | XcodeGen 設定。改了目標或檔案結構後跑 `xcodegen generate` |
| `samples/` | 使用者的測試照片與參考圖，不進版控，不外傳 |
| `out/` | 對照圖、報告、自用紀錄，不進版控 |

## 指令

```
swift test --package-path Packages/LooksEngine
xcodegen generate
xcodebuild -project Looks.xcodeproj -scheme Looks-macOS -destination 'platform=macOS' test CODE_SIGNING_ALLOWED=NO
xcodebuild -project Looks.xcodeproj -scheme Looks-iOS -destination 'platform=iOS Simulator,name=Looks iPhone 17 Pro' test
swift run --package-path Packages/LooksEngine looks contact-sheet samples/photos out/contact
```

改引擎後跑第一條；改 App 後跑對應平台的 `xcodebuild`；改調色演算法後另跑 `contact-sheet` 並實際看輸出的圖。

## 規則

- 引擎不 import SwiftUI、UIKit、AppKit。App 不直接用 Core Image 濾鏡，只呼叫引擎。
- 滑桿、曲線編輯器、色環放 `App/Shared`，兩個平台共用，不各寫一份。
- 不加第三方套件。
- 管線階段順序固定，見 `docs/tech-design.md` 第 2 節。校正與 Look 分兩層存，存成 Look 的只有 Look 層。
- 所有參數以 0 為中性；中性值不能改動影像。
- 編輯畫面不放說明句，唯一例外是控制項下方的一行小字說明（`HelpText`，≤20 字，「顯示說明」可關）。新增任何文字前先想能不能用顏色、圖示、位置表達。
- 面板不能蓋住照片。
- 工具名稱用業界通用名，不自創。
- 每個控制項都要有無障礙標籤與可調整動作（自用循環靠它操作）。
- 新功能用這句檢驗：「不會用但想用的人，用得懂、用得有成就感嗎？」
- 門檻數字用 `samples/` 的照片調，調完把數字與依據寫回 `docs/tech-design.md`。
- 驗收項目沒過不准寫成通過。

## 環境

- Xcode 26.6、macOS 26.5、Swift 6.3、Apple M3。iOS 26.5 模擬器已安裝。
- 使用者是免費 Apple 帳號：真機每 7 天重裝，不能用 iCloud 同步。簽章與真機安裝只有使用者能做。
- Mac 版建置時用 `CODE_SIGNING_ALLOWED=NO`。

## 專案筆記

`~/Documents/yushuns-notes/專案/Color Coach 調色 App.md`。做完一段工作，在「進度紀錄」末尾補一行 `- YYYY-MM-DD：做了什麼`。

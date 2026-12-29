# 開車導航 iOS（免費側載背景版）

把網頁版導航包成 iPhone App，重點是**背景導航**：鎖屏或切到其他 App，
原生定位＋原生語音繼續提醒轉彎、下交流道、測速照相。
畫面與路線規劃沿用網頁版（`Resources/index.html`，由網頁版同步產生，
尾端注入 `bridge.js` 與原生層溝通）。

## 架構

- `Sources/ViewController.swift` — WKWebView 外殼、Core Location 背景定位、JS bridge
- `Sources/GuidanceEngine.swift` — 原生導航引擎：路線進度投影、分段語音警示
  （交流道約 2 公里前開始、速度越快越早，與網頁版相同門檻）、測速 300 公尺提醒、
  偏離路線提醒、到達提醒
- `bridge.js` — 注入網頁的橋接層（一般瀏覽器開啟時自動停用）
- `project.yml` — XcodeGen 專案定義（免手寫 .xcodeproj）
- `.github/workflows/build.yml` — GitHub Actions macOS 雲端編譯未簽名 IPA

## 編譯

push 到 main 後 Actions 自動編譯，IPA 在該次 run 的 Artifacts
（`MalanlasNAV-ipa`）下載。IPA 未簽名，安裝時由 SideStore/AltStore
用自己的 Apple ID 簽名。

## 安裝（免費 Apple ID）

1. 電腦裝 AltServer 或用 SideStore 的 iloader 做一次性設定
2. iPhone 開啟開發者模式（設定 → 隱私權與安全性 → 開發者模式）
3. SideStore/AltStore 裡選下載好的 `MalanlasNAV.ipa` 安裝
4. 首次開啟允許定位，之後到設定把定位改成「永遠」
5. 免費簽名 7 天到期，到期前在 SideStore 按 Refresh All（資料保留）

## 已知限制（v0.1 試作）

- 偏離路線的「重新規劃」仍要在前景畫面完成；背景只會語音提醒偏離
- 語音輸入（麥克風）在 App 內可能不支援，請打字或用最愛
- 地圖圖磚、搜尋、路線規劃仍需網路
- 免費簽名最多同時 3 個側載 App（含 SideStore 本身）

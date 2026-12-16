# HealthTestApp（自己測試版）

日期：2026-12-16
用途：老闆自己先測試，不上架、不作醫療診斷。

## 這一版做什麼

- 心跳：讀取 Apple Watch／HealthKit 最新心率；也可手指覆蓋後鏡頭＋閃光燈，用相機 PPG 估算心率。
- 呼吸率：讀取 Apple Watch 睡眠呼吸率（需開啟睡眠追蹤並戴錶睡覺）；也可手動點按計數估算。
- 血壓：目前沒有藍牙血壓計，所以先手動輸入收縮壓／舒張壓／脈搏，存入 HealthKit 與 APP 歷史紀錄。若之後有一般血壓計，可再加 OCR 讀螢幕；若買藍牙血壓計，再加自動傳入。
- 歷史紀錄：本機保存手動血壓紀錄。

重要：相機心率與手動呼吸計數是估算／紀錄工具，不是醫療器材。血壓數值必須來自合格血壓計，不能靠手機感測器猜測。

## 需要的設備

- iPhone（真機，相機 PPG 不能只靠模擬器）
- Apple Watch（提供心率與睡眠呼吸率）
- Mac + Xcode（編譯、簽章、安裝到 iPhone）
- 免費 Apple 帳號可先用 Personal Team 安裝到自己的 iPhone，約 7 天到期需重新安裝；若 HealthKit 簽章被免費帳號擋下，或要 TestFlight／上架，就需要付費 Apple Developer Program。

## 沒有 Mac 時：雲端編譯檢查

Xcode 與 iOS Simulator 只在 macOS 上執行，Linux／Windows 不能直接編譯 iOS APP。本專案已附 GitHub Actions workflow（`.github/workflows/ios-simulator-build.yml`）：把本資料夾推上 GitHub 後，在 Actions 手動執行 `iOS Simulator Build`，雲端 macOS runner 會編譯模擬器版並產出 `HealthTestApp-simulator.zip`。這能驗證程式可編譯，也可上傳到 Appetize 等雲端模擬器看介面；但模擬器沒有真實相機、閃光燈與 Apple Watch 資料，心率 PPG 與 HealthKit 仍需在真實 iPhone 13 上測試。模擬器版不能直接安裝到實體 iPhone。

## 在 Mac 上開啟

1. 安裝 Xcode，並在 Xcode > Settings > Accounts 登入 Apple 帳號。
2. 安裝 XcodeGen：`brew install xcodegen`
3. 在本資料夾執行：`xcodegen generate`
4. 開啟 `HealthTestApp.xcodeproj`
5. 選 HealthTestApp target > Signing & Capabilities，Team 選你的 Personal Team；Bundle Identifier 若衝突，改成你自己的唯一名稱。
6. iPhone 連接 Mac，開啟 Developer Mode（設定 > 隱私權與安全性 > 開發者模式），在 Xcode 選你的 iPhone 後按 Run。
7. 第一次開啟若顯示未受信任的開發者，到 iPhone 設定 > 一般 > VPN 與裝置管理，信任你的開發者憑證。
8. APP 內允許相機與 HealthKit 權限。

## 測試方法

1. 心率：靜坐 5 分鐘後，先看 Apple Watch 心率，再用相機 PPG 量 30 秒，記錄兩者差異；重複 3 次。iPhone 13 有兩個後鏡頭，程式已指定下方主鏡頭（Wide，1x），不要用上方超廣角（Ultra Wide，0.5x）；手指要同時輕覆下方主鏡頭與閃光燈，不要用力壓。
2. 呼吸率：戴 Apple Watch 睡一晚，隔天讀取睡眠呼吸率；白天可用手動點按計數 30 秒比對。
3. 血壓：用合格上臂式血壓計量測後手動輸入，確認 HealthKit 與歷史紀錄都有存入。

## 檔案

- `project.yml`：XcodeGen 專案設定
- `HealthTestApp/HealthTestApp.swift`：APP 入口
- `HealthTestApp/ContentView.swift`：主畫面
- `HealthTestApp/HealthKitManager.swift`：HealthKit 讀寫
- `HealthTestApp/CameraPPGManager.swift`：相機 PPG 心率估算
- `HealthTestApp/RecordStore.swift`：本機血壓紀錄

## 下一步待確認

- 老闆目前沒有付費 Apple Developer 帳號；自己測試先用免費 Personal Team 即可。仍待確認：是否有 Mac？
- 是否有一般（非藍牙）血壓計可提供血壓數值？
- Apple Watch 型號與 watchOS 版本（確認睡眠呼吸率可用）。

# Mac 智慧注音（SmartZhuyin）

會**自動判斷你打的是注音還是英文**的 macOS 輸入法——不用一直切換中英，直接打就對了。靈感來自 Windows 上的華碩智慧輸入法，以開源的 [小麥注音 McBopomofo](https://github.com/openvanilla/McBopomofo)（MIT 授權）為基礎修改。

## 特色

- **中英自動判斷**：依注音拼法規則（聲母 → 介音 → 韻母、且為詞庫中合法的讀音開頭）判斷按鍵是注音還是英文。
  - 按空白／Enter 結尾時，若對應的一聲讀音不存在就當英文；`a`、`do`、`no` 等常見字一律英文。
  - 字母接符號鍵、或字母加上不存在的聲調，都判成英文。
  - 已在英文模式時按聲調鍵，會自動從尾巴切出 1–4 鍵當注音（例如英文後面直接接中文）。
- **單按 Shift**：把尚未送出的注音改成英文，判錯時一鍵修正。
- **英文字庫**：系統字典 `/usr/share/dict/words` ＋ 內建科技用語 ＋ 自動學習你打過的英文字。
- **自動同步（一勞永逸，不用手動匯入）**
  - Mac 內建注音學到的詞 → 智慧注音詞庫
  - 「文字替代」（與 iPhone／iCloud 同步）→ 英文按空白／Enter 替換、中文整段按 Enter 替換
  - 只讀取原始資料，不會改動系統檔案；切換到輸入法時自動檢查（有變動才同步）。
- **管理工具「智慧注音.app」**：放在「應用程式」，可安裝／更新／移除輸入法、在 Finder 顯示資料、開關智慧判斷、手動同步。不會有藏在系統裡找不到的東西。
- 與正版小麥注音可同時安裝、互不干擾。

## 安裝（從原始碼編譯）

需要 macOS 13 以上與 Xcode。

```bash
git clone https://github.com/MCkkkjese/Mac-.git SmartZhuyin
cd SmartZhuyin
Manager/build_manager.sh
```

腳本會編譯輸入法本體與管理工具，並把「智慧注音.app」放進 `/Applications`。接著：

1. 打開「應用程式 → 智慧注音」，按「安裝／更新」。
2. 到「系統設定 → 鍵盤 → 輸入方式」加入「智慧注音」。必要時登出再登入一次。

只想編譯、不放進應用程式：`Manager/build_manager.sh --no-copy`（產物在 `~/Library/Caches/SmartZhuyin/Manager/`）。

## 檔案位置

| 東西 | 位置 |
|---|---|
| 管理工具 | `/Applications/智慧注音.app` |
| 輸入法本體 | `~/Library/Input Methods/SmartZhuyin.app` |
| 使用者詞彙、同步來的詞、文字替代、英文學習檔 | `~/Library/Application Support/SmartZhuyin/` |
| 編譯暫存 | `~/Library/Caches/SmartZhuyin/` |

## 專案結構（與上游不同的部分）

| 路徑 | 說明 |
|---|---|
| `Source/Smart/SmartDetector.h` | 中英判斷器（純邏輯，可單獨測試） |
| `Source/Smart/SmartSyllablePrefixes.h` | 合法注音開頭表，由 `gen_prefixes.py` 從詞庫產生 |
| `Source/Smart/SmartSync.swift` | 自動同步（輸入法與管理工具共用） |
| `Source/KeyHandler.mm`、`Source/InputMethodController.swift` | 判斷器接線、單按 Shift 處理 |
| `Manager/` | 管理工具（SwiftUI）與編譯腳本 |
| `McBopomofoTests/SmartZhuyinTests.swift` | 智慧判斷的整合測試 |

## 測試

判斷器單元測試（幾秒跑完）：

```bash
Source/Smart/run_tests.sh
```

完整測試用 `xcodebuild test`。注意：測試宿主與輸入法使用同一個 bundle id，會寫入真實的偏好設定，跑之前請先 `defaults export org.smartzhuyin.inputmethod.SmartZhuyin <備份檔>`，跑完再還原。

## 已知限制

- `mp3` 這類字會被判成注音（ㄩㄣˇ 是合法讀音），需要先單按 Shift 改英文。
- 中英快速切換仍可能偶爾判錯，歡迎回報「按了哪些鍵、想打什麼、實際變成什麼」。

## 授權與致謝

本專案 fork 自 [openvanilla/McBopomofo](https://github.com/openvanilla/McBopomofo)，沿用 MIT 授權（見 `LICENSE.txt`）。小麥注音原本的說明請見 [`README.McBopomofo.markdown`](README.McBopomofo.markdown)，致謝見 `ACKNOWLEDGEMENTS.md`。已停用上游的線上更新檢查，bundle id 改為 `org.smartzhuyin.inputmethod.SmartZhuyin`。

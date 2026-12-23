# ReturnToLC Edge

[English](README.md) | [简体中文](README.zh-Hans.md) | 繁體中文 | [日本語](README.ja.md) | [한국어](README.ko.md)

在 LiveContainer 裡執行 App 時，輕點螢幕邊緣的懸浮側鍵，即可返回 LiveContainer 主畫面。不用開啟多工切換器，也不必設定捷徑。

> 這是由 LiveContainer 載入的非官方 `.dylib` 外掛，並非獨立 App 或 IPA，不會出現在系統主畫面、LiveContainer 本身或未載入它的 App 裡。

## v0.6.0 亮點

* **原生側鍵設定介面**：支援即時預覽與精確數值輸入，可調整 `60%–140%` 側鍵大小及 `30%–100%` 活躍／靜止不透明度。
* **自訂手勢與收起行為**：支援點兩下或長按放開進入設定，可自訂拖曳解鎖、長按與點兩下觸發時間；支援開關閒置自動收起與橫向動態島避讓，並新增收起深度（淺、標準、深）和延遲設定。
* **全域同步與獨立設定**：支援跨 App 全域同步、排除單一 App、全域與獨立設定手動互相覆寫同步，以及分項／全部恢復預設。
* **實驗性截圖與螢幕錄影隱藏**：預設關閉，可在設定中依需求開啟。
* **多語言支援**：支援簡體中文、繁體中文、英語、日語與韓語；優先跟隨 **LiveContainer 主程式的語言設定**，未單獨設定時回退至目前 App／系統語言，其餘語言自動顯示英語。
* **外觀與穩定性**：最佳化 Liquid Glass 與舊版相容模式的外觀、描邊與動態陰影，改進頁面切換、背景恢復、橫向 180° 翻轉與「減少動態效果」適配。

## 版本選擇

前往 [GitHub Releases](https://github.com/Shigz007/ReturnToLC-Edge/releases)，在對應版本的 **Assets** 裡依需求下載 `.dylib` 並存到「檔案」（僅使用外掛不需下載 `Source code`）：

* **`ReturnToLC-Edge.dylib`（完整版）**：包含原生設定介面、外觀與時間調整、跨 App 全域同步及實驗性截圖／錄影隱藏等全部功能。
* **`ReturnToLC-Edge-Lite.dylib`（極簡純淨版）**：不含設定介面、全域同步與截圖隱藏，僅保留輕點立即返回（無點兩下等待延遲）、0.35 秒長按拖曳、3 秒閒置自動收起、橫向避讓、5 語言提示與按 App 儲存位置等核心功能。

## 安裝與載入

先確認目標 App 能在 LiveContainer 正常開啟，且未停用 `TweakLoader`。

1. 開啟 LiveContainer 的 **Tweaks**，點 **「＋」→「New Folder」**，建立新資料夾（例如 `ReturnToLC`）。
2. 進入此資料夾，點 **「＋」→「Import Tweak」**，匯入下載的 `.dylib`。
3. 開啟目標 App 的設定，在 **Tweak Folder** 中選擇剛建立的資料夾。
4. 在系統 App 切換器中完全關閉目標 App，再從 LiveContainer 重新開啟。首次載入時，側鍵預設停靠於螢幕右側。

> **單一 App 與全域載入**：建議先在單一 App 測試。確認正常後，若希望所有允許外掛的容器 App 都顯示側鍵，可將 `.dylib` 移至 `Tweaks` 根目錄。**注意：請勿在根目錄與專用資料夾同時保留兩份，也不要同時載入完整版與極簡版。**
>
> **從舊版 `ReturnToLC.dylib` 升級**：由於檔名變更，匯入新版前請先移除舊的 `ReturnToLC.dylib`，避免同時載入兩份外掛。
>
> **若 `Tweak Folder` 為灰色無法點擊**：請先確認你正在管理主 LiveContainer。共享 App（Shared App）此選項為唯讀，可依 [LiveContainer 官方 Tweaks 指南](https://livecontainer.github.io/docs/guides/tweaks) 暫時切換為私有 App，設定完成後再切回。

## 側鍵使用方式

* **輕點**：請求返回 LiveContainer 主畫面。若跳出系統切換確認，依提示繼續即可。
* **開啟設定（僅完整版）**：預設點兩下側鍵進入設定介面（可在設定中切換為長按放開，也可透過輔助使用自訂動作開啟）。
* **長按並拖曳**：原地按住直到輕微震動（預設 0.35 秒）後繼續按住拖曳。放開時會依位置與速度自動貼邊停靠，預設依 App 獨立儲存位置。
* **只長按、不拖曳**：放開不會觸發返回；未達解鎖時間就明顯滑動，既不會移動側鍵也不會觸發返回。
* **玻璃外觀**：iOS / iPadOS 26 及以上請求 UIKit 原生 Liquid Glass，較舊版本或相容模式則使用系統毛玻璃、動態陰影與自適應描邊。若目標 App 需要開啟「強制 SDK」才能正常執行，保留該設定即可。

## 更新、停用與排查

* **更新**：移除正在載入的舊版 `.dylib`，再匯入新版，完全關閉並重新開啟目標 App（切勿同時載入兩份）。
* **停用**：單一 App 載入時清空其 `Tweak Folder`；全域載入時從 `Tweaks` 根目錄移除外掛檔案。完成後完全關閉並重開目標 App，無需解除安裝 App。
* **沒看到側鍵**：檢查檔案是否匯入正確資料夾、目標 App 是否選中該資料夾、`TweakLoader` 是否啟用，以及是否已徹底關閉並重開。
* **看得到但點不到**：請先等待頁面切換動畫結束。若畫面穩定後仍復現，回報時請附上 iOS 版本、LiveContainer 版本、目標 App 與發生步驟。
* **點了卻沒返回**：側鍵複用 LiveContainer 內建的返回入口，請留意是否被系統切換確認彈窗擋住。

## 測試與建置

* **自行建置**：可直接觸發 GitHub Actions，或在安裝 iPhoneOS 26 及以上 SDK 的 Mac 上執行：
  * 完整版：`bash build.sh`
  * 極簡純淨版：`RTLC_LITE=1 bash build.sh`
  * 產物位於 `out/` 目錄，包含 `arm64` `.dylib` 與 `SHA256SUMS.txt`。

## 致謝與授權條款

* **致謝**：請參閱 [CREDITS.md](CREDITS.md) 了解貢獻者與相關參考專案。
* **授權條款**：ReturnToLC Edge 採用 [GNU AGPL-3.0](https://github.com/Shigz007/ReturnToLC-Edge/blob/main/LICENSE) 授權條款。

# LiveCaptions（mac-subtitle-translator）

**Language / 語言：** [English](README.en.md) | **繁體中文**

LiveCaptions 是一款 macOS 即時字幕與翻譯 App。它會擷取整台 Mac 或指定瀏覽器正在播放的聲音，辨識語音後把原文與譯文顯示在可拖曳、可設定滑鼠穿透的浮動字幕面板上。

## iPhone 測試版（iOS 27 起）

受邀測試者可在 TestFlight 確認 LiveCaptions 1.0（Build 12）。介面支援繁體中文和 English。選影片原文和字幕語言，依提示下載 Apple 語音與翻譯資源。英日交替的影片可選「第二原文（測試）」，由手機分段選擇原文。分享整個螢幕後切回 YouTube，試用雙語或窄版譯文浮窗。手機轉橫時字幕畫格會加寬，也可開啟「固定寬版字幕」。可選 60 秒快測或 30 分鐘發熱測試，回到 App 後可確認寄送效能報告。下方的模型、錄音和安裝說明適用於 Mac。

[手機操作與原理](iOS/README.md) · [Build 12 手機測試清單](iOS/README.md#build-12-手機測試清單) · [30 分鐘實測與英日交替測試](iOS/Benchmarks/README.md)

## 主要功能

- 擷取整台 Mac 的播放音訊，或單獨選取 Chrome、Safari，不需要虛擬音訊驅動程式
- 浮動即時字幕面板，可顯示雙語、只顯示原文或只顯示譯文
- 兩種引擎：
  - **Apple 內建**：SpeechTranscriber + Apple Translation
  - **本機離線**：Cohere Transcribe 2.0 Nano + Hy-MT3-1.8B
- 20 種字幕目標語言；原文語言會依所選引擎自動過濾
- 中英文介面切換，預設跟隨系統語言
- 一鍵跳轉到正確的 macOS 系統設定頁：
  - 翻譯語言下載
  - 螢幕與系統音訊錄製權限
  - 語音辨識權限
- 錄音測試、回放與 Finder 顯示，方便診斷無聲或權限問題
- 狀態列快速操作與完整控制視窗

## 系統需求

- macOS 26.0 或更新版本；目前已在 macOS 27.2.1 驗證
- Apple Silicon Mac（本機離線模型需要 MLX；建議 16 GB 以上記憶體）
- Swift 6 / Xcode 26 或更新版本；目前已在 Xcode 27.3 驗證
- 可播放聲音的 App，例如 Claude Desktop、QuickTime、Chrome 或 Safari
- 只有使用本機離線模型時需要安裝 [`uv`](https://github.com/astral-sh/uv)：

```bash
brew install uv
```

## 下載安裝

**Mac v1.3.0** 支援整台 Mac 收音、音量指示、啟動重試和定稿延遲統計。[更新內容](https://github.com/wenyen-hsu/mac-subtitle-translator/releases/tag/v1.3.0)

不想自己編譯的話，可以直接下載建好的 App：

1. 到 [Releases](https://github.com/wenyen-hsu/mac-subtitle-translator/releases/latest) 下載 `LiveCaptions-macOS.zip`
2. 解壓縮後把 `LiveCaptions.app` 放到 Applications 或桌面
3. **首次開啟**：在 App 圖示上按右鍵 →「打開」→ 再按「打開」

> 目前釋出的版本使用 ad-hoc 簽名（未經 Apple 公證），所以第一次開啟時 macOS 會提示「無法驗證開發者」。用右鍵「打開」的方式啟動一次即可，之後就能正常雙擊開啟。

## 建置


```bash
git clone https://github.com/wenyen-hsu/mac-subtitle-translator.git
cd mac-subtitle-translator
./build.sh
```

完成後 App 位於：

```text
.build/LiveCaptions.app
```

可以複製到桌面或 Applications，例如：

```bash
ditto .build/LiveCaptions.app "$HOME/Desktop/LiveCaptions.app"
open "$HOME/Desktop/LiveCaptions.app"
```

## 第一次使用

1. 在任一 App 播放有聲影片。
2. 開啟 LiveCaptions。
3. 在控制視窗選擇音訊來源、原文語言、字幕語言與顯示模式。
4. 第一次錄音或開始字幕時，macOS 可能要求「螢幕與系統音訊錄製」權限。App 會直接打開對應設定頁；也可以使用控制視窗中的「音訊錄製權限」。
5. 按「開始即時字幕」。

使用 Claude Desktop 或其他播放器時，請選 **音訊來源 → 整台 Mac 音訊**。可以先啟動字幕再播放。Core Audio 直接擷取播放音訊，無需麥克風。請暫停其他播放來源以免混音。受保護的內容可能無聲。

開始即時字幕後，音量條會區分尚未收到音訊、靜音與有聲。啟動 10 秒仍沒有音訊回呼時，可檢查系統音訊錄製權限後按「重試收音」。Apple 模式會依序翻譯定稿，同一句暫稿只保留最新內容。辨識與翻譯秒數從語音區段結尾估算到定稿及送出譯文，略過開始播放前的等待。P95 取最近最多 100 句的翻譯延遲，關閉翻譯時使用辨識延遲。音訊中斷或丟幀會影響估算。

如果翻譯語言包尚未下載，App 會直接跳到「語言與地區 → 翻譯語言」下載頁。下載完成後回到 App 重新開始即可。

## 引擎選擇

### Apple 內建

使用 macOS 的 SpeechTranscriber 與 Translation framework。

優點：

- 不需要下載 1.6 GB 模型
- 和系統語言包管理整合
- Apple 會依語言提供語音辨識資源下載

注意：

- 翻譯是否完全離線，取決於 macOS 翻譯語言與「On-Device Mode」設定。
- Apple Speech 支援的原文語言比 Apple Translation 支援的字幕語言少，因此 App 會自動過濾原文選項。

### 本機離線模型

使用 Cohere Transcribe 2.0 Nano 辨識語音，Hy-MT3-1.8B 進行翻譯。模型第一次下載約 1.6 GB，下載後可離線使用。

在控制視窗選擇「Cohere Nano + Hy-MT3」，然後按「下載模型」。模型會安裝在：

```text
~/Library/Application Support/LiveCaptions/models-v1
```

Python 環境會安裝在：

```text
~/Library/Application Support/LiveCaptions/mlx-v1
```

## 語言支援

### 字幕目標語言

兩種引擎都可以選擇以下 20 種字幕語言：

English、繁體中文、简体中文、日本語、한국어、Français、Deutsch、Español、Italiano、Português (Brasil)、हिन्दी、العربية、Nederlands、Polski、Tiếng Việt、Bahasa Indonesia、Русский、ไทย、Türkçe、Українська

### Apple 內建可辨識的原文語言

English、繁體中文、简体中文、日本語、한국어、Français、Deutsch、Español、Italiano、Português (Brasil)、हिन्दी

### 本機離線模型可辨識的原文語言

English、繁體中文、简体中文、日本語、한국어、Français、Deutsch、Español、Italiano、Português (Brasil)、العربية、Nederlands、Polski、Tiếng Việt

繁體中文與简体中文在語音上都是 Mandarin；這兩個原文選項主要影響字幕文字以繁體或簡體呈現。切換引擎時，如果原本選擇的原文語言不支援，App 會自動退回 English。

## 錄音診斷

控制視窗底部的狀態列選單提供：

- 查看發聲程序
- 開始錄音
- 停止並存檔
- 回放錄音
- 在 Finder 顯示

錄音會暫存在：

```text
~/Library/Application Support/LiveCaptions/Recordings
```

如果錄音接近靜音，請確認：

- 影片確實有聲音且未暫停
- 音訊來源正確。使用 Claude Desktop 等其他 App 時，請選「整台 Mac 音訊」
- 已允許系統音訊錄製權限
- 內容不是受 DRM 或其他保護機制限制的音訊

## 常見問題

### 為什麼 Safari 可能錄到其他 App？

Safari 與部分 WebKit App 共用音訊程序。選擇 Safari 時，請先暫停其他 WebKit App 的播放。

### 為什麼重新建置後權限消失？

`build.sh` 目前使用 ad-hoc 簽名，開發用途方便，但部分 macOS 權限可能把不同簽章視為不同二進位。若經常重新建置，可以改用固定的 Apple Development 簽名身分。

### 翻譯語言已下載，但仍沒有翻譯？

請確認：

- 「顯示」不是「只顯示原文」
- 原文與字幕不是同一種語言
- 對應語言包已在系統設定中完成下載
- Apple 翻譯支援該語言組合；必要時可改用本機離線模型

## 開發

執行測試：

```bash
swift test
```

重新建置 App：

```bash
./build.sh
```

主要結構：

```text
Sources/CaptureCore/       可測試的語言、引擎與音訊核心邏輯
Sources/LiveCaptions/      App、控制視窗、字幕面板、系統設定跳轉與模型管理
Models/                    本機模型安裝與 Python worker
Tests/CaptureCoreTests/    Swift Testing 測試
```

## 隱私

- 預設只擷取 Chrome。「整台 Mac 音訊」會混合所有可擷取的播放聲音，包含其他 App 和通知。
- 錄音診斷檔只存放在本機 Application Support。
- 本機離線模型下載完成後，語音辨識與翻譯不需要送到外部服務。
- Apple 內建引擎使用系統 framework；翻譯是否使用裝置端處理，取決於 macOS 的翻譯隱私與語言包設定。

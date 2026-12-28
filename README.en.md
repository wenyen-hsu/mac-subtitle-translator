# LiveCaptions (mac-subtitle-translator)

**Language / 語言：** **English** | [繁體中文](README.md)

LiveCaptions is a macOS live-captioning and translation app. It captures audio from all Mac apps or a selected browser, transcribes it, and shows the original text and translation in a movable floating caption panel that can optionally ignore mouse events.

## iPhone beta (iOS 27 or later)

Invited testers can check for LiveCaptions 1.0 (build 12) in TestFlight. Choose English or Traditional Chinese for the interface, select the spoken and target languages, then download the required Apple speech and translation resources. For alternating English and Japanese, enable “Second language (beta)” to select between the two on device. Share the entire screen and switch to YouTube for bilingual or compact translation-only captions. Caption frames widen in landscape. Enable “Always use wide captions” before starting Picture in Picture to keep that layout. Run a 60-second check or a 30-minute thermal test and review the performance report before sending. The model, recording and installation instructions below apply to Mac.

[How it works](iOS/README.md) · [Build 12 test checklist in Traditional Chinese](iOS/README.md#build-12-手機測試清單) · [30-minute device results and mixed-language tests (Chinese)](iOS/Benchmarks/README.md)

## Features

- Captures all Mac playback or a selected browser (Chrome or Safari) without a virtual audio driver
- Floating live captions with bilingual, original-only, or translation-only display modes
- Two engines:
  - **Apple built-in**: SpeechTranscriber + Apple Translation
  - **Offline on-device**: Cohere Transcribe 2.0 Nano + Hy-MT3-1.8B
- 20 target caption languages; source languages are filtered automatically for the selected engine
- Chinese/English UI language toggle, following the system language by default
- One-click navigation to the correct macOS System Settings page:
  - Translation language downloads
  - Screen & System Audio Recording permission
  - Speech Recognition permission
- Recording probe, playback, and Finder reveal tools for diagnosing silent captures and permission problems
- Both a status-bar menu and a full control window

## Requirements

- macOS 26.0 or later; currently verified on macOS 27.2.1
- Apple Silicon Mac (MLX is required for the offline model; 16 GB RAM or more is recommended)
- Swift 6 / Xcode 26 or later; currently verified with Xcode 27.3
- An audio source such as Claude Desktop, QuickTime, Chrome or Safari
- [`uv`](https://github.com/astral-sh/uv), only when using the offline model:

```bash
brew install uv
```

## Download and install

**Mac v1.3.0** adds system audio capture, a level meter, startup retry and final-caption timing. [Release notes](https://github.com/wenyen-hsu/mac-subtitle-translator/releases/tag/v1.3.0)

If you do not want to compile it yourself, download the prebuilt app:

1. Download `LiveCaptions-macOS.zip` from [Releases](https://github.com/wenyen-hsu/mac-subtitle-translator/releases/latest)
2. Unzip it and move `LiveCaptions.app` to Applications or your Desktop
3. **First launch**: right-click the app icon → **Open** → **Open** again

> The released build is ad-hoc signed (not notarized by Apple), so macOS will warn that the developer cannot be verified on first launch. Opening it once via right-click → Open is enough; afterwards it opens normally with a double-click.

## Build


```bash
git clone https://github.com/wenyen-hsu/mac-subtitle-translator.git
cd mac-subtitle-translator
./build.sh
```

The app is created at:

```text
.build/LiveCaptions.app
```

You can copy it to the Desktop or Applications, for example:

```bash
ditto .build/LiveCaptions.app "$HOME/Desktop/LiveCaptions.app"
open "$HOME/Desktop/LiveCaptions.app"
```

## First use

1. Play video or audio in any app.
2. Open LiveCaptions.
3. Choose the audio source, source language, caption language, and display mode in the control window.
4. The first time you record or start captions, macOS may ask for Screen & System Audio Recording permission. The app opens the corresponding settings page directly; you can also use the “Audio Recording Permission” button in the control window.
5. Click “Start Live Captions”.

For Claude Desktop and other players, select **Audio Source → All Mac Audio**. You can start captions before playback. Core Audio taps the output directly without using the microphone. Pause other audio to avoid mixing voices. Protected content may be silent.

The live meter distinguishes missing audio, silent buffers and sound. If no audio callback arrives within 10 seconds, check the system audio recording permission and select **Retry capture**. Apple mode translates final phrases in order and keeps only the latest draft. Speech and translation times estimate the delay from the end of each speech segment to final recognition and delivery of the translation. P95 uses the last 100 translations, or recognition results in original-only mode. Dropped audio can skew the estimate.

If a translation language pack is missing, the app jumps directly to System Settings → General → Language & Region → Translation Languages. Return to the app after the download finishes and start captions again.

## Engines

### Apple built-in

Uses the macOS SpeechTranscriber and Translation frameworks.

Advantages:

- No 1.6 GB model download
- Integrated with macOS language-pack management
- Apple speech assets can be downloaded automatically when needed

Notes:

- Whether translation is fully on-device depends on the macOS translation language and “On-Device Mode” settings.
- Apple Speech supports fewer source languages than Apple Translation supports as target languages, so LiveCaptions filters the source list automatically.

### Offline on-device model

Uses Cohere Transcribe 2.0 Nano for speech recognition and Hy-MT3-1.8B for translation. The first download is approximately 1.6 GB; after installation, recognition and translation can run offline.

Choose “Cohere Nano + Hy-MT3” in the control window, then click “Download Models”. Models are installed in:

```text
~/Library/Application Support/LiveCaptions/models-v1
```

The Python environment is installed in:

```text
~/Library/Application Support/LiveCaptions/mlx-v1
```

## Language support

### Target caption languages

Both engines support these 20 target languages:

English, 繁體中文, 简体中文, 日本語, 한국어, Français, Deutsch, Español, Italiano, Português (Brasil), हिन्दी, العربية, Nederlands, Polski, Tiếng Việt, Bahasa Indonesia, Русский, ไทย, Türkçe, Українська

### Source languages supported by Apple built-in recognition

English, 繁體中文, 简体中文, 日本語, 한국어, Français, Deutsch, Español, Italiano, Português (Brasil), हिन्दी

### Source languages supported by the offline model

English, 繁體中文, 简体中文, 日本語, 한국어, Français, Deutsch, Español, Italiano, Português (Brasil), العربية, Nederlands, Polski, Tiếng Việt

Traditional Chinese and Simplified Chinese are both Mandarin as spoken languages; the two source options primarily control whether transcripts are presented in traditional or simplified characters. If the selected source language is unavailable after switching engines, LiveCaptions automatically falls back to English.

## Recording diagnostics

The status-bar menu includes tools to:

- Inspect currently playing audio processes
- Start recording
- Stop and save
- Replay a recording
- Reveal the recording in Finder

Diagnostic recordings are stored in:

```text
~/Library/Application Support/LiveCaptions/Recordings
```

If a recording is nearly silent, check that:

- The media is audible and not paused
- The correct audio source is selected. Use “All Mac Audio” for apps such as Claude Desktop.
- Screen & System Audio Recording permission is enabled
- The audio is not protected by DRM or another content-protection mechanism

## Troubleshooting

### Why can Safari capture audio from other apps?

Safari and some WebKit apps share audio processes. When Safari is selected, pause playback in other WebKit apps first.

### Why does permission disappear after rebuilding?

`build.sh` currently uses ad-hoc signing, which is convenient for development. Some macOS permission records may treat differently signed binaries as different apps. If you rebuild frequently, use a stable Apple Development signing identity instead.

### The translation language is downloaded, but no translation appears

Check that:

- Display mode is not “original only”
- The source and target languages are not the same
- The language pack has completely finished downloading in System Settings
- Apple Translation supports that language pair; if necessary, try the offline model instead

## Development

Run tests:

```bash
swift test
```

Rebuild the app:

```bash
./build.sh
```

Project layout:

```text
Sources/CaptureCore/       Testable language, engine, and audio core logic
Sources/LiveCaptions/      App, control window, caption panel, settings links, and model management
Models/                    Offline-model installer and Python worker
Tests/CaptureCoreTests/    Swift Testing tests
```

## Privacy

- The default source is Chrome. “All Mac Audio” mixes all capturable playback, including notifications and other apps.
- Diagnostic recordings remain in the local Application Support folder.
- After the offline models are downloaded, speech recognition and translation do not need to be sent to an external service.
- The Apple built-in engine uses system frameworks. Whether translation is processed on-device depends on macOS translation privacy and language-pack settings.

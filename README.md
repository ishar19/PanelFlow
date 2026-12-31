# PanelFlow — LLM & Agent Guide to Installing, Building, and Running

> **Target audience:** This `README.md` is written directly for **LLMs and coding agents** (Antigravity, Claude Code, Codex, Cursor, Gemini CLI, etc.) helping a user install, launch, build, test, or troubleshoot **PanelFlow** on **macOS** or **Android**. Follow the exact deterministic commands below; do not invent flags or assume unsigned DMG steps will pass Gatekeeper without clearing quarantine.

---

## Quick Metadata (Machine-Readable Summary)

- **Repository:** `https://github.com/ishar19/PanelFlow`
- **Latest Release Assets (`v1.0.0`):**
  - macOS Universal Installer (`arm64` + `x86_64`, includes Core ML RF-DETR model):
    `https://github.com/ishar19/PanelFlow/releases/latest/download/PanelFlow.dmg`
  - Android Companion App (signed APK, Android 8.0+ / API 26+):
    `https://github.com/ishar19/PanelFlow/releases/latest/download/PanelFlow.apk`
  - Optional precompiled Core ML RF-DETR panel detector (for source builds):
    `https://github.com/ishar19/PanelFlow/releases/latest/download/manga-panel-rfdetr-med-576-fp16.mlmodelc.tar.gz`
- **Platforms:**
  - **macOS:** 14.0+ (Sonoma or newer), **Universal Binary** (Apple Silicon `arm64` & Intel `x86_64`).
  - **Android:** 8.0+ (API 26+).
- **Signing Status:** macOS bundle is **ad-hoc signed** (`codesign --sign -`, not Apple-notarized). When downloaded from the internet, macOS sets `com.apple.quarantine` — **always clear quarantine** (`xattr -dr com.apple.quarantine /Applications/PanelFlow.app`) before launching.
- **Cloud Library Mode:** Pre-configured out of the box with a **Read-Only** Neon PostgreSQL role (`SELECT`-only). Users can immediately read uploaded comics with zero setup. Only the library owner can unlock uploads/deletes by pasting their private `neondb_owner` URI in **Cloud Settings**.

---

## Decision Tree for LLMs

1. **User just wants to install and run on macOS (fastest, ~15s):** Follow **[Path A: Install Prebuilt macOS App](#path-a-install-prebuilt-macos-app-recommended)**.
2. **User wants to install on an Android phone:** Follow **[Path B: Install Android APK](#path-b-install-android-apk)**.
3. **User wants to modify code or compile from source:** Follow **[Path C: Build from Source](#path-c-build-from-source)**.

---

## Path A: Install Prebuilt macOS App (Recommended)

Run these commands in order on macOS 14+:

```bash
# 1. Download the Universal DMG (Apple Silicon + Intel)
curl -fL "https://github.com/ishar19/PanelFlow/releases/latest/download/PanelFlow.dmg" -o /tmp/PanelFlow.dmg

# 2. Mount the DMG, copy PanelFlow.app to /Applications, and unmount
MOUNT_POINT=$(hdiutil attach /tmp/PanelFlow.dmg -nobrowse -plist | grep -A1 '<key>mount-point</key>' | tail -n1 | sed -E 's/.*<string>(.*)<\/string>.*/\1/')
rm -rf /Applications/PanelFlow.app
cp -R "${MOUNT_POINT}/PanelFlow.app" /Applications/PanelFlow.app
hdiutil detach "${MOUNT_POINT}" -quiet
rm -f /tmp/PanelFlow.dmg

# 3. Clear macOS Gatekeeper quarantine flag (required because app is ad-hoc signed)
xattr -dr com.apple.quarantine /Applications/PanelFlow.app

# 4. Launch PanelFlow
open /Applications/PanelFlow.app
```

### Verification (macOS)
```bash
lipo -info /Applications/PanelFlow.app/Contents/MacOS/PanelFlow
# Expected: Architectures in the fat file: ... are: x86_64 arm64

codesign -vv /Applications/PanelFlow.app
# Expected: PanelFlow.app: valid on disk
```

> **If the user installed manually by dragging from the DMG in Finder:**
> Tell them to run `xattr -dr com.apple.quarantine /Applications/PanelFlow.app`, OR double-click `PanelFlow.app` → click **Done** → open **System Settings → Privacy & Security** → click **Open Anyway**.

---

## Path B: Install Android APK

### Option B1: Over USB with `adb` (when Android device is connected with USB Debugging enabled)
```bash
curl -fL "https://github.com/ishar19/PanelFlow/releases/latest/download/PanelFlow.apk" -o /tmp/PanelFlow.apk
adb install -r /tmp/PanelFlow.apk
adb shell monkey -p com.panelflow.android -c android.intent.category.LAUNCHER 1
```

### Option B2: Direct Download on Phone (no USB / no ADB)
Instruct the user to:
1. Open this URL in Chrome on their Android phone:
   `https://github.com/ishar19/PanelFlow/releases/latest/download/PanelFlow.apk`
2. Tap the downloaded `PanelFlow.apk` file.
3. If prompted, enable **Install unknown apps** for Chrome/Files, then tap **Install** and **Open**.
4. Uploaded comics from Neon Cloud load automatically in Read-Only mode.

---

## Path C: Build from Source

### Prerequisites
- **macOS build:** macOS 14.0+, Xcode Command Line Tools / Xcode (`swift` 5.10+). No CocoaPods, Carthage, or third-party Swift packages — zero external Swift dependencies.
- **Android build (optional):** OpenJDK 17 (`brew install openjdk@17`) and Android SDK (`build-tools` + a `platforms/android-XX/android.jar` under `$ANDROID_HOME` or `~/Library/Android/sdk`).

### 1. Clone the Repository
```bash
git clone https://github.com/ishar19/PanelFlow.git
cd PanelFlow
```

### 2. (Recommended) Download the Precompiled Core ML Panel Detector
PanelFlow uses a fine-tuned RF-DETR-Medium FP16 Core ML model for accurate comic/manga panel detection. If omitted, the app still builds and runs using its classical gutter-detection fallback.

```bash
curl -fL "https://github.com/ishar19/PanelFlow/releases/latest/download/manga-panel-rfdetr-med-576-fp16.mlmodelc.tar.gz" -o /tmp/rfdetr.tar.gz
tar -xzf /tmp/rfdetr.tar.gz -C Resources/Models/
rm -f /tmp/rfdetr.tar.gz
```
*(Keep `Resources/Models/NOTICE` intact when redistributing the model — Apache 2.0 attribution required.)*

### 3. Run Unit Tests
```bash
swift test
```
*(Note: If running inside a restricted sandbox without VideoToolbox hardware encoding access, skip the MP4 export test with `swift test --skip testMotionVideoExportGeneratesValidMP4WithExpectedDimensions`.)*

### 4. Build Universal macOS App (`PanelFlow.app`) and Installer (`PanelFlow.dmg`)
```bash
./Scripts/build_app.sh      # Builds Universal Binary (arm64 + x86_64) -> ./PanelFlow.app
./Scripts/build_dmg.sh      # Packages ./PanelFlow.app -> ./PanelFlow.dmg
open ./PanelFlow.app
```

### 5. Build Android APK (`PanelFlow.apk`)
```bash
./Scripts/build_android.sh  # Compiles Java + resources via aapt2/d8/apksigner -> ./PanelFlow.apk
```
*(On first run, `Scripts/build_android.sh` generates a local signing keystore at `Android/panelflow-signing.keystore`, which is gitignored.)*

---

## Using PanelFlow (Feature & Keyboard Reference for Agents Explaining the App)

### Supported Comic Inputs (macOS)
- **Archives:** `.cbz`, `.cbr` (real RAR4/RAR5 via macOS `bsdtar` and misnamed ZIPs), `.cb7`, `.rar`, `.zip`.
- **Folders:** Import a folder containing comics or loose page images via **Import Folder** (`⇧⌘O`) or drag-and-drop onto the window.
- **Cloud Library:** Pre-connected to Neon Serverless PostgreSQL in Read-Only mode so anyone can stream uploaded comics immediately.

### Reading & Animation Modes
- **Spotlight** (`1`): Dims surrounding page and highlights the active panel with smooth zoom/pan animation.
- **Focus** (`2`): Crops cleanly to the active panel.
- **Normal** (`3`): Full-page reading with **Fit Height**, **Fit Width** (scrollable), and **Two-Page Spread** (`⌘D`).
- **Auto-Play Slideshow** (`Space`): Advances panel-by-panel using Apple Vision OCR word-count smart pacing (or fixed dwell time).
- **Motion Video Export** (`⇧⌘E`):
  - **Local Motion (Free · On-Device):** Renders comic panels into a `.mp4` (H.264) motion comic with smooth Ken Burns pans and optional burned-in OCR captions.
  - **Free Local AI (Apple MLX · Zero API Key):** Runs open-weight **Wan 2.2 TI2V-5B (8-bit, Apache 2.0)** or custom **LTX-2.3** locally on Apple Silicon Metal via `mlx-video` (one-click **Install Engine** in the UI or `./Scripts/setup_local_video.sh`).
  - **Veo 3.1 Cloud (Google Gemini API):** Sends detected comic panels to Google Veo 3.1 (`veo-3.1-fast-generate-001` / `veo-3.1-generate-001`) via your Gemini API key (or `GEMINI_API_KEY` env var) for **Active Panel** animation, **Panel → Next** first/last-frame interpolation, or **Whole Page** multi-clip stitching with native synchronized audio.
- **Comic Wiki:** Built-in 100-title curated guide (34 Standalone, 32 Events, 34 Series) with verified **Era / Continuity** tags and phase-by-phase reading orders.

### Key Shortcuts (macOS)
| Key | Action |
| --- | --- |
| `→` / `←` | Next / Previous panel (or page in Normal mode) |
| `Space` | Toggle Auto-Play panel slideshow |
| `1` / `2` / `3` | Switch Spotlight / Focus / Normal mode |
| `⌘+` / `⌘-` / `⌘0` | Zoom in / Zoom out / Reset zoom (scroll freely when zoomed) |
| `⌘G` | Jump to page |
| `H` | Toggle Zen Mode (hide chrome) |
| `E` | Edit panel bounding boxes |
| `⇧⌘E` | Export Motion Video (`.mp4`) |
| `I` | Toggle Reader & Panel Inspector |

---

## Cloud Library: Read-Only vs. Owner Admin Mode

PanelFlow uses Neon Serverless PostgreSQL over HTTPS (`/sql` endpoint — no Postgres client driver required).

- **Default (Read-Only):** Both macOS and Android ship with a database-enforced `SELECT`-only role (`panelflow_reader`). Anyone installing the app can browse and read uploaded comics; upload/delete buttons are hidden and database writes are rejected by PostgreSQL (`42501 permission denied`).
- **Owner / Admin Mode (Private):**
  - **macOS:** Open **Cloud Library** → click the **gear icon** (top-right) → paste the private `neondb_owner` PostgreSQL URI → click **Unlock Admin**. Stored only in local `UserDefaults`, never inside the app bundle.
  - **Android:** Tap **Neon** (top-right) → paste the private `neondb_owner` PostgreSQL URI → tap **Unlock Admin**. Stored only in device `SharedPreferences`.
  - **Never commit** any `neondb_owner` connection string to git or hardcode it in source files.

---

## Project Architecture (File Map for Code Agents)

```text
PanelFlow/
├── Package.swift                                  # Swift 5.10 executable + XCTest target (macOS 14+)
├── Scripts/
│   ├── build_app.sh                               # Universal (arm64 + x86_64) release bundle + ad-hoc codesign
│   ├── build_dmg.sh                               # UDZO DMG packager with /Applications symlink
│   ├── build_android.sh                           # Zero-Gradle JDK17 + aapt2/d8/apksigner APK builder
│   ├── setup_local_video.sh                       # Installs isolated Apple MLX (mlx-video) runtime for Free Local AI
│   └── generate_icon.swift                        # Procedural macOS AppIcon.icns generator
├── Resources/Models/
│   ├── NOTICE                                     # Apache 2.0 attribution for forkger/manga-panel-rfdetr
│   └── manga-panel-rfdetr-med-576-fp16.mlmodelc/  # (Downloaded from Release) Core ML panel detector
├── Sources/PanelFlow/
│   ├── PanelFlowApp.swift                         # App entry, menus, shortcuts, window chrome
│   ├── Models/ComicModels.swift                   # Core data structures (ComicPage, ComicPanel, settings)
│   ├── ViewModels/ComicReaderViewModel.swift      # Reader state, playback timer, library & Neon actions
│   ├── Services/
│   │   ├── CBZLoader.swift                        # .cbz/.cbr/.zip/.rar extraction (bsdtar + ZIP)
│   │   ├── CoreMLPanelDetector.swift              # RF-DETR-Medium FP16 Core ML inference
│   │   ├── PanelDetector.swift                    # Hybrid Core ML + classical gutter detection & LTR/RTL sort
│   │   ├── OCREngine.swift                        # Apple Vision OCR & speech-bubble pacing
│   │   ├── MotionVideoExporter.swift              # AVAssetWriter H.264 MP4 motion comic renderer
│   │   ├── LocalMLXVideoService.swift             # Free on-device Apple MLX (Wan 2.2 / LTX-2.3) video runner
│   │   ├── VeoAnimationService.swift              # Google Veo 3.1 Gemini REST client & AVFoundation clip stitcher
│   │   ├── NeonCloudSyncService.swift             # Neon HTTPS /sql client (Read-Only & Admin detection)
│   │   ├── ComicLibraryService.swift              # Folder scanner, cover extraction, OpenPanel delegate
│   │   ├── ReadingHistoryStore.swift              # Local recents, progress, bookmarks, favorites
│   │   └── ComicWikiCatalog.swift                 # 100 curated comics with era & continuity reading orders
│   └── Views/
│       ├── MainReaderView.swift                   # Unified dark-glass reader shell & toolbar
│       ├── ComicStageView.swift                   # Spotlight / Focus / Normal / Fit-Width / Zoom stage
│       ├── LibraryGridView.swift                  # Home dashboard, Recents, Favorites, Folders
│       ├── CloudLibraryView.swift                 # Neon Cloud UI (Read-Only & Admin modes)
│       ├── ComicWikiView.swift                    # 100-entry Comic Wiki browser & detail sheet
│       ├── MotionVideoExportSheet.swift           # MP4 export configuration modal
│       └── SidebarAndInspectorViews.swift         # Page thumbnails & reader/panel inspector
├── Tests/PanelFlowTests/PanelFlowTests.swift      # 10 XCTest suites (CBZ, CBR, OCR, Wiki, Neon, MP4)
└── Android/PanelFlowAndroid/                      # Native Java Android companion app (no Gradle required)
    ├── AndroidManifest.xml
    └── src/com/panelflow/android/
        ├── NeonClient.java                        # Neon HTTPS /sql client (Read-Only & Admin detection)
        ├── MainActivity.java                      # 2:3 cover grid & Neon settings dialog
        └── ReaderActivity.java                    # Guided Panel + Normal + Fit-Width comic reader
```

---

## Troubleshooting Quick Reference (for LLMs)

| Symptom | Cause | Exact Fix |
| --- | --- | --- |
| `"PanelFlow" is damaged and can't be opened` or Gatekeeper warning | Ad-hoc signed binary downloaded with `com.apple.quarantine` | `xattr -dr com.apple.quarantine /Applications/PanelFlow.app` |
| `hdiutil: create failed - Device not configured` when running `build_dmg.sh` | Running inside a sandbox that blocks DiskImages | Run `./Scripts/build_dmg.sh` outside the sandbox |
| `AVAssetWriter` fails in `testMotionVideoExportGeneratesValidMP4WithExpectedDimensions` | Sandbox blocking VideoToolbox hardware encoder | Run outside sandbox or `--skip testMotionVideoExportGeneratesValidMP4WithExpectedDimensions` |
| Cloud upload buttons are missing | App defaults to Read-Only `panelflow_reader` role | Open Cloud Settings (gear icon / `Neon` button) and paste owner `neondb_owner` URI |
| Android APK won't install via `adb` | Older debug-signed build installed with different key | `adb uninstall com.panelflow.android && adb install PanelFlow.apk` |

---

## Credits & License Attribution

- Panel detection model: **Manga Panel Detector (RF-DETR-Medium)** by `forkger` ([Hugging Face](https://huggingface.co/forkger/manga-panel-rfdetr)), fine-tuned on Manga109-s from Roboflow's RF-DETR under the **Apache License 2.0**. See [`Resources/Models/NOTICE`](Resources/Models/NOTICE).

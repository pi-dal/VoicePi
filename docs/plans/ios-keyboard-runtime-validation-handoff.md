# VoicePi iOS v2.0 — Runtime Validation & Physical-Device Handoff

> **For:** Maintainer / QA Engineer with Xcode 26/27 + Apple Developer signing + physical iPhone (iOS 18.0+)
> **Architecture:** 3-Target Background Warm Session + Live Activity / ControlWidget + Four-Mode Zero-Jump Keyboard (`Sunny & Moonlight Native`)
> **Last updated:** 2026-12-16
> **Status legend:**
> - ✅ `verified on macOS + iOS 27 Simulator` — executed and verified locally (unit tests, XcodeGen build, embedded bundles, and Simulator screenshots)
> - 📱 `requires physical iPhone + signing` — depends on real audio hardware, AirPods/Bluetooth routing, SpringBoard Live Activities, Control Center / Action Button `AudioRecordingIntent`, real third-party host apps (WeChat/Safari/Notes), or TestFlight code signing

---

## 1. Architecture & Target Map (v2.0)

`ios/VoicePiKeyboard/project.yml` (XcodeGen, iOS 18.0+, Swift 6.0 strict concurrency) generates `VoicePiKeyboard.xcodeproj` and all target `Info.plist` files across three app/extension bundles, one shared Swift package, and one host-hosted unit test target:

| Target / Package | Bundle ID | Role & Key Capabilities |
|---|---|---|
| `VoicePiApp` | `com.voicepi.VoicePiApp` | Host container app: `WarmAudioSessionManager` (`AVAudioSession` + `AVAudioEngine`), ASR/LLM streaming, `LiveActivityCoordinator`, `HistoryStore`, `SharedLexiconStore`, 4-tab Sunny/Moonlight UI + Onboarding. Capabilities: `UIBackgroundModes: [audio]`, App Group `group.com.voicepi.shared`, URL scheme `voicepi://`, `NSSupportsLiveActivities`, `NSSupportsLiveActivitiesFrequentUpdates`, `NSMicrophoneUsageDescription`. |
| `VoicePiKeyboardExtension` | `com.voicepi.VoicePiApp.VoicePiKeyboardExtension` | Four-mode zero-jump keyboard (Chinese Pinyin + English QWERTY + Greek Phonetic/Alphabetical + Voice Overlay). **Zero audio hardware / zero network calls**; `< 25 MB` RSS budget; bundled `pinyin_compact.json` (~97 KB). Capabilities: `com.apple.keyboard-service`, `RequestsOpenAccess = true`, App Group `group.com.voicepi.shared`. |
| `VoicePiLiveActivityExtension` | `com.voicepi.VoicePiApp.VoicePiLiveActivityExtension` | WidgetKit extension: Dynamic Island (compact/minimal/expanded) & Lock Screen Live Activity (`VoicePiSessionAttributes`), interactive `StopRecordingLiveIntent` & `EndWarmSessionLiveIntent`, plus iOS 18 `ControlWidgetToggle` (`VoicePiSessionControlWidget` / `ToggleWarmVoiceSessionIntent: SetValueIntent, AudioRecordingIntent, LiveActivityIntent`). Capabilities: `com.apple.widgetkit-extension`, App Group `group.com.voicepi.shared`. |
| `Packages/VoicePiCore` | Local SwiftPM package | Shared pure-Swift ASR clients (Aliyun / Volcengine / OpenAI-compatible), LLM refinement, API verification, Profile Library + 5-slot Active Set, `HistoryStore`, `SharedLexiconStore`, `VoicePhraseExtractor`, Darwin/App Group IPC (`AppGroupIPCStore`, `DarwinNotificationBridge`, `WarmSessionStateMachine`), and 4-mode keyboard engine (`PinyinSegmenter`, `PinyinCandidateEngine`, `GreekPhoneticLayout`, `KeyboardModeController`). |
| `VoicePiAppTests` | `com.voicepi.VoicePiAppTests` | Host-app XCTest bundle covering `VoicePiThemeContractTests` (Sunny/Moonlight token resolution, WCAG AA ≥ 4.5:1, static raw-color guard), `WarmAudioSessionManagerTests`, `WarmSessionRegressionTests`, and `AppStateWorkflowTests`. |

---

## 2. Already Verified Locally (macOS + Xcode 27.0 Simulator)

| Verification Gate | Status | Evidence |
|---|---|---|
| `Packages/VoicePiCore` unit tests (`swift test --package-path Packages/VoicePiCore`) | ✅ | **74/74 passed, 0 failures** (36 `VoicePiCoreTests` + 19 `VoicePiIPCTests` + 5 `VoicePiIPCQueueAndRestartTests` + 14 `VoicePiKeyboardEngineTests`), 0 warnings |
| `xcodegen generate --spec ios/VoicePiKeyboard/project.yml` | ✅ | Generates `VoicePiKeyboard.xcodeproj` and all 4 `Info.plist` files deterministically |
| Full 3-target Simulator build + `VoicePiAppTests` (`xcodebuild -scheme VoicePiApp ... test`) | ✅ | All 6 targets compile with 0 Swift/Clang warnings under Swift 6 strict concurrency; **21/21 `VoicePiAppTests` passed, 0 failures** (5 `AppStateWorkflowTests` + 4 `VoicePiThemeContractTests` + 6 `WarmAudioSessionManagerTests` + 6 `WarmSessionRegressionTests`) |
| Embedded extension & resource verification | ✅ | Confirmed `VoicePiApp.app/PlugIns/VoicePiKeyboardExtension.appex` (including `pinyin_compact.json`, 99,133 bytes / 97 KB) and `VoicePiLiveActivityExtension.appex` (including `Metadata.appintents/`) |
| Design system token & WCAG AA contract | ✅ | All 20 Sunny/Moonlight tokens resolve cleanly; all 14 `contrastAuditPairs` pass ≥ 4.5:1; 0 raw color literals outside `VoicePiTheme.swift` |
| Simulator visual verification (iPhone 17 Pro, iOS 27.0) | ✅ | Inspected 8 real screenshots: `sim-session-light.png`, `sim-session-dark.png`, `sim-session-large-type.png` (Accessibility Large Dynamic Type, 0 clipping/truncation), `sim-profiles-light.png`, `sim-history-light.png`, `sim-history-dark.png`, `sim-settings-light.png`, `sim-onboarding-light.png` |
| Signing scripts & file-size hygiene | ✅ | `bash -n` passed on `build-voicepi-ios-signed-ipa.sh`, `resign-voicepi-ipa.sh`, `verify-voicepi-entitlements.sh`; every Swift source file under 800 lines (max 623 lines) |

---

## 3. Prerequisites & Signed Build / Distribution

### 3.1 Prerequisites

| Item | Requirement |
|---|---|
| macOS + Xcode 26 / 27 | Full Xcode with iOS SDK installed |
| XcodeGen | `brew install xcodegen` |
| Physical iPhone (iOS 18.0+) | Face ID iPhone recommended (also test non-Face ID if available for `🌐` key) |
| Apple Developer Account | Provisioning with App Group `group.com.voicepi.shared` enabled on **all 3** bundle IDs (`com.voicepi.VoicePiApp`, `.VoicePiKeyboardExtension`, `.VoicePiLiveActivityExtension`) |
| ASR API Credentials | At least one of: Aliyun DashScope API Key, Volcengine Access Token + App ID, or OpenAI-compatible API Key |
| LLM Refinement Key (Optional) | Only needed when testing optional LLM refinement & failure recovery |
| AirPods or Bluetooth A2DP Headset | Needed for Scenario P2 (A2DP stereo vs opt-in HFP verification) |

### 3.2 Regenerate Project & Build Signed IPA

The checked-in scripts automatically run `xcodegen generate` before archiving and verify `group.com.voicepi.shared` across all three bundles.

**Local physical-iPhone testing (`development`):**
```bash
./Scripts/build-voicepi-ios-signed-ipa.sh \
  --team-id <YOUR_TEAM_ID> \
  --export-method development \
  --clean

# Install on connected iPhone
xcrun devicectl device install app \
  --device <IPHONE_UDID> \
  ios/VoicePiKeyboard/build-artifacts/VoicePiApp-signed.ipa
```

**TestFlight / App Store Connect distribution (`app-store-connect`):**
```bash
./Scripts/build-voicepi-ios-signed-ipa.sh \
  --team-id <YOUR_TEAM_ID> \
  --export-method app-store-connect \
  --clean

# Independently audit entitlements across all 3 embedded bundles
./Scripts/verify-voicepi-entitlements.sh \
  --ipa ios/VoicePiKeyboard/build-artifacts/VoicePiApp-app-store-connect.ipa
```

> **Note:** If resigning an externally built archive/IPA, use `./Scripts/resign-voicepi-ipa.sh --export-method <development|app-store-connect>`, which signs inner `.appex` bundles bottom-up (`VoicePiKeyboardExtension.appex`, `VoicePiLiveActivityExtension.appex`) before sealing `VoicePiApp.app`.

### 3.3 Initial Device Setup

1. Launch **VoicePi** on the physical iPhone.
2. Walk through the 4-card **Onboarding Sheet**:
   - Step 1: Select ASR provider, paste API key (+ App ID for Volcengine), tap **验证 ASR 连接**; confirm **LLM 文本精炼（可选）** starts **OFF** by default until explicitly enabled.
   - Step 2: Grant **Microphone** permission (confirm transparent copy explains the orange status indicator during muted warm standby).
   - Step 3: Open **Settings → VoicePi → Keyboards** → enable **VoicePi** and **Allow Full Access**.
   - Step 4: Add **VoicePi 后台语音** (`ControlWidgetToggle`) to **Control Center** (and optionally Lock Screen or iPhone Action Button).

| Setup Gate | Status |
|---|---|
| All 3 bundles carry `group.com.voicepi.shared` (`verify-voicepi-entitlements.sh` exit 0) | 📱 |
| VoicePi keyboard appears in system keyboard switcher with Full Access enabled | 📱 |
| Live Activities enabled for VoicePi in iOS Settings | 📱 |
| Control Center widget `VoicePi 后台语音` appears in Control Gallery | 📱 |

---

## 4. Physical-iPhone-Only Validation Scenarios

### P1: 15-Minute Warm Audio Session Keep-Alive & App Store 2.5.4 Auto-Sleep

**Goal:** Verify compliant `.playAndRecord` input-muted standby survives backgrounding with zero silent-player hack, keeps heartbeat alive (`< 6.0s`), and cleanly releases audio at the finite timeout (`5 / 15 / 30 min`).

1. Open **VoicePi** → **Settings** → set **空闲自动休眠** to **15 分钟** (also spot-check **5 分钟** for faster expiry test; confirm no indefinite/never-sleep option exists).
2. Return to **Session Hub** and toggle **后台语音保活开关** ON.
3. Background VoicePi to the Home Screen and use other apps (Safari / Notes) over a 15-minute window (or 5-minute window for fast expiry).
4. Mid-window (e.g., at 3 min and 10 min): verify the Dynamic Island remains alive, the orange mic indicator is visible, and tapping `🎙️ 语音` in the keyboard starts recording immediately with **0 app jump**.
5. Do not dictate until the countdown hits `00:00`.
6. Trigger an audio interruption mid-recording (incoming phone call, FaceTime ring, or Siri invocation) and then end the interruption.

| Check | Status |
|---|---|
| Standby uses muted `.playAndRecord` (no silent audio loop; zero ASR network traffic while idle) | ✅ code-verified / 📱 hardware check |
| Heartbeat remains fresh in background across full 15-minute window (keyboard green live dot stays ON) | 📱 |
| Reaching `5 / 15 / 30 min` deadline tears down `AVAudioEngine`, deactivates `AVAudioSession` (`.notifyOthersOnDeactivation`), dismisses Live Activity, and clears keyboard live dot | 📱 |
| Incoming call / Siri mid-recording cancels capture without crash, preserves partial text, and resumes `.standby` only when `.shouldResume` is set | ✅ unit-tested / 📱 real interruption check |

---

### P2: AirPods A2DP Stereo Protection vs Opt-In Bluetooth HFP

**Goal:** Confirm default warm standby preserves full AirPods / Bluetooth A2DP media quality instead of forcing low-bitrate HFP SCO mode.

1. Connect AirPods (or any Bluetooth headset) and play stereo music or a video (Apple Music / YouTube / Safari).
2. Confirm **Settings → 优先使用蓝牙耳机麦克风（会降低媒体音质）** is **OFF** (the default).
3. Enable Warm Session standby and keep it active for 2–3 minutes while music plays.
4. Dictate a sentence from Notes using the VoicePi keyboard.
5. Now toggle **优先使用蓝牙耳机麦克风** **ON**, re-arm Warm Session, and dictate again.

| Check | Status |
|---|---|
| With default (`allowBluetoothHFP == false`), AirPods media stays full A2DP stereo with zero telephony audio degradation while in standby and recording | 📱 |
| With default (`allowBluetoothHFP == false`), voice is captured cleanly via iPhone built-in microphone | 📱 |
| With opt-in (`allowBluetoothHFP == true`), audio input routes to the Bluetooth headset HFP microphone | 📱 |

---

### P3: Live Activity / Dynamic Island & Interactive Stop / End Buttons

**Goal:** Verify `VoicePiLiveActivityExtension` renders accurately across all Dynamic Island & Lock Screen surfaces and executes AppIntents without foregrounding the app.

1. Arm Warm Session → lock iPhone and check **Lock Screen banner** in both Light (`Sunny`) and Dark (`Moonlight`) appearance.
2. Unlock iPhone and switch to Notes → inspect Dynamic Island **compact** (leading green live dot + glyph, trailing countdown / waveform) and **minimal** (when another Live Activity like Music/Timer is running).
3. Long-press Dynamic Island to open **expanded** view: check profile title, ASR provider, countdown / elapsed time, 5-bar `VoicePiWaveformBars`, live partial preview, and buttons.
4. Start a recording from the keyboard, then tap **停止录音** (`StopRecordingLiveIntent`) directly inside the expanded Dynamic Island / Lock Screen banner.
5. While in standby, tap **结束保活** (`EndWarmSessionLiveIntent`) directly inside the Live Activity.
6. Re-arm and tap the Live Activity body itself (`voicepi://session`).

| Check | Status |
|---|---|
| Standby countdown ticks live via `Text(timerInterval:countsDown:)` without waking app every second | 📱 |
| Recording updates 5-bar waveform + partial text smoothly (`≤ 2 Hz` throttled, no ActivityKit budget drop) | 📱 |
| `StopRecordingLiveIntent` finishes recording and commits text without opening `VoicePiApp` | 📱 |
| `EndWarmSessionLiveIntent` releases warm session and dismisses Live Activity without opening `VoicePiApp` | 📱 |
| Tapping Live Activity body opens `VoicePiApp` Session Hub cleanly without showing cold-start return banner | ✅ unit-tested / 📱 SpringBoard check |

---

### P4: Control Center / Lock Screen / Action Button `ControlWidgetToggle` (0-Jump Cold Start)

**Goal:** Verify iOS 18 `ToggleWarmVoiceSessionIntent` (`SetValueIntent, AudioRecordingIntent, LiveActivityIntent`) starts/stops warm standby silently from a cold/terminated state.

1. Force-quit **VoicePiApp** from the iOS App Switcher so the host process is completely terminated.
2. Open **Notes** (stay inside Notes).
3. Swipe down **Control Center** (or press the configured **Action Button** / Lock Screen toggle) and tap **VoicePi 后台语音** ON.
4. Confirm you remain inside Notes (0 app jump), Dynamic Island pops up in `.standby` (NOT `.recording`!), and the keyboard `🎙️ 语音` pill turns live-green.
5. Tap `🎙️ 语音` in Notes → dictate and verify 0-jump commit.
6. Swipe down Control Center and tap **VoicePi 后台语音** OFF → confirm Live Activity disappears and audio session releases.
7. **Fallback Cold-Start Check:** With warm session OFF, tap `🎙️ 语音` in Notes → confirm keyboard opens `voicepi://session/start`, `VoicePiApp` arms `.standby` and displays the top return banner (`后台保活已开启 · 点击左上角返回原应用`), and tapping the top-left iOS breadcrumb returns straight to Notes for 0-jump dictation.

| Check | Status |
|---|---|
| `ControlWidgetToggle` ON from terminated app arms `.standby` + Live Activity with 0 foreground jump | 📱 |
| Toggle ON from Lock Screen enters `.standby` only (never starts unintended recording on Lock Screen) | 📱 |
| `ControlWidgetToggle` OFF releases warm session and updates Control Center toggle state | 📱 |
| Keyboard fallback cold-start (`voicepi://session/start`) arms standby and shows return banner | ✅ unit-tested / 📱 responder-chain check |

---

### P5: Four-Mode Keyboard Geometry, Typing & 0-Jump Dictation in WeChat / Safari / Notes

**Goal:** Verify `< 25 MB` RSS, zero Face ID double-chin geometry (`~352pt` total), all 4 typing modes, and 0-jump voice dictation across real third-party host apps.

Test across **WeChat**, **Safari** (address bar + web form), and **Apple Notes** in both Light (`Sunny`) and Dark (`Moonlight`) modes:

1. **Geometry & Chrome:**
   - Face ID iPhone (`needsInputModeSwitchKey == false`): confirm extension renders ~278pt above Apple's ~74pt system globe/dictation bar (~352pt total) with **no duplicate bottom chin** and 5 spacious keys on Row 4 (`123 · 中/EN · α · 空格 · 发送/搜索/前往/换行`).
   - Non-Face ID iPhone (if available, `needsInputModeSwitchKey == true`): confirm 38pt `🌐` key appears beside `123` and switches input modes.
   - Verify `returnKeyType` adapts dynamically (`搜索` in Safari, `发送` in WeChat, `换行` in Notes).
2. **Chinese Pinyin + SharedLexicon:**
   - Type `houtaibaohuo`, `htbh` (abbreviation), `yuyinshibie`, `xi'an` (apostrophe disambiguation), `lambda` (Greek shortcut `λ`), and mixed English words (`SwiftUI`).
   - Confirm 20pt segmented Pinyin strip slides smoothly above the 48pt candidate bar (`hou'tai'bao'huo`).
   - Dictate a distinctive Chinese phrase 2–3 times, then type its Pinyin → confirm it rises to the top candidate with the `词库` badge.
3. **English QWERTY:**
   - Tap `中/EN` → type with single-tap Shift (auto-resets), double-tap Caps Lock, `UITextChecker` completions, `lambda → λ`, and double-space period.
   - Long-press `⌫` → verify smooth continuous delete stops immediately when finger lifts or keyboard dismisses.
4. **Greek Phonetic & Symbols:**
   - Tap `α` → verify all 24 letters + `ς` + `∂`, Shift uppercase `Α–Ω` + `∑` + `∇`, top-bar 7 math ops (`± ≈ ≠ ≤ ≥ → ∞`), and `123` / `#+=` STEM symbols.
   - Tap `α` again → returns to prior typing mode (`中` or `EN`). Also test Settings → **单字符自动回跳** and **字母表顺序** layout.
5. **Zero-Jump Voice Overlay, Idempotent Commit & Safeguards:**
   - Tap top-bar `🎙️ 语音` → confirm smooth in-place transition to Voice Overlay (no app jump).
   - Switch between 5 active Profile slots directly inside the Voice Overlay rail.
   - Speak a sentence → verify real-time streaming preview (Aliyun/Volcengine) and 5-bar waveform → stop → verify single idempotent text insertion at cursor + 5-second top-bar **撤销** / **换回原文** capsule.
   - Test **撤销** (deletes exact inserted length) and **换回原文** (replaces refined text with `rawText`).
   - Test **Refinement Failure Recovery:** enter an invalid LLM API key (with refinement ON and valid ASR key) → dictate → confirm Voice Overlay pauses in **精炼失败** preserving `rawText` (does **NOT** silently insert raw text!), then verify **用原文上屏** inserts `rawText` cleanly and **重试精炼** retries.
   - Test **Use Raw** mid-refining: confirm immediate raw commit and no duplicate overwrite from late LLM response.
   - Test **Allow Full Access OFF**: disable Full Access temporarily → tap `🎙️ 语音` → confirm inline warning banner (`请开启「允许完全访问」以使用跨进程语音`) without crashing.
6. **Memory Budget (`< 25 MB` RSS):**
   - Attach Xcode Memory Gauge / Instruments to `VoicePiKeyboardExtension` while typing Pinyin/Greek and completing 10 consecutive voice dictations across WeChat, Safari, and Notes.

| Check | Status |
|---|---|
| Face ID geometry ~352pt total, zero double chin, dynamic `returnKeyType` in WeChat/Safari/Notes | 📱 |
| Offline Pinyin (`pinyin_compact.json`), `SharedLexiconStore` boosting, English QWERTY, Greek 24-letter + Shift + math bar | ✅ engine unit-tested / 📱 live host-app check |
| 0-jump dictation, streaming preview, single commit, 5s `撤销` / `换回原文` | 📱 |
| Refinement disabled bypass + `refinementFailed` pause (no auto-commit) + `Use Raw` race guard | ✅ unit-tested / 📱 live API check |
| `VoicePiKeyboardExtension` resident memory stays `< 25 MB` RSS across host switches | 📱 |

---

### P6: Three-Provider ASR Parity (Aliyun / Volcengine / OpenAI-Compatible)

| Provider | Verification Checklist | Status |
|---|---|---|
| **Aliyun DashScope** | Settings segmented switch → enter key → **测试连接** shows green `已校验` → live streaming Chinese/English partials + fast first-partial latency readout | 📱 |
| **Volcengine BigModel** | Settings segmented switch → enter Access Token + App ID → **测试连接** shows `已就绪` (local validation) → live streaming Chinese/English partials; empty App ID surfaces clear missing-config error | 📱 |
| **OpenAI-Compatible** | Settings segmented switch → enter key → **测试连接** shows green `已校验` → batch fallback transcription commits cleanly on stop | 📱 |
| **Provider Switch Hygiene** | Switching providers snaps default `baseURL` & `model` while preserving entered credentials; `History` tab & 20-day heatmap update immediately on foreground return | ✅ unit-tested / 📱 live check |

---

## 5. Sign-Off Record (Complete on Physical Device)

| Field | Value |
|---|---|
| Tester / Date | |
| iPhone Model & iOS Version | |
| Build Version / Export Method | `v2.0.0` (`development` / `app-store-connect`) |
| P1 (15m Keep-Alive & Auto-Sleep) | ⬜ Pass / ⬜ Fail |
| P2 (AirPods A2DP vs Opt-In HFP) | ⬜ Pass / ⬜ Fail |
| P3 (Live Activity & Dynamic Island) | ⬜ Pass / ⬜ Fail |
| P4 (Control Center 0-Jump Cold Start) | ⬜ Pass / ⬜ Fail |
| P5 (4-Mode Keyboard & WeChat/Safari/Notes) | ⬜ Pass / ⬜ Fail |
| P6 (Aliyun / Volcengine / OpenAI ASR Parity) | ⬜ Pass / ⬜ Fail |
| Peak `VoicePiKeyboardExtension` RSS | `___ MB` (target `< 25 MB`) |
| Notes / Blockers | |

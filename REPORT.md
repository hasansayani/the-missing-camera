# Lens: engineering report

*macOS 27 · Xcode 27 · Apple silicon Mac · Release build unless noted*

## Summary

| Item | Status |
|---|---|
| Crash when taking a photo with Continuity Camera | **Fixed and verified on the iPhone**: 6/6 self-test photos, no crash |
| Logging | Added: unified logging, 9 categories, signposts |
| iPhone flash | The flash button now drives the iPhone's LED flash (Off/Auto/On) when the camera has one |
| Performance pop-up notes | Added for 7 costly features, using numbers measured on this Mac |
| Unit tests | **63 tests in 14 suites: all pass.** They found 1 real bug (photo crop off by one pixel), now fixed |
| Appearance (v0.2) | New Lagoon Glass look; Classic unchanged and still the default |

---

## 1. Continuity Camera photo crash

### Evidence
Two crash reports ((`~/Library/Logs/DiagnosticReports/Lens-*.ips`)) show the same failure:

```
EXC_CRASH (SIGABRT) — uncaught Objective-C exception, thread "local.dev.Lens.session"
  -[AVCapturePhotoOutput_Tundra capturePhotoWithSettings:delegate:]
  CaptureEngine.capturePhoto(format:flash:quality:)
```

The system log gives the exception text:

> `NSInvalidArgumentException: -[AVCapturePhotoOutput capturePhotoWithSettings:delegate:] maxPhotoDimensions in settings must match one of the active device format's supportedMaxPhotoDimensions`

### Root cause
Lens set the photo output's maximum photo size once, when it configured the session, and reused it for every capture. **Continuity Camera changes its active format on its own after configuration.** The new logging shows this happening:

```
[device] iPhone (Continuity Camera) switched format → 1920x1440
[device] iPhone (Continuity Camera) switched format → 1920x1080
[photo]  Active format changed: photo size 1920x1440 no longer supported; using 1920x1080
```

The iPhone stream starts at 1920×1440 (4:3), then the system switches it to 1920×1080. Center Stage / cinematic framing is one trigger. The saved 1920×1440 is then invalid for the new format, and AVFoundation throws. Swift cannot catch Objective-C exceptions, so the app aborts. The built-in camera never changes format, which is why only Continuity Camera crashed.

### Fix (`CaptureEngine.swift`)
1. **Validate before every capture.** `validPhotoDimensions()` picks a size from the device's *current* format, and resyncs the output if the format changed.
2. **Resync as soon as the format changes.** Lens observes the camera's `activeFormat` (key-value observation) and updates the photo output right away. Without this, the first photo after a switch failed with AVFoundation error −11800, because the output was rebuilding its pipeline at the moment of capture.
3. **Guard every other exception path.** Lens refuses to capture, logging the reason and showing an error, if the photo output isn't attached, the session isn't running, or the video connection is inactive. Flash mode and quality are only set when the output supports them.
4. **Retry once on −11800**, a transient error during pipeline rebuilds.

### Verification on the real iPhone
A self-test hook (`open Lens.app --args -LensSelfTest photo -LensSelfTestCount 6 -LensSelfTestCamera iPhone`) took 6 photos with the iPhone selected:

| Run | Result |
|---|---|
| Before the fix | Crash (2 crash reports) |
| Fix 1 only | No crash; photo 1 failed with −11800, photos 2–4 saved |
| Fixes 1–4 | **6/6 photos saved, no errors, no crash report** |

---

## 2. Logging

Unified logging (`os.Logger`, subsystem `local.dev.Lens`) costs almost nothing when nobody is reading it. File paths are logged as private.

| Category | What it records |
|---|---|
| `app` | Launch, mode changes, every user-facing error, self-tests, performance notes shown |
| `session` | Each configuration: mode, camera, format, fps, mic, attached outputs |
| `device` | Camera list (with type), automatic format switches |
| `photo` | Each capture (format, size, flash, quality, camera), failures, resyncs, retries |
| `recording` | Start (target, codec, fps, frame-rate limit, alpha, bitrate), writer setup, finish (bytes) or error |
| `pipeline` | Background mode, custom output size and frame rate |
| `storage` | Saves to the folder or the Photos library |
| `screen`, `virtualCamera` | Reserved for those subsystems |

There's also an `OSSignposter` for Instruments' Points of Interest.

To watch the logs live:
```bash
log stream --predicate 'subsystem == "local.dev.Lens"' --level info
```

---

## 3. iPhone flash

When the current camera has a flash (an iPhone over Continuity Camera), the top-bar ⚡︎ button cycles **Off → Auto → On** and the photo uses the **iPhone's LED flash**. The screen flash is then skipped. Cameras without a flash keep the white "screen flash". The options tray shows *iPhone Flash* or *Flash: Screen* to match.

Measured: the self-test captures logged `flash=auto` against the iPhone, and AVFoundation listed it as a supported mode. Whether the LED physically fires was not observed (no camera on the phone).

---

## 4. Performance pop-up notes

The first time per session that a costly feature is turned on, a card explains its cost and offers **Got It** or **Don't Show Again**. *Settings › Performance › Show All Again* resets the muted notes.

| Feature | Note shows (measured) |
|---|---|
| Background removal | ≈ +35% CPU, +100 MB (55–60% total with iPhone) |
| Looks / LUT / exposure / warmth / tint / zoom / custom size | ≈ +15% CPU, +25 MB |
| Histogram | ≈ +10% CPU |
| Zebras / focus peaking | ≈ +15% CPU |
| Time-lapse / Slo-mo | ≈ +10% CPU |
| A custom frame rate the camera can't run natively | ≈ +10% CPU |
| Lens Camera (virtual camera) | ≈ +10–15% CPU, and the camera stays on while Lens is hidden |

---

## 5. Unit tests

**Command:** `xcodebuild test -project Lens.xcodeproj -scheme Lens -destination 'platform=macOS'`
**Result:** ✔ 63 tests in 14 suites passed (1.65 s, v0.2).

The app skips camera, hotkey and window startup when the tests are hosting it. Preferences tests use a throwaway `UserDefaults` suite, so your settings are never touched.

| Suite | Tests | What's covered |
|---|---|---|
| Bitrate ladder | 6 | Auto → nil; 1080p30 H.264 ≈ 9.33 Mbps; HEVC = 60%; monotonic presets; √fps scaling; clamps |
| Dims | 2 (+5 cases) | Labels 8K/4K/HD/720p/other; ordering |
| Codecs | 3 (+5 cases) | FourCCs match VideoToolbox; MP4/alpha/bitrate flags; H.264 encoder present |
| Preferences | 3 | Round trip; old prefs missing new keys keep their values; corrupt data → defaults |
| Enums & notes | 7 | Intervals, guides, flash/quality mapping, every cost note has text, mode flags, reactions |
| Geometry helpers | 2 | `centeredRect`, `aspectFill` |
| Image pipeline | 9 (+4 cases) | No-op default; zoom keeps size; exact custom sizes (1:1, 9:16, 21:9, 360p); crop position picks the right side; mono/warmth on the GPU; background matte composite; transparent alpha = 0 |
| Monitoring overlays | 2 | Zebras/peaking keep the frame; Rec.709 luma |
| LUTs | 4 | Parses 3D .cube; inverts colours on the GPU; rejects 1D LUTs and wrong entry counts |
| Photo processing | 3 (+2 cases) | Untouched data returned as-is; **1:1 and 16:9 crops are exact**; PNG stays PNG |
| GPU | 1 | Metal device and queue available |
| Recorder | 8 | 30→24 fps decimation exact over 10 s; realtime 2 s file; 1 s time-lapse interval; 4× slo-mo duration; empty recording error; no frames after finish; alpha uses BGRA |
| Appearance | 8 | Classic is the default and keeps its exact colours; old settings load as Classic; Lagoon choice persists; light/dark colours resolve; WCAG AA contrast for every Lagoon text pairing, light and dark |
| Saving & editing | 5 | Unique file names; folder save; MP4 remux keeps duration; lossless trim; 160 px thumbnails |

**The bug the tests found:** `aspectCrop(.sixteenNine)` expected 400×225 and got **400×226**. `CGRect.integral` rounds outward, so any crop that landed on a half-pixel came out one pixel too large. Fixed by rounding to the nearest pixel (`ImagePipeline.swift`, `PhotoProcessor`).

---

## 6. Measured performance

Measured with Lens kept running (pause-when-hidden off), CPU averaged over 10 s, footprint from `footprint`.

| Scenario (iPhone camera unless noted) | CPU | Footprint |
|---|---|---|
| Built-in camera, Photo, preview layer only | 3–6% | ~90 MB |
| Window hidden (camera paused) | 0% | ~73 MB |
| iPhone, Photo, preview layer only | ~6% | ~250 MB* |
| Video + histogram (frames delivered to the app) | ~17% | ~250 MB* |
| Video + a Look (Metal viewfinder + Core Image) | ~22% | ~275 MB* |
| Video + background removal | ~55–60% | ~360–380 MB* |

\* This includes macOS's in-process Video Effects stack (Portrait, Studio Light, Reactions), which adds roughly 250 MB at camera start for every camera app.

**Background-removal optimizations tried:**

| Change | Measured effect | Kept? |
|---|---|---|
| Request the half-float matte (no CPU 16F→8-bit conversion) | Within noise | Yes (it's the correct format) |
| Run segmentation at 10–15 Hz and reuse the matte | Within noise | Yes (less Neural Engine work) |
| Hand Vision a 512 px GPU-scaled frame | Within noise | No |

The remaining cost is inside Apple's video segmentation pipeline (`ANSTKit ViSegHQ`).

---

## 7. Known issues and limits

- **Video modes log a main-thread warning.** It reads "should not be called on the main thread" and appears 12 times when the microphone input starts. It's emitted from inside AVFoundation on Lens's background session queue, not the main thread, so it has no UI impact and isn't fixable in app code.
- **`AssetRecorder` uses `AVAssetWriterInput`/`PixelBufferAdaptor`, which macOS 27 deprecates.** They work fine. The replacement API is `inputPixelBufferReceiver`.
- **No iPhone lens selection on macOS.** HDR video, Apple Log, stabilization modes, Live Photos and ProRAW are also unavailable. The SDK marks all of them iOS-only.
- **Some paths weren't automated.** UI interaction, screen recording, virtual-camera install and Photos-library saving need a person or UI automation. The self-test hook covers photo capture on real hardware.

# Lens

An iOS-Camera-style camera app for macOS 27+, built for advanced video at the lowest practical CPU and memory cost.
SwiftUI + AVFoundation + Core Image/Metal + ScreenCaptureKit + CoreMediaIO, with no third-party dependencies. The download is about 3.5 MB.

**Requirements:** macOS 27 or later on Apple silicon.

## Install (download)

1. Download `Lens-<version>.dmg` (or `.zip`) from the Releases page, open it, and drag **Lens** to **Applications**.
2. **First launch:** release builds are ad-hoc signed, not notarized, so macOS blocks the first open. Use either way:
   - Right-click Lens in Applications › **Open** › **Open**, or
   - try to open it once, then go to *System Settings › Privacy & Security* › **Open Anyway**.
3. Allow camera access when asked. Microphone, Photos and Screen Recording access are requested only when a feature needs them.

Check a download against `SHA256SUMS.txt` with `shasum -a 256 Lens-<version>.dmg`.

**Privacy:** Lens has no network code, analytics or telemetry. Photos and videos stay on your Mac, in the folders you choose or your Photos library. Its diagnostic logs (unified logging, subsystem `local.dev.Lens`) mark camera names and file names as private.

## Build from source

1. Open `Lens.xcodeproj` in Xcode 27 and press **⌘R**. To run the tests, use **⌘U** or `xcodebuild test -project Lens.xcodeproj -scheme Lens -destination 'platform=macOS'`.
2. To build the distributable `.dmg` and `.zip` into `dist/`, run `scripts/package.sh`. Release builds are stripped, with source paths remapped, so no build-machine paths end up in the app; the script checks this.
3. To get rid of the Gatekeeper prompt for your users, sign with a Developer ID (`SIGN_IDENTITY="Developer ID Application: …" scripts/package.sh`) and notarize with `xcrun notarytool`.

## Modes (carousel; ← → or ⌘1–6)

| Mode | What it does |
|---|---|
| **Time-lapse** | Auto interval like iOS: starts at 2 fps and halves the rate every 10 s of output. Fixed ½ s–30 s intervals are also available. The sensor runs at 15 fps to save power. |
| **Slo-mo** | Records at the camera's highest rate (≥ 50 fps) and stamps frames for 30 fps playback (e.g. 120 fps → 4× slower). Needs a camera that can do it (an iPhone via Continuity, or a high-frame-rate webcam). The audio track is dropped. |
| **Video** | Resolution and fps from what the camera actually offers. H.264, HEVC, or ProRes Proxy/LT/422/HQ/4444, listed only if this Mac has the encoder. MOV or MP4. Bitrate presets. Constant frame rate. |
| **Photo** | HEIF/JPEG/PNG. Full, 4:3, 16:9 or 1:1 crop. 3 s/10 s timer. Screen flash. Hold the shutter for a burst. |
| **Audio** | Audio-only recording: AAC `.m4a` or 24-bit PCM `.wav`. |
| **Screen** | Records the whole display or one window, with a floating, draggable camera bubble. System audio, microphone and cursor are optional, at 30/60 fps. |

## Pro controls (chevron button or ⌥⌘O)

- **Audio:** mic picker, live meters, input level, Auto/Mono/Stereo, AAC/PCM, and the system *Mic Modes* panel (Voice Isolation).
- **Image:** iOS-style looks (Vivid, Dramatic, Mono, Silvertone, Noir…), 3D `.cube` LUTs, exposure (EV), warmth, tint, and 1–8× zoom. Zoom also works with a trackpad pinch, ⌘= / ⌘-, or the 1×/2×/4× pills. All of these run on the GPU and are recorded.
- **Camera:** click the viewfinder to focus and expose at that point. ⌥-click locks them (AE/AF LOCK). AWB lock. Center Stage. The system *Video Effects* panel (Portrait blur, Studio Light, backgrounds).
- **Monitoring** (shown in the viewfinder only, never recorded): rule-of-thirds grid, action/title safe areas, frame guides (2.39, 1.85, 9:16, 4:5, 1:1), luma histogram, zebras (70–100 %), focus peaking, mirror.

## Appearance (Settings › Appearance)

| Look | What it is |
|---|---|
| **Classic** (default) | The iOS Camera look: black chrome, white text, yellow highlights. Always dark. |
| **Lagoon Glass** | Liquid Glass controls on a tinted teal ground with soft ambient light. Follows your Mac's light/dark setting. Text meets WCAG AA in both, checked by unit tests. With *Reduce Transparency* on, the glass becomes solid surfaces. |

Both looks share the same layout and behaviour; only colours and surfaces change. The live viewfinder and the guide overlays drawn on it look the same in both. The Lagoon tokens and components are in `Lens/Theme/` (`Lagoon.swift`, `Components.swift`); `LensTheme.swift` maps them onto the camera's controls.

## Custom size & frame rate (Video, Time-lapse, Slo-mo)

- **Any output size.** Use *Resolution › Custom Size…* to get presets (1:1, 9:16, 4:5, 2.39:1, 21:9, DCI 2K/4K…) or type exact pixels. The GPU crops and scales from the sensor, and the *Crop ↔ / ↕* chips move the crop. Click-to-focus maps through the crop.
- **Any frame rate from 1 fps to the camera's maximum** (e.g. 12, 23.976, 29.97). If the camera can run at that rate, Lens sets it on the camera. Otherwise the camera runs at the next higher rate and the recorder keeps exactly N frames per second, scheduled against an ideal clock so the timing doesn't drift. An `*` on the FPS chip means this is happening.

## Camera Features panel (options tray › Camera › Features…, or the camera list)

These are the iOS camera features macOS 27 lets apps use, mostly for **Continuity Camera** (iPhone). Each row appears only if the current camera supports it:

| | |
|---|---|
| Photo | iPhone **flash** (Off/Auto/On), quality priority (Speed/Balanced/Quality), responsive capture + zero shutter lag |
| Video | **Cinematic** depth-of-field video with an aperture slider, **Display P3** color, auto frame rate (low light), iPhone **torch** with brightness |
| Reactions | Buttons for thumbs up/down, balloons, hearts, fireworks, rain, confetti, lasers. They're rendered into the video. |
| System effects | Center Stage toggle; Portrait, Studio Light, Background Replacement and gestures shown as on/off (macOS lets only the user switch these, from Control Center) |
| Lenses | The iPhone's **Desk View** (Ultra Wide) as a one-click switch |

macOS doesn't offer these, even for Continuity Camera: picking the Telephoto or Ultra Wide lens directly, optical zoom, HDR video, Apple Log, stabilization modes, low-light boost, Live Photos and ProRAW. These were checked by compiling against the macOS 27 SDK, which marks them iOS-only.

## Background removal (every camera)

The Background chip offers Blur, Color (presets or any color), Image, or **Transparent**. It uses Vision person segmentation, works on every camera (built-in, iPhone, USB, capture cards, virtual), and applies to photos, video, Time-lapse, Slo-mo and the virtual camera.
- **Transparent** records real alpha video. Lens switches to **HEVC + Alpha** (or ProRes 4444) and MOV automatically, and photos are saved as PNG. The viewfinder shows a checkerboard behind you.
- **Edge Quality** (Fast/Balanced/Accurate) trades CPU for cleaner hair edges. Photos always use Accurate.

## Beyond iOS

- **Gallery** (⌘G or the thumbnail): thumbnail grid, viewer, and **lossless trim**. Trimming is a passthrough export to a new "(Trimmed)" file, so nothing is re-encoded.
- **Menu bar mode:** capture from the menu bar icon, with an option to hide the Dock icon.
- **Global shortcuts** (no Accessibility permission needed): ⌃⌥⌘R video, ⌃⌥⌘P photo, ⌃⌥⌘S screen, ⌃⌥⌘L show/hide Lens.
- **Saving:** to the Photos library or to folders (`~/Pictures/Lens`, `~/Movies/Lens`), set in Settings (⌘,).
- **Virtual camera "Lens Camera":** FaceTime, Zoom, Meet and other apps can use Lens's processed output (looks, LUTs, zoom). See below.

## Virtual camera setup

macOS only loads camera extensions from properly signed apps:

1. You need a paid Apple Developer team. In Xcode, set the **Team** for both the *Lens* and *CameraExtension* targets.
2. In the *Lens* target, change **Code Signing Entitlements** from `Lens.entitlements` to `LensVirtualCamera.entitlements`. That file adds `system-extension.install` and the app group.
   - The default build leaves this entitlement out on purpose. An ad-hoc signed app that carries it is refused at launch.
3. Build, copy `Lens.app` to **/Applications**, and open it from there.
4. Go to **Settings › Virtual Camera › Install**, and approve it in *System Settings › General › Login Items & Extensions › Camera Extensions*.
5. Turn on **Lens Camera** in the options tray (or *Send Lens output* in Settings), then pick "Lens Camera" in the other app.

When Lens isn't sending, Lens Camera shows a dark placeholder frame.

## How it stays light

- **The viewfinder costs no CPU.** `AVCaptureVideoPreviewLayer` is composited straight from the camera's IOSurfaces.
- **Pixels reach the app only when a feature needs them** (looks, LUTs, zoom, zebras, peaking, histogram, Time-lapse, Slo-mo, virtual camera). Otherwise the data output is detached from the session. Slider changes only update GPU state and never rebuild the session.
- **All image work is Core Image on Metal.** There is one shared `CIContext` with intermediate caching off. Frames are rendered from the video queue straight into a `CAMetalLayer` with 2 drawables, so the main thread is never touched.
- **Recording uses the hardware encoders.**
  - Plain video uses `AVCaptureMovieFileOutput`.
  - Processed or retimed video uses `AVAssetWriter`. Unprocessed frames are handed over zero-copy, and processed ones are rendered into the writer's own buffer pool.
  - MP4 output and trims are passthrough remuxes.
- **Late frames are dropped, never queued,** so memory stays flat under load.
- **Each mode attaches only the outputs it needs.** The microphone isn't attached in Photo mode, so the mic indicator stays off.
- **The camera stops when it isn't visible.** The session stops when the window is hidden or minimized, unless something is recording or the virtual camera is streaming.
- **Screen recording never touches pixels.** ScreenCaptureKit's `SCRecordingOutput` writes the file itself, and the camera bubble is simply a window it captures.
- **Images are never held at full size longer than needed.** Thumbnails use ImageIO downsampling and a bounded QuickLook cache.

### Measured (Apple silicon Mac, Release build)

| State | CPU | Memory (phys footprint) |
|---|---|---|
| Launched, window hidden (camera off) | 0% | ~31 MB |
| Live 1080p preview, Photo mode | ~3–6% | ~70–90 MB |
| Camera stopped again after use | 0% | ~73 MB |
| Peak while the camera starts | short spike | up to ~300–350 MB |

With an **iPhone over Continuity Camera** (1440p stream; the Mac decodes the iPhone's video, so every row costs more):

| Feature on | Avg CPU | Footprint |
|---|---|---|
| Photo, preview layer only | ~6% | ~250 MB* |
| Video + histogram (frames reach the app) | ~17% | ~250 MB* |
| Video + a Look (Metal viewfinder + Core Image) | ~22% | ~275 MB* |
| Video + background removal (any backdrop) | ~55–60% | ~360–380 MB* |

\* These footprints include macOS's Video Effects stack (see below).

Background removal is the expensive feature. Measured fixes that are in place: the matte is requested in its native half-float format (no CPU conversion), and Vision runs at 10–15 Hz with the matte reused between runs. Blurring at quarter resolution is also in place. Feeding Vision a pre-shrunk frame gave no measurable gain, so it was dropped. The remaining cost is Apple's video segmentation pipeline. For the lowest CPU on a built-in or iPhone camera, use the system's own *Portrait* or *Background Replacement* (Effects chip) instead; it runs outside Lens's code.

The startup peak comes from macOS's **Video Effects** stack (Portrait, Studio Light, Reactions), which the system loads into every camera app's process when the camera starts. The logs show `com.apple.portrait`, the AppleDepth network and Neural Engine programs. Lens can't opt out of it. To cut it, turn the effects off for Lens in *Control Center › Video Effects*. Lens does turn Reactions **gestures** off by default (`NSCameraReactionEffectGesturesEnabledDefault`), so a thumbs-up can't put fireworks in a recording. The memory is released when the camera stops.

## Known limits (macOS hardware/API)

- **No optical zoom, manual exposure or white-balance gains on Macs.** AVFoundation marks `videoZoomFactor`, exposure bias, custom exposure and WB gains as iOS-only, so Lens does these digitally on the GPU.
- **No Portrait, Cinematic, Pano or Spatial modes.** Mac cameras have no depth or motion sensors. Use *Effects › Portrait* for the system's background blur.
- **No horizon level.** Macs have no accelerometer.
- **Slo-mo recordings have no sound.**
- **One file uses an API deprecated in macOS 27.** `AssetRecorder` uses `AVAssetWriterInput`/`PixelBufferAdaptor`, which still work. The future migration is to the new `inputPixelBufferReceiver` API.

## License

Copyright © 2026 Lens contributors.

Lens is free software: you can redistribute it and/or modify it under the terms of the
[GNU General Public License v3.0](LICENSE) as published by the Free Software Foundation.
It is distributed WITHOUT ANY WARRANTY; see the license for details.

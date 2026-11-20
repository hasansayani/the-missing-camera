# Lens — macOS camera app

An iOS-Camera-style app for macOS, focused on advanced video recording at the lowest practical CPU and memory cost.

## Decisions (agreed up front)

| Topic | Decision |
|---|---|
| Target | Latest macOS only (27+), Apple silicon, SwiftUI + AVFoundation |
| UI | A faithful copy of iOS Camera. Pro controls are hidden behind the chevron tray and the top-bar toggles. |
| Cameras | Built-in, iPhone Continuity, USB/UVC, capture cards, virtual cameras (OBS, etc.), Desk View |
| Modes | Time-lapse, Slo-mo, Video, Photo, plus an extra Audio-only mode. The depth-based modes (Portrait, Cinematic, Pano, Spatial) are left out on purpose, because Mac cameras have no depth or motion sensors. |
| Saving | Photos library **or** a folder, chosen in Settings |
| Distribution | Personal build, no App Sandbox, hardened runtime, ad-hoc signed |
| Bundle ID | `local.dev.Lens` |

## Phases (all implemented. See README.md for usage)

1. **Core**: viewfinder, Photo (timer, screen flash, hold-for-burst, HEIC/JPEG/PNG), Video (resolution, fps, H.264/HEVC/ProRes, bitrate, MOV/MP4), Pro audio (mic picker, meters, level, mono/stereo, AAC/PCM), Audio-only mode, Photos-or-folder saving.
2. **Capture modes & controls**: Time-lapse, Slo-mo, manual exposure/WB/focus/zoom where the device allows, grid, level, histogram, zebras, focus peaking, safe areas.
3. **Post & polish**: gallery and lossless trim, filters and .cube LUTs, global hotkeys, menu bar mode.
4. **Screen + camera PiP** (ScreenCaptureKit).
5. **Virtual camera output** (a CoreMediaIO Camera Extension; needs a paid developer team).

## Performance principles

- The preview is an `AVCaptureVideoPreviewLayer`, composited by the GPU with no per-frame CPU work. A frame-processing output is attached only when a feature needs pixels.
- Recording uses the hardware media engine through `AVCaptureMovieFileOutput`. MP4 is a passthrough remux, with no re-encode.
- The microphone is attached only in Video and Audio modes, so the mic indicator stays off in Photo mode.
- The capture session stops when the window is fully hidden and nothing is recording.
- Device changes come from notifications, not polling. The audio meter redraws at 15 Hz only while it is on screen.
- Thumbnails are decoded with ImageIO downsampling (160 px), so the full-size image is never held in memory.

# Changelog

## 0.2.1
- **Release tooling only; the app is unchanged from 0.2.**
- `scripts/release.sh`: one command that runs the unit tests, builds and packages the app, scans
  for personal data and secrets, commits, and then asks before pushing and before publishing.
  `--dry-run` runs every check without changing anything.
- `scripts/package.sh`: optional notarization (`SIGN_IDENTITY` + `NOTARY_PROFILE`).

## 0.2
- **Appearance setting** (Settings › Appearance): *Lagoon Glass*: glass controls on a tinted teal
  ground, light and dark, WCAG AA text, solid surfaces with Reduce Transparency. *Classic* is unchanged
  and remains the default.
- **Glass rendering optimised:** controls inside the glass options tray use plain translucent fills
  (no glass-on-glass), and nearby glass controls render together in one pass (`GlassEffectContainer`).
- 8 new tests (63 in total).

## 0.1
- First release: Photo, Video, Time-lapse, Slo-mo, Audio and Screen modes; pro video formats and
  codecs; looks, LUTs and background removal; Continuity Camera features; gallery with lossless trim;
  menu bar mode, global shortcuts and the Lens Camera virtual camera.

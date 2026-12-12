# Piks iOS

**Native Swift + SwiftUI iOS client for Piks Server** — 1:1 feature, visual, API, and zero-knowledge `PIKS1` encryption parity with Piks Android.

## Highlights

- **Timeline, Selection & Viewing**
  - High-FPS SwiftUI photo & video grid with **sticky current-date headers**, **one-tap Select Day** checkboxes & day count pills, pinch-to-zoom (`2`–`5` columns), long-press multi-select, right-edge month scrubber, and smooth skeleton shimmer
  - Server-synced grid layout (**Square** / **Portrait**), spacing (**None**, **Tight**, **Normal**, **Wide**), and **Rounded / Sharp** corners
  - **2-row floating multi-select dock** with prominent danger **Delete** pill and evenly spaced actions (**Favorite**, **Tag**, **Album**, **Save**, **Share**, **Remove** in albums, **Restore** / **Delete Forever** in Trash)
  - Cinema-minimal full-screen **Lightbox** with pinch & double-tap zoom, swipe-down dismiss, bottom mini thumbnail filmstrip scroller, progressive low-res → HD loading, EXIF details, 1-tap Tagging, and native iOS Share Sheet
  - **On This Day** Memories carousel & **Places** interactive map (Esri World Gray Canvas Light/Dark + detailed OpenStreetMap toggle, `PlaceClusterer` pins, and reverse-geocoded place names)
  - **In-App Photo Editor** powered by CoreImage: crop + aspect presets, rotate, flip, brightness/contrast/saturation/warmth, and Save Copy to Piks / Save to Photos / Share
- **Zero-Knowledge Encryption & Streaming Video**
  - Byte-for-byte compatible **`PIKS1` AES-256-GCM** chunked encryption (`1 MiB` chunks, hardware-accelerated Apple `CryptoKit`, official PHC `Argon2id` v1.3 KDF, X25519 album share keys)
  - **High-Speed Encrypted Video Streaming** (`AVPlayer` + `AVAssetResourceLoaderDelegate`): 1-RTT coalesced header + chunk 0, parallel EOF `moov` tail prefetch, 4 MiB coalesced Range fetches from presigned R2/S3 URLs (cookie-free, with automatic VPS `/blob` fallback), 12-chunk RAM LRU, 6 MiB read-ahead, and async disk caching
  - **Zero-Knowledge Album Sharing**: Share with Piks users (`Can upload`, `Allow download`, `Include encrypted`) with X25519 key wrapping, Sync Keys & Rotate Share Key, plus **Public Share Links** with `#k=...` URL-fragment keys
- **Backup, Storage Saver & Share Extension**
  - PhotoKit Auto Backup (`BGProcessingTask` + `BGAppRefreshTask` + live `PHPhotoLibraryChangeObserver`), Storage Saver compression (16 MP JPEG 82% photos / 1080p H.264 videos), and **Free Up Device Space** batched local cleaner
  - **`PiksShareExtension`** Share-to-Piks confirmation sheet with previews and temporary per-upload Original / Storage Saver toggle
- **Security, Appearance & Admin**
  - **Daylight** & **One Dark Pro** themes, 8 accent presets + custom hex, bundled **Outfit** variable font, live Vault auto-lock countdown, optional **App Lock** (4–6 digit PIN + Face ID / Touch ID + Vault link), 4-step **Initial Setup Wizard**, **In-App Diagnostics**, and **Swift Charts** Admin Dashboard

---

## Building on GitHub Actions (No Mac Required)

Every push to `main` runs `.github/workflows/ios-ci.yml` on `macos-latest`:

1. Syncs `version.properties` (`major.minor.build`) into `project.yml`
2. Runs `swift test` on `Packages/PiksCore` (crypto, API client, SQLite, LRU cache, policies)
3. Generates `Piks.xcodeproj` with **XcodeGen**
4. Compiles Release `arm64` (`Piks.app` + embedded `PiksShareExtension.appex`) unsigned
5. Packages and uploads `Piks-v<major>.<minor>.<build>-unsigned.ipa` as a build artifact (and publishes a GitHub Release when pushing a `v*` tag)

### Versioning

Versions are tracked in `version.properties` (`major.minor.build`). To bump the build number locally before pushing:

```bash
python scripts/sync_version.py --bump
```

---

## Installing on Your iPhone (Free, $0/yr)

1. Download the latest **`Piks-vX.Y.Z-unsigned.ipa`** from the repository's **Actions** tab (or **Releases**).
2. Install using either:
   - **Sideloadly (Windows)**: Connect your iPhone over USB/Wi-Fi, drag the `.ipa` into Sideloadly, enter your Apple ID, and click **Start**.
   - **SideStore (On-device Wi-Fi refresh)**: Import the `.ipa` directly in SideStore on your iPhone.
3. On your iPhone, go to **Settings → General → VPN & Device Management** and trust your developer profile.
4. *(Free Apple ID note)* Free Apple IDs require refreshing every 7 days and allow up to 3 active signed apps (and 10 App IDs). If you hit the free App ID limit because of `PiksShareExtension`, Sideloadly has an option under **Advanced Options → Remove App Extensions** to install only the main app.

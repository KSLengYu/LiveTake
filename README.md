<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="LiveTake icon" />
</p>

<h1 align="center">LiveTake</h1>

<p align="center">
  Save Google Photos Live Photos and Android Motion Photos to iPhone Photos with EXIF intact.
</p>

<p align="center">
  <a href="README.zh-CN.md">中文</a> ·
  <a href="https://github.com/KSLengYu/LiveTake/releases/latest">Download IPA</a> ·
  <a href="LICENSE">Apache-2.0</a>
</p>

Single-target SwiftUI iOS app with zero third-party dependencies, compatible with SideStore and LiveContainer.

## What it does

- **Library & EXIF Inspector**: Filter by All, Live Photos, LiveTake album, Videos, or Camera Device; scrub long grids via the right-edge timeline slider with a floating date bubble; play Live Photos via `PHLivePhotoView`; batch favorite or delete in multi-select mode; inspect full TIFF/EXIF/GPS tags, QuickTime video metadata (codec, resolution, frame rate, camera tags), and MapKit location.
- HEIF metadata editor: Edit capture time, MapKit GPS coordinates, camera make/model, lens, aperture, shutter speed, ISO, and focal length, then save a new `IMG_XXXX.HEIC` copy to Photos without modifying the original.
- Device categories and icons: Groups photos and videos by normalized device model (maps codes like `DJI004` -> `DJI Osmo Action 5 Pro`, `22041211AC` -> `Redmi K50`, `WDY-AN00` -> `HONOR Play 40`, and falls back to `LensModel` when camera model tags are missing). Fetches and caches official brand logos or single-device white-background product photos online, with manual replacement in Settings.
- **Google Photos Picker API**: Authenticates with OAuth 2.0 PKCE (`ASWebAuthenticationSession`), pulls original images via `=d` and probes motion/live video streams (`=dv`, `=d-mv`, `=mv`, `=m37`, `=m22`, `=m18`).
- **ZIP & Takeout Importer**: Imports `.zip` archives (STORE, DEFLATE, ZIP64) and paired `HEIC`/`JPG` + `MOV` files with a preview checklist before saving. Matches Google Takeout `.json` sidecars to restore capture timestamps and GPS coordinates.
- **Motion Photo to Live Photo**: Extracts embedded MP4 tracks from Pixel/Android MotionPhoto v2, MicroVideo v1, Samsung `MotionPhoto_Data` (strips trailing `SEFT`), and third-party appended MP4s; passes valid Apple `HEIC`/`JPG` + `MOV` pairs through without re-encoding.

## Known limits

- Google deprecated `photoslibrary.readonly` in March 2025. Third-party apps can only read items selected manually via the Picker UI.
- Google Photos Picker API strips GPS coordinates from `=d` downloads and omits companion `.mov` files for some Apple Live Photo uploads. Use `photos.google.com` ZIP download or Google Takeout + LiveTake's file importer when you need original GPS or missing `.mov` tracks.
- When running inside LiveContainer, enable **Fix File Picker** in app settings and pick `.zip` or paired files directly (LiveContainer's `UIDocumentPickerViewController` hook injects `UTTypeItem` + `asCopy: YES`, which prevents selecting folders directly).

## Build

Requires Xcode on macOS (set `DEVELOPER_DIR` if Xcode is installed outside `/Applications`):

```bash
./build.sh
```

Output: `build/LiveTake.ipa` (unsigned, ready for SideStore / AltStore / LiveContainer).

## Google Photos Picker setup

1. Create a project in Google Cloud Console and enable **Google Photos Picker API**.
2. Set the OAuth consent screen to External and add your Google account under Test Users.
3. Create an **iOS** OAuth Client ID with bundle ID `com.KSLengYu.LiveTake` and paste the Client ID into LiveTake Settings.

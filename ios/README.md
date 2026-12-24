# KJV Bible for iOS

A SwiftUI version of the Android app: the same Bible text (`app/src/main/assets/kjv.tsv`, shared,
not copied), the same features, and the same audio downloads (`audio-v1` release, including
`manifest.json` for updates). Requires iOS 17.

## Building

On a Mac with Xcode 16 or later:

```sh
brew install xcodegen
cd ios
xcodegen generate          # writes KJVBible.xcodeproj from project.yml (not committed)
open KJVBible.xcodeproj
```

Tests: `xcodebuild test -project KJVBible.xcodeproj -scheme KJVBible -destination 'platform=iOS Simulator,name=iPhone 16'`.

## Installing on your own iPhone (free Apple ID)

1. In Xcode, **Settings → Accounts**, add your Apple ID.
2. Put your team ID in `ios/Local.xcconfig` (ignored by git), then run `xcodegen generate`:
   `echo 'DEVELOPMENT_TEAM = ABCDE12345' > Local.xcconfig`. For a free Apple ID, the ID of your
   Personal Team is shown in Xcode under **Settings → Accounts** (select the team), or pick the
   team once under the target's **Signing & Capabilities** and copy it from there.
3. On the iPhone: **Settings → Privacy & Security → Developer Mode** on (the phone restarts).
4. Connect the iPhone, pick it as the run destination, and press Run.
5. The first time, the iPhone asks you to trust the developer: **Settings → General →
   VPN & Device Management** → your Apple ID → Trust.

With a free Apple ID the app stops opening after 7 days; run it from Xcode again to renew it.
Sharing it with others needs the Apple Developer Program (TestFlight or the App Store); see
[APPSTORE.md](APPSTORE.md) for publishing steps and the store listing.

## Layout

- `KJVBible/Data`: Bible text parsing, search, references, preferences (same keys and rules as Android)
- `KJVBible/Audio`: download, checksum and unpack book zips (`StoredZip` reads the uncompressed zips
  that `tools/package_audio.py` writes), and playback with AVQueuePlayer, background audio and
  lock-screen controls
- `KJVBible/Views`: reader (swipe between chapters), book → chapter → verse picker, search,
  bookmarks, settings and the player bar

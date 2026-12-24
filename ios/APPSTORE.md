# Publishing to the App Store

How to publish the iOS app to the App Store, and the text for its store listing. This needs a paid
Apple Developer Program membership; a free Apple ID can only install the app on its own devices.

## 1. Build the project

On a Mac with Xcode:

```sh
brew install xcodegen
git clone https://github.com/squished18/kjv-bible.git
cd kjv-bible/ios
```

Create `ios/Local.xcconfig` with your team ID, which is shown on the Membership page of your Apple
Developer account. Git ignores this file, so it stays on your Mac:

```sh
echo 'DEVELOPMENT_TEAM = ABCDE12345' > Local.xcconfig
```

The bundle ID is `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml`, currently
`io.github.squished18.kjvbible`. If App Store Connect or Xcode says that identifier is not available
to your team, change it there, for example by adding `.ios` to the end. It does not have to match
the Android app.

Then generate the Xcode project, which is not kept in the repository:

```sh
xcodegen generate
open KJVBible.xcodeproj
```

Run `xcodegen generate` again after every change to `project.yml` or `Local.xcconfig`.

## 2. Create the app in App Store Connect

In [App Store Connect](https://appstoreconnect.apple.com) → Apps → **+** → New App:

| Field            | Value                                                    |
| ---------------- | -------------------------------------------------------- |
| Platform         | iOS                                                      |
| Name             | Bashbored KJV Bible                                      |
| Primary language | English (U.S.)                                           |
| Bundle ID        | the one in `project.yml`                                 |
| SKU              | anything unique to your account, e.g. `bashbored-kjv-bible` |

The name under the icon on the home screen stays "KJV Bible" (`CFBundleDisplayName` in
`project.yml`), because a longer name is cut off there.

## 3. Upload a build

1. In Xcode, set the run destination to **Any iOS Device (arm64)**.
2. **Product → Archive.**
3. In the Organizer window that opens: **Distribute App → App Store Connect → Distribute.** With
   automatic signing, Xcode creates the distribution certificate and profile itself.
4. Within about half an hour the build appears in App Store Connect under the app's TestFlight tab.
   It can be tried on devices through TestFlight before it is submitted.

The version and build number are `MARKETING_VERSION` (now 1.0.0) and `CURRENT_PROJECT_VERSION`
(now 1) in `project.yml`. Every upload needs a higher build number, and every release to the store
needs a higher version.

Export compliance is already answered in the app: it uses only standard HTTPS, so `Info.plist`
declares no non-exempt encryption and App Store Connect does not ask.

## 4. Store listing

### Subtitle (30 characters at most)

```
Read and listen, even offline
```

### Promotional text (170 characters at most)

```
The complete King James Bible with audio narration in three voices. Start listening from any verse and follow along as each verse is highlighted.
```

### Description

```
Bashbored KJV Bible is the complete King James Version, to read and to hear.

LISTEN WITH AUDIO NARRATION
• Hear the whole Bible read aloud, in your choice of three voices
• Start from any verse: tap a verse, then Play
• The verse being read is highlighted, and the page follows along
• Keeps playing in the background and with the screen locked, with lock-screen controls
• Carries on into the next chapter and the next book

READ ANYWHERE, EVEN OFFLINE
• All 66 books are built in, so reading needs no internet connection
• Audio downloads one book at a time the first time you play it, and is kept for listening offline
• Settings shows how much space the audio uses, and can delete it

FIND YOUR WAY
• Swipe between chapters through the whole Bible
• Go straight to any book, chapter and verse
• Search for words, or type a reference such as John 3:16, 1 Cor 13 or Ps 23
• Bookmark verses and come back to them
• Picks up where you left off

MADE FOR READING
• Words added by the translators are shown in italics, as in printed King James Bibles
• Adjustable text size
• Light, Sepia and Dark themes, or follow your device's setting
• Copy or share verses with their reference

No accounts, no ads and no tracking. The app collects no personal information.
```

### Keywords (100 characters at most)

Words already in the app name (Bashbored, KJV, Bible) are searched anyway, so they are left out:

```
king james,audio,scripture,holy,offline,verse,psalms,gospel,devotional,christian,narrated,read aloud
```

### Other fields

| Field              | Value                                                                   |
| ------------------ | ----------------------------------------------------------------------- |
| Category           | Reference (primary), Books (secondary)                                  |
| Privacy Policy URL | https://github.com/squished18/kjv-bible/blob/main/PRIVACY.md            |
| Support URL        | https://github.com/squished18/kjv-bible/issues                          |
| Copyright          | 2026 David Lau                                                          |
| Price              | your choice; the app has no in-app purchases                            |
| App Privacy        | Data Not Collected                                                      |
| Age rating         | answer the questionnaire; the app has no user-generated content, web browsing, ads or purchases |

### Screenshots

App Store Connect needs iPhone screenshots at the 6.9-inch size (1320 × 2868). Because the app
also runs on iPad, it needs 13-inch iPad screenshots too (2064 × 2752). To make both sets, run:

```sh
./screenshots.sh
```

It runs a UI test (`KJVBibleUITests/ScreenshotTests.swift`) in iPhone 17 Pro Max and iPad Pro
13-inch simulators and writes `screenshots/iphone-*.png` and `screenshots/ipad-*.png`, in this
order: John 1 in the reader, John 3:16 playing aloud, Psalm 23 in the Dark theme, a search for
"eternal life", the book list, and Settings over 1 Corinthians 13 in Sepia. Upload them in that
order; the first three show in search results. The audio shot downloads John's recordings, so it
needs an internet connection.

To publish for iPhone only and skip iPad screenshots, set `TARGETED_DEVICE_FAMILY` to `"1"` in
`project.yml`.

### Notes for App Review

```
No sign-in is needed. The full Bible text is built into the app.

To hear audio narration, tap any verse to select it, then tap the Play button. The first time a
book is played, the app downloads that book's recordings from the project's GitHub release
(from under 1 MB for short books to about 60 MB for the longest) and keeps them for offline
listening. The narration voice can be changed in Settings (the "AA" button).
```

## 5. Submit

On the app's version page in App Store Connect, choose the uploaded build, fill in the listing
above, and click **Add for Review**, then **Submit for Review**.

## Licence

The app is under the GNU GPL v2, with an [additional permission](../LICENSE-APPSTORE-EXCEPTION.md)
that allows distribution through the App Store. Publishing it there is fine as long as the source
code stays available, as it is in this repository.

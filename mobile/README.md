# Shelf Mobile

Shelf Mobile is the shared React Native client for iOS and Android. It connects to the existing self-hosted Shelf server and provides:

- separate native Books and Audiobooks libraries
- native background audiobook playback with lock-screen controls
- CarPlay and Android Auto audiobook browsing by title and chapter
- server-synced playback position, including progress posted by the native player while the UI is not running
- 15-second rewind, 30-second forward, chapter controls, and 0.5x-3x speed in 0.05 increments
- complete-audiobook downloads into app-private device storage for offline playback
- the full authenticated Shelf web interface for adding titles, EPUB/PDF reading, metadata, covers, ratings, users, and Send to Kindle
- credentials in the iOS Keychain or Android Keystore-backed credential storage; media URLs use expiring bearer authorization headers
- one account with a server directory, encrypted per-server sessions, and signed-ticket switching among every server the account owns or has joined

## Server requirement

The mobile app requires the mobile authentication and progress endpoints in the adjacent Shelf server source. Deploy the root application before testing the client.

The default coordination endpoint is `https://shelf-stream.com`. A different HTTPS Shelf endpoint can be entered on the login screen. After login, the More screen lists every available server and switches by exchanging a short-lived, server-scoped ticket at the destination node; successful per-server sessions are retained in encrypted device storage. Both apps accept an `http://` address such as `http://192.168.0.83:9191` on the home network (iOS allows plain http only to local-network addresses; Android allows it anywhere in release builds); use HTTPS anywhere else.

## Installing on Android (side-load)

Shelf for Android is not in the Play Store. GitHub builds the APK:

- Every Shelf release gets a `shelf-X.Y.Z.apk` attached on its page under **Releases** on GitHub (built from that release by `.github/workflows/android.yml`).
- Every push that changes `mobile/` builds one too, kept for 14 days as the `shelf-android` artifact on that workflow run's page (it downloads as a zip holding the APK).

To install it, open the release page on the phone, tap the `.apk`, and allow your browser to install unknown apps when Android asks. To update, install the newer APK over the old one: sign-in and downloads are kept. That only works while every APK is signed with the same key, so the release key lives in the repository secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Without those secrets the workflow signs with the debug key and says so in a warning; such an APK can't update one signed with the release key (uninstall first).

The APK holds code for 64-bit and 32-bit ARM phones and for x86_64 (emulators and Chromebooks). Each run also installs it on Android 14 and Android 17 emulators, signs in to a test Shelf server started on the runner, opens the Audio tab, plays and pauses a generated audiobook with the native player, and checks that the server saved the listening position; it fails if any step does not work, and keeps screenshots of each step as the `android-smoke-test` artifact.

## Installing on iPhone (side-load)

Every GitHub release carries an unsigned `shelf-X.Y.Z.ipa` next to the APK. It is unsigned on purpose: [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io) sign it with your own Apple ID when you install it, which needs no paid developer account. With a free Apple ID the install lasts 7 days and has to be signed again (AltStore can do this automatically while your computer is on).

1. Download `shelf-X.Y.Z.ipa` from the latest release.
2. Open Sideloadly, plug in your iPhone, drag the `.ipa` in, enter your Apple ID and press Start.
3. On the iPhone, trust the developer under Settings > General > VPN & Device Management, then open Shelf.

CarPlay needs an entitlement that Apple grants only to paid developer accounts, so a side-loaded copy has no CarPlay. Casting and in-app updates are not in the iPhone app yet.

Each CI run also compiles the app, installs it on an iPhone simulator, signs in to a test Shelf server started on the runner by its network address over http, plays an audiobook for a few minutes while checking the position the server saves, pauses and reopens it where it was left, opens an EPUB in the reader and opens Full Shelf. It fails if any step does not work (Maestro flows in `e2e/ios/`, driven by `scripts/ios-smoke-test.sh`); screenshots are kept as the `ios-smoke-test` artifact.

## Development

Requirements:

- Node.js 22.11 or newer
- Android Studio, Android SDK, and JDK 17 for Android
- macOS with current Xcode and CocoaPods for iOS
- iOS 16 or later for the native audio/CarPlay library

```bash
npm install
npm run typecheck
npm run icons
```

Android:

```bash
npm run android
```

iOS (on macOS):

```bash
cd ios
pod install
cd ..
npm run ios
```

## CarPlay

The app already contains the CarPlay scene configuration, audio background mode, native browse tree, Now Playing metadata, and native transport commands. Apple must approve the Audio CarPlay entitlement for the app's bundle ID before the CarPlay app can be signed and appear on a vehicle screen.

After approval:

1. Add the CarPlay Audio capability to the Xcode target and provisioning profile.
2. Copy `ios/ShelfStreamMobile/ShelfStreamMobile.CarPlay.entitlements.example` to `ShelfStreamMobile.entitlements`.
3. Set the target's Code Signing Entitlements build setting to that file.
4. Sign with the approved profile and test with the CarPlay simulator or a vehicle.

The entitlement is intentionally not enabled in the checked-in development signing settings because Xcode cannot sign it until Apple grants that capability.

## Android Auto

The Android manifest declares a media app and the native player supplies an exported Media3 `MediaLibraryService`. Shelf publishes an Audiobooks browse category containing every title and its chapters. The car host renders the driver-safe UI and invokes native play, pause, seek, previous/next chapter, and skip controls without relying on the React Native runtime.

Test using the Android Auto Desktop Head Unit after installing a debug build on an Android phone. A release build must use a private release keystore; the generated template's debug key must not be used for store submission.

## Offline storage

The Offline mode switch downloads every chapter into the app's private documents directory and changes the queue to those local files. Removing the toggle deletes that title's local directory. Offline files are not exposed to other apps. A server connection is still required for initial login and download; previously downloaded audio can then play without network access.

## Audio library license

`@rntp/player` v5 is free for non-commercial use. Commercial distribution of Shelf Mobile requires a paid React Native Track Player license. Review `node_modules/@rntp/player/license.txt` before publishing to either app store.

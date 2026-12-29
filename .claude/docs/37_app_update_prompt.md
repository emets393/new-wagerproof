# App update pop-up

A card that tells a user a newer version of the app is in the store. It shows over the
main tabs each time they open the app, until they update or tap **Stop showing this to
me**. iOS and Android native; not on web, not in the deprecated RN app.

## Behavior

| Tap | Result |
|---|---|
| Update now | Opens the App Store / Play Store page. The card returns next launch if they did not update |
| Not now (or tap outside, or Android back) | Closes it for this session. Back next launch |
| Stop showing this to me | Silences **that one release**. The next release prompts again |

It never shows on top of the paywall, during onboarding or sign-in, or to someone already
on the newest version. A failed lookup shows nothing.

## Where the "newest version" comes from

No backend flag, so nothing has to be bumped on release.

- **iOS** — `AppUpdateService` (`WagerproofKit/Sources/WagerproofServices/`) calls
  `itunes.apple.com/lookup?bundleId=…` and compares `version` with
  `CFBundleShortVersionString` part by part (3.10.0 > 3.9.2). The card also shows the
  store's "What's New" text, first three lines. Checked on cold launch and at most every
  6 hours when the app returns to the foreground. A TestFlight build ahead of the store
  is never prompted.
- **Android** — `AppUpdateCheck` (`app/.../features/appupdate/AppUpdatePrompt.kt`) asks
  Google Play through the in-app-update library (`play:app-update-ktx`) and reads
  `availableVersionCode`. Play gives no version name or release notes, so the Android
  card has no version pill or What's New list. Sideloaded and debug builds have no Play
  record and never prompt.

The silenced release is stored on the device (`UserDefaults` `appUpdate.suppressedVersion`;
Android `SharedPreferences` `app_update_prompt`), so it is per device, not per account.

## Files

- iOS: `Features/AppUpdate/AppUpdatePromptView.swift`, presented from `App/RootView.swift`.
- Android: `features/appupdate/AppUpdatePrompt.kt`, presented from `nav/RootHost.kt`.
- Tests: `WagerproofKit/Tests/WagerproofStoresTests/AppUpdateServiceTests.swift`.

## Seeing it without a real update

- iOS: Developer settings → **Update Pop-up Preview**. Or launch with
  `-uiScreenshotMode mainTabs -offlineBackend -updatePromptPreview`.
- Android: no preview entry yet; `AppUpdatePrompt(...)` takes plain callbacks and can be
  dropped into any debug screen.

# Store files

Everything the App Store and Google Play need that can live in a public repository. Nothing here signs,
uploads or submits; those steps are the owner's ([release gates](../RELEASE.md), [checklist](checklist.md)).

| File | Content |
|---|---|
| [`listing/`](listing) | One text file per store field, English and Vietnamese, ready to paste |
| [`review-notes.txt`](review-notes.txt) | App Review notes and Play app-access instructions, without credentials |
| [`answers.md`](answers.md) | Categories, age rating, App Privacy, Data safety, export compliance |
| [`screenshots.md`](screenshots.md) | Shots, order, exact sizes and how to take them |
| [`screenshots/play/`](screenshots/play) | Google Play screenshots, by language and device |
| [`checklist.md`](checklist.md) | What is done and what only the owner can do |
| [`graphics/`](graphics) | Play icon and feature graphic; the source brand mark |

`python3 docs/store/tools/check_store_files.py` checks field lengths, avoided claims, the size, number and format of
images, and that the iOS privacy manifest names exactly the required-reason APIs the Swift source uses. Run it after every change here
and after adding a feature. `python3 docs/store/tools/render_icons.py` renders every icon from the brand mark.

## Building a release

Neither platform has a production server in the repository, and a release refuses to build on the `.invalid`
placeholder. The owner supplies the server; the relay and the sign-in redirect must be on the same host, and that
host's association files must name the app.

**iOS.** Create the untracked `ios/Config/Release.local.xcconfig` described in
[`Release.xcconfig`](../../ios/Config/Release.xcconfig), run `xcodegen generate` in `ios/`, then archive the `Dewee`
scheme. The project turns signing off, so pass it on the command line, or the archive is unsigned and cannot be
uploaded:

```sh
xcodebuild archive -project Dewee.xcodeproj -scheme Dewee -destination "generic/platform=iOS" \
  -archivePath build/Dewee.xcarchive -allowProvisioningUpdates \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES CODE_SIGN_STYLE=Automatic
```

`check-release-config.sh` runs in every archive. Raise `CURRENT_PROJECT_VERSION` in `project.yml` for every
upload.

**Android.** In `android/`:

```sh
./gradlew :app:bundleRelease \
  -Pdewee.relayBaseUrl=https://<host>/api/client/v1/ \
  -Pdewee.oauthRedirectUri=https://<host>/oauth/client/android/callback
```

The bundle is unsigned unless all four upload-key variables are set: `DEWEE_ANDROID_UPLOAD_KEYSTORE_FILE`,
`DEWEE_ANDROID_UPLOAD_KEYSTORE_PASSWORD`, `DEWEE_ANDROID_UPLOAD_KEY_ALIAS` and `DEWEE_ANDROID_UPLOAD_KEY_PASSWORD`.
A partial set, or the staging key, stops the build. Raise `versionCode` for every upload. Keep the release's
`mapping.txt`; the bundle carries a copy for Play.

**Checking only the build.** `DEWEE_ALLOW_PLACEHOLDER_RELAY=YES` (xcodebuild argument) and
`-Pdewee.allowPlaceholderRelay=true` keep the placeholder. The result reaches no server and must not be distributed;
Android refuses to combine it with upload signing.
The manual `Release candidate` workflow does this and uploads the unsigned files to its own run.

## Store rules used

Read on 2026-12-23. Check them again before submitting; the stores change them without notice.

| Rule | Source |
|---|---|
| App Store field limits | [App information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/), [version information](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/) |
| Xcode 26 and the iOS 26 SDK or later; EU trader status | [Upcoming requirements](https://developer.apple.com/news/upcoming-requirements/) |
| App Store screenshots | [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) |
| App Review | [Guidelines](https://developer.apple.com/app-store/review/guidelines/) |
| App Privacy definitions | [App privacy details](https://developer.apple.com/app-store/app-privacy-details/) |
| Privacy manifest | [Privacy manifest files](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files), [required-reason APIs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api) |
| Apple age ratings | [Values and definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) |
| Export compliance | [Overview](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/) |
| Play field limits | [Store listing](https://support.google.com/googleplay/android-developer/answer/9859152) |
| Play graphics | [Preview assets](https://support.google.com/googleplay/android-developer/answer/9866151) |
| Play target API (36 or later; the app targets 37) | [Target API level](https://developer.android.com/google/play/requirements/target-sdk) |
| Play Data safety | [Data safety form](https://support.google.com/googleplay/android-developer/answer/10787469) |
| Play account deletion | [Account deletion](https://support.google.com/googleplay/android-developer/answer/13327111) |
| Play AI content | [AI-generated content](https://support.google.com/googleplay/android-developer/answer/13985936) |
| Play closed test for new personal accounts | [Testing requirements](https://support.google.com/googleplay/android-developer/answer/14151465) |

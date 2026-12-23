# Screenshots

The shots are pictures of the apps' own screens, taken by tests with an in-memory server: on simulators of the exact
sizes for iOS, on the JVM for Android. Names and content are made up for the purpose. No real customer, person or email
address, and no feature that is off in that build. Apple asks for the app in use, not a title or sign-in screen
(guideline 2.3.3).

## Shots

Each in English and Vietnamese, in this order. The first three carry the listing. The App Store shots are in
[`screenshots/app-store/`](screenshots/app-store), by language and device:

| File | Screen |
|---|---|
| `1-answer` | A finished answer from an agent |
| `2-request` | What an agent asks to do, with Approve and Deny; an ordinary request, never a command |
| `3-tasks` | Tasks in different states; on iPad with one of them open |
| `4-steps` | The steps of a running task |
| `5-usage` | Usage and limits, read only; iPhone only, because the wide iPad window also shows the account |
| `6-replying-dark` | An answer as it is written, dark appearance |

Android marks the inbox and every request in it secure, so the system blanks them in screenshots. Do not turn the
protection off to take one. Google Play gets these shots instead, in [`screenshots/play/`](screenshots/play):

| File | Screen | Phone | Tablets |
|---|---|---|---|
| `1-answer` | A finished answer with a list, a table and a file | yes | yes |
| `2-tasks` | Tasks in different states; on the 10-inch tablet with one of them open | yes | yes |
| `3-steps` | The steps of a running task | yes | yes |
| `4-usage` | Usage and limits, read only | yes | yes |
| `5-permission` | The question before the first message | yes | no |
| `6-replying-dark` | An answer as it is written, dark appearance | yes | yes |

## Sizes

PNG or JPEG without transparency. Do not scale a shot from another size.

| Store and device | Pixels (portrait) | Number |
|---|---|---|
| App Store, iPhone with Dynamic Island, medium display | 1206 x 2622 (also accepted: 1179 x 2556) | 1 to 10, required |
| App Store, iPhone with Dynamic Island, large display | 1320 x 2868 (also accepted: 1290 x 2796, 1260 x 2736) | 1 to 10, sharper on large phones |
| App Store, iPad 13-inch | 2064 x 2752 (also accepted: 2048 x 2732) | 1 to 10, required because the app runs on iPad |
| Google Play, phone | 1080 x 1920 | 2 to 8; take at least 4 |
| Google Play, 7-inch tablet | 1440 x 2560 | 4 to 8 |
| Google Play, 10-inch tablet | 2560 x 1440 (landscape) | 4 to 8 |
| Google Play, icon | 512 x 512 | [`graphics/play-icon-512.png`](graphics/play-icon-512.png) |
| Google Play, feature graphic | 1024 x 500 | [`graphics/play-feature-1024x500.png`](graphics/play-feature-1024x500.png) |

Apple's [specification](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
names the medium display as the required iPhone size and also says that missing sizes are scaled from a larger one.
The repository holds the large display only. If App Store Connect asks for the medium one, take the same shots on a
simulator of that size.

From April 2027 Apple also requires iPhone Duo screenshots (1398 x 2034 outer, 2007 x 2853 inner) for apps made
with the iOS 27.1 SDK or later.

## Taking them

- iOS: `StoreScreenshotTests` on the 6.9-inch iPhone and the 13-inch iPad simulator
  ([ios/README.md](../../ios/README.md)). CI takes them in every run and keeps them in the artifact `ios-screens`,
  folders `store-<device>-<language>`. After a change to these screens, copy them here without transparency:

  ```sh
  python3 docs/store/tools/import_app_store_screenshots.py <folder with the unpacked artifact>
  ```

  Compare them with the release binary on a device before uploading.
- Android: the test below runs the app on the JVM at the exact sizes and writes all shots of both languages. Take
  them again after any change to these screens, from `android/`:

  ```sh
  ./gradlew :app:testDebugUnitTest --tests '*StoreScreenshotTest*' \
    -Pdewee.storeScreenshotDir="$PWD/../docs/store/screenshots/play"
  ```

  They hold the app alone, without status bar or keyboard. Compare them with the release binary on a device before
  uploading.
- Read every image at full size before uploading: no email address, token, host name or real workspace.

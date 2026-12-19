# Handoff: app identity, sign-in links and Android signing (#30)

Status on 2026-12-19. This is a continuation contract for the next session. It covers the sign-in
link identity for both platforms and the Android signing path. Each item states the intent, the
approach, the Definition of Done (DoD) and the evidence to post.

## Where things stand

**Done and verified:**

- **iOS Team ID.** `DEVELOPMENT_TEAM: BX6AY8FKFQ` (DIGITOP COMPANY LIMITED) is set in
  `ios/project.yml` by #58, which is merged.
- **iOS link file on staging.** Gateway PR nextlevelbuilder/dewee#4459 is merged and deployed to
  staging (run 49871059460, `fe5fa09`). The AASA file is live at
  `https://staging.app.dewee.sh/.well-known/apple-app-site-association`. It answers 200, names
  `BX6AY8FKFQ.com.nextlevelbuilder.dewee` and lists `/oauth/client/ios/callback`.
- **Android staging key.** The key is EC P-256 in PKCS#12 (generated with the JDK's keytool), alias `dewee-staging`, valid
  for 30 years. It lives in the owner's `ak secrets` vault, never in a repository:
  - `DEWEE_ANDROID_STAGING_KEYSTORE_P12_B64`: the keystore, base64-encoded.
  - `DEWEE_ANDROID_STAGING_KEYSTORE_PASSWORD`: the password, which is also the key password.
  - Its certificate SHA-256, a public value:
    `5E:49:A4:86:8E:B2:5E:E9:2C:AD:43:5A:6D:8B:DD:F4:61:F0:97:B7:93:05:C8:E3:63:77:6E:C3:F1:37:5F:AD`.
- **Android staging signing in CI.** #60 and #61 are merged, and the owner authorized the setup on
  2026-12-19.
  - The `staging` build type is signed only when CI supplies the key, so PR and local builds stay
    unsigned.
  - The `staging-signed` job runs on the `android-staging` environment. That environment admits
    only `main`, and its secrets are `ANDROID_STAGING_KEYSTORE_B64` and
    `ANDROID_STAGING_KEYSTORE_PASSWORD`.
  - The job fails unless `apksigner` reports the fingerprint above.
  - Run 50462841345 (`94de561`) is green and printed that fingerprint.
  - Nothing goes to Play.
  - Gotcha: the first key failed with "keystore password was incorrect". OpenSSL on Windows wrote
    a password file with one extra byte, which the GitHub secret kept. Generate keys and passwords
    with the JDK's `keytool`, for example in an `eclipse-temurin:17-jdk` container.

**Not done:**

- `https://staging.app.dewee.sh/.well-known/assetlinks.json` still answers **404**. Gateway draft
  PR nextlevelbuilder/dewee#4486 fixes it. It is held because the Gateway `dev` ship-lock was
  active.
- **The Play Console account cannot create apps yet.** It is the owner's Google Play developer account.
  Three verification steps are open:
  - identity review, pending at Google;
  - Android device verification, which needs the owner;
  - phone OTP, which needs the owner.

## Remaining items

### 1. Ship the Android staging assetlinks file

- **Intent:** let the Android app receive the sign-in callback on staging
  (`/oauth/client/android/callback`) through a verified App Link.
- **Approach:**
  - Wait until the coordinator session says the Gateway `dev` ship-lock is released.
  - Rebase #4486 on `dev` if it is behind.
  - Run an independent QA review on it. The reviewer must not be the session that wrote it.
  - Mark it ready, then merge it with squash by hand, not with `--auto`.
  - Dispatch the staging deploy at the tested `dev` head:
    `gh workflow run dewee-control-plane-beta.yaml --repo nextlevelbuilder/dewee --ref dev -f sha=<full sha>`.
  - Never deploy to production.
- **DoD:**
  - #4486 is merged into `dev` with the QA result posted on the PR.
  - A staging deploy run that contains the merge commit has succeeded.
  - `curl -s https://staging.app.dewee.sh/.well-known/assetlinks.json` returns 200 and JSON with:
    - `relation` set to `delegate_permission/common.handle_all_urls`;
    - `package_name` set to `com.nextlevelbuilder.dewee`;
    - `sha256_cert_fingerprints` containing exactly the fingerprint above.
  - The AASA file still answers 200, to show nothing regressed.
- **Evidence:** post on issue #30 the run URL, the merge commit and the two curl outputs.

### 2. Verify the staging App Link on a device

- **Intent:** prove end to end that a staging build signed in CI opens straight from the sign-in
  callback. Item 1 must be done first, so that assetlinks answers 200.
- **Approach:**
  - Download the `dewee-android-staging` APK artifact from the latest green `staging-signed` run
    on `main`. If the artifact has expired, dispatch the workflow on `main`.
  - Install it with `adb install` on a physical device.
  - Use a device on Android 12 (API 31) or later, which the `pm verify-app-links` and
    `pm get-app-links` commands need.
  - Force a fresh check with `adb shell pm verify-app-links --re-verify com.nextlevelbuilder.dewee`.
  - Sign in against staging.
  - The build type and CI job are already merged (#60, #61). There is no code to write unless
    verification fails.
- **DoD:**
  - `adb shell pm get-app-links com.nextlevelbuilder.dewee` shows `staging.app.dewee.sh` as
    `verified`.
  - The sign-in callback opens the app directly, with no browser chooser.
  - The session survives a relaunch.
- **Evidence:** the CI run URL and the `pm get-app-links` output, posted on issue #30. Record the
  device model, Android version and build in `plans/EVIDENCE.md`.

### 3. Link the owner's Google Play developer account

- **Intent:** create the Play app `com.nextlevelbuilder.dewee` and use internal testing as the
  distribution channel.
- **Approach:**
  - The owner finishes device verification and the phone OTP. These steps cannot be delegated,
    and Google's identity review must also clear.
  - Create the app.
  - Enrol in Play App Signing with a **separate production upload key**, generated with `keytool` and
    stored like the staging key. Per the owner's decision of 2026-12-19, the staging key is never
    Play's upload key or app-signing key.
  - Upload to the Play Developer API only with a service account that has least-privilege access
    to that one app. Its JSON key lives in the vault and in a GitHub environment secret.
  - No store submission and no production track without separate owner approval.
- **DoD:**
  - The app exists in Play Console.
  - An internal-testing release was uploaded by CI and installs from the Play test link on a
    physical device.
- **Evidence:** a Play Console screenshot or text showing the internal track and version code, the
  CI run URL and the device install proof, recorded in `plans/EVIDENCE.md`.

### 4. Production assetlinks with Google's signing certificate

- **Intent:** production App Links verify for builds that Google re-signs. Play replaces the
  upload signature with its app-signing key, so the staging fingerprint never matches a Play build.
- **Approach:**
  - Copy the **App signing key certificate SHA-256** from Play Console → Setup → App integrity.
  - Add `DEWEE_CLIENT_ANDROID_PACKAGE` and `DEWEE_CLIENT_ANDROID_CERT_SHA256` to the production
    Worker config. Never include the staging key's fingerprint in production.
  - Follow the Gateway production release boundary, which needs explicit owner authorization.
  - Do the same check for iOS: the production AASA needs `DEWEE_CLIENT_IOS_APP_IDS` in the
    production Worker.
- **DoD:**
  - Production `assetlinks.json` and `apple-app-site-association` both answer 200 with the right
    identities.
  - A Play-distributed build shows `verified` in `pm get-app-links` for the production host.
- **Evidence:** the curl outputs, the release run URL and the device output, posted on issue #30.

### 5. iOS sign-in callback on a device

- **Intent:** confirm that the live AASA file actually opens the app.
- **Approach:**
  - Use a signed build (team `BX6AY8FKFQ`) with the Associated Domains entitlement
    `applinks:staging.app.dewee.sh`. The entitlement is already in `ios/project.yml`; confirm it is in the signed build with
    `codesign -d --entitlements - <App>.app`.
  - Install on a physical iPhone and sign in against staging.
- **DoD:**
  - The callback URL opens the app, not Safari.
  - The session is stored in the Keychain and survives a relaunch.
- **Evidence:** the device model, iOS version and build number, plus a screen recording or log
  excerpt with no tokens visible, recorded in `plans/EVIDENCE.md`.

## Constraints that still apply

- No production deploy without the owner's go.
- Never print, commit or paste secret values. Refer to secrets by their vault refs.
- No force-push and no `--no-verify`.
- Every PR gets an independent QA review and a manual squash merge.
- Run heavy local commands through `ak host gate -- <cmd>`.
- Bash on this machine: prefix commands with `eval "$(fnm env)"`. Before calling `openssl` with a
  `/CN=...` subject, set `MSYS_NO_PATHCONV=1`.

## Open questions for the owner

- None at the moment. Play steps wait for Google's verification and the owner's approval.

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
- **Android staging upload key.** The key is EC P-256 in PKCS#12 (generated with the JDK's keytool), alias `dewee-staging`, valid
  for 30 years. It lives in the owner's `ak secrets` vault, never in a repository:
  - `DEWEE_ANDROID_STAGING_KEYSTORE_P12_B64`: the keystore, base64-encoded.
  - `DEWEE_ANDROID_STAGING_KEYSTORE_PASSWORD`: the password, which is also the key password.
  - Its certificate SHA-256, a public value:
    `5E:49:A4:86:8E:B2:5E:E9:2C:AD:43:5A:6D:8B:DD:F4:61:F0:97:B7:93:05:C8:E3:63:77:6E:C3:F1:37:5F:AD`.

**Not done:**

- `https://staging.app.dewee.sh/.well-known/assetlinks.json` still answers **404**. Gateway draft
  PR nextlevelbuilder/dewee#4486 fixes it. It is held because the Gateway `dev` ship-lock was
  active.
- **Android CI does not sign anything.** `.github/workflows/android.yml` builds `assembleDebug`
  unsigned, then runs the unit tests and lint. The repository has no secrets or variables.
  `android/app/build.gradle.kts` has no `signingConfig`. Nothing in CI is linked to the Google
  Play account `goon.nguyen@gmail.com`.
- **The Play Console account cannot create apps yet.** The account is the personal account "Zuey".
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

### 2. Sign Android builds with the staging key

- **Intent:** staging builds installed on a device are signed with the key that assetlinks names.
  Otherwise Android never verifies the link, and sign-in falls back to the browser chooser.
- **Approach:**
  - **Owner approval comes first.** `docs/RELEASE.md` says CI signing setup needs owner
    authorization.
  - Add a `staging` signing config in `android/app/build.gradle.kts`. It reads four values from
    environment variables or Gradle properties:
    - the keystore path;
    - the store password;
    - the key alias `dewee-staging`;
    - the key password (the same value as the store password).
  - When those values are missing, the build must behave exactly as today, so local and PR builds
    keep working without secrets.
  - For **local builds**, decode the keystore from the vault to a temporary file outside the repo
    with `ak secrets get ... --reveal` piped to `base64 -d`, or the vault's exec helper. Never echo
    the values, and delete the file afterwards.
  - For **CI**, store the keystore and password as GitHub Actions secrets on an environment named
    `android-staging`. Example names: `ANDROID_STAGING_KEYSTORE_B64`,
    `ANDROID_STAGING_KEYSTORE_PASSWORD`.
  - Add a separate job that builds a signed release-like staging variant. It runs only on `push`
    to `main` or on `workflow_dispatch`, never on fork PRs, so secrets never reach untrusted code.
- **DoD:**
  - PR CI stays green and still runs without secrets.
  - The signed job passes. Running `apksigner verify --print-certs` on its artifact shows the
    SHA-256 above.
  - After installing on a physical device, `adb shell pm get-app-links com.nextlevelbuilder.dewee`
    shows `staging.app.dewee.sh` as `verified`.
  - Sign-in on staging opens the app directly from the callback.
- **Evidence:** the CI run URL, the `apksigner` output and the `pm get-app-links` output. Record
  the device model, Android version and build in `plans/EVIDENCE.md`.

### 3. Link the Google Play account (`goon.nguyen@gmail.com`)

- **Intent:** create the Play app `com.nextlevelbuilder.dewee` and use internal testing as the
  distribution channel.
- **Approach:**
  - The owner finishes device verification and the phone OTP. These steps cannot be delegated,
    and Google's identity review must also clear.
  - Create the app.
  - Enrol in Play App Signing and upload the staging key as the **upload key**. The upload key is
    the key above, or a dedicated production upload key if the owner prefers to keep staging and
    production apart.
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
  upload signature with its app-signing key, so the staging fingerprint alone will not match.
- **Approach:**
  - Copy the **App signing key certificate SHA-256** from Play Console → Setup → App integrity.
  - Add `DEWEE_CLIENT_ANDROID_PACKAGE` and `DEWEE_CLIENT_ANDROID_CERT_SHA256` to the production
    Worker config. Include the upload key's fingerprint too if sideloaded builds must verify.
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
    `applinks:staging.app.dewee.sh`. Check that the entitlement is present, and add it if not.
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

- Should Play App Signing use the staging key as the upload key, or a separate production upload
  key?
- Is CI signing (item 2) authorized now, or only after the Play account is verified?

# Store questionnaires

Answers drafted from the code for the owner to enter and confirm. Answer again from the final binary if a feature,
SDK or permission changes. The owner is legally responsible for them.

## Categories

| Store | Answer |
|---|---|
| App Store | Primary Business, secondary Productivity |
| Google Play | App, category Business. Contains ads: no |

Price: free, no in-app purchases, no subscriptions. Support page <https://dewee.sh/contact>, privacy policy
<https://dewee.sh/privacy>.

## Age rating

**Apple.** Every content question (mature themes, medical, sexuality, violence, chance-based activities): none.

| Capability | Answer | Reason |
|---|---|---|
| Unrestricted web access | No | Links open in the system browser; the app has no browser |
| User-generated content | No | Apple means broad distribution; content stays in the person's workspace |
| Messaging and chat | No | People chat with agents, not with each other. Change to yes when chat between people ships |
| Social media, shared location, advertising | No | Not present |
| Parental controls, age assurance | No | Not present |

The answers alone give the lowest rating. Choose the higher rating **16+**: the privacy policy says Dewee is not
directed at children under 16, and an AI answer cannot be promised to suit a child.

**Google Play.** Target audience 18 and over, not designed for children. Content rating questionnaire: a
productivity or communication app, no violence, sexuality, language, drugs or gambling, no contact between users,
no location sharing, no digital purchases. Declare that the app has AI-generated text from a chat assistant.

## App Privacy (Apple)

Data is collected: yes. Tracking: no. Everything below is linked to the person and used only for app functionality.
The same list is in `ios/Dewee/Resources/PrivacyInfo.xcprivacy`.

| Data type | What it is |
|---|---|
| Name, email address, user ID | The signed-in account the server returns and keeps |
| Photos or videos | Images the person attaches to a message |
| Other user content | Messages, documents the person attaches, reasons given with a decision |

Not collected: location, contacts, health, financial information, purchases, browsing history, audio, device ID,
advertising data, usage analytics, crash or performance data. The app has no analytics, advertising or crash SDK.

The only permission text on iOS is `NSPhotoLibraryAddUsageDescription`: "Save Image" in the preview of a chat file adds
that picture to Photos. It cannot read the library and collects nothing. The release build fails if another one appears.

Search text is used to answer the request and is not declared as search history, because Apple counts only data kept
after the request. The owner confirms that the server does not keep it; if it does, declare Search History here and in
the manifest.

## Data safety (Google Play)

- Collects or shares required data types: yes, collects. Shares: no. Messages reach the AI provider the workspace
  chose, after the person's explicit permission in the app; Play does not count a transfer the person starts and
  expects as sharing. The owner confirms this reading.
- Encrypted in transit: yes. The network security configuration refuses cleartext.
- Account creation: yes. The app has no sign-up screen, but the sign-in page it opens makes an account for a new email
  address, and Play counts a flow the app sends people to.
- People can request deletion: yes, in the app. Play therefore also asks for a **web address** where a person can request
  deletion without the app. `https://dewee.sh/delete-account` is that page. It is on the staging site and still has to be
  published on production ([checklist](checklist.md)).

| Data type | Collected | Processed only in memory | Required | Purpose |
|---|---|---|---|---|
| Name, email address, user IDs | Yes | No | Required | App functionality, account management |
| Other in-app messages | Yes | No | Optional | App functionality |
| Photos | Yes | No | Optional | App functionality |
| Files and documents | Yes | No | Optional | App functionality |
| Other user-generated content (reasons given with a decision) | Yes | No | Optional | App functionality |
| In-app search history (search text) | Yes | Yes, once the owner confirms the server does not keep it | Optional | App functionality |

Play, unlike Apple, wants data that is only processed in memory declared too.

Permissions in the merged release manifest: `INTERNET`, and AndroidX's own signature permission
`com.nextlevelbuilder.dewee.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`, which grants nothing outside the app. No
declaration form is needed. Advertising ID: not used.

## Export compliance

The app uses only the operating system's encryption: HTTPS, the Keychain or Keystore, and hashing for the sign-in
proof. `ITSAppUsesNonExemptEncryption` is `false`, so App Store Connect does not ask for each build. The owner
confirms the answer, including for distribution in France.

## App access

Both stores need a working account. Enter it only in App Store Connect (App Review Information) and Play Console
(App access), never in this repository. Paste [`review-notes.txt`](review-notes.txt) as the notes.

# Release checklist

## Done in the repository

- [x] App icons for both platforms from the brand mark, with dark, tinted and monochrome versions
- [x] iOS privacy manifest, checked against the source by `tools/check_store_files.py`
- [x] Separate iOS Release configuration; an archive on the placeholder server fails
- [x] Android release build with R8 and resource shrinking; a bundle on the placeholder server fails
- [x] Upload signing from environment variables only; never the staging key
- [x] Version 1.0.0 on both platforms (iOS build 1, Android version code 1000001)
- [x] Android targets API 37; Play asks for 36 or later
- [x] Listing text in English and Vietnamese, review notes, questionnaire answers, screenshot plan
- [x] Support and privacy pages answer (`https://dewee.sh/contact`, `https://dewee.sh/privacy`)
- [x] App Store screenshots in English and Vietnamese for iPhone 6.9-inch and iPad 13-inch, taken from the real iOS
      screens on simulators with made-up content, checked the same way
- [x] The paths in `review-notes.txt` match the screens of both apps
- [x] Google Play screenshots in English and Vietnamese for phone, 7-inch and 10-inch tablet, drawn from the real
      Android screens with made-up content; count, size and format checked by `tools/check_store_files.py`
- [x] Manual workflow that builds unsigned release files and runs the checks

## Must be true before submitting

- [ ] Every feature the listing names works in the final binary on a physical device: chat, the approvals inbox,
      tasks, usage and account deletion. Remove the paragraph of any that does not
- [ ] The app lets a person report an offensive AI answer to the developer without leaving the app.
      [Play requires it](https://support.google.com/googleplay/android-developer/answer/13985936) of chat apps.
      Both apps have "Report this answer" under every answer, which shows the report, copies it and opens the public
      support page in the browser, where the person pastes it. Nothing is sent from inside the app, because the server
      has no address for reports. Decide whether that is enough, or add one
- [ ] The minified Android release signs in, streams a chat and restores a session on a device. The build proves
      that R8 finds every class it needs, not that the app runs
- [ ] The question before the first message says clearly who receives the message, third-party AI included
      ([guideline 5.1.2(i)](https://developer.apple.com/app-store/review/guidelines/#data-use-and-sharing)). Android says that the text goes to the AI model the workspace uses,
      that another company may run it, and that files go the same way. It cannot name the company, because the server
      does not tell the app
- [ ] `tools/check_store_files.py` passes on the release commit
- [ ] The screenshots of both stores compared with the release binary on a device ([how they are made](screenshots.md))

## Only the owner can do

**Decisions**

- [ ] Which server the store build talks to, and permission to use production
- [ ] Whether the mobile sign-in may create accounts. The web page makes one for a new email address, while the
      [release gate](../RELEASE.md) says sign-in must not. Close it on the server or change the gate. Until then the
      listing does not say that accounts cannot be created
- [ ] Sign in with Apple. Sign-in on the web offers other companies' accounts, and
      [guideline 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services) then asks for an equivalent
      private option unless an exemption applies (for example an existing business account)
- [ ] That an app without purchases is right for how plans are sold
      ([3.1.3(c) and 3.1.3(f)](https://developer.apple.com/app-store/review/guidelines/#other-purchase-methods))
- [ ] Names, listing text, age rating, privacy answers and countries

**Web pages and server**

- [ ] The privacy policy describes the mobile app: account data, messages, attachments, AI providers, deletion. It
      does not mention the app today
- [ ] A public web page to request account deletion without the app. Play requires it, because sign-in can create an
      account. Both the Android sign-in screen and its Delete account screen link to `https://dewee.sh/delete-account`,
      which answered 404 on 2026-12-23. The page is ready on `https://staging.dewee.sh/delete-account`. Publish it on
      production before submitting, or the app opens an error page
- [ ] The production server publishes the mobile sign-in clients, and its association files name this app: Team ID and
      bundle ID for iOS; for Android the **app signing** certificate from Play Console, not the upload or staging key
- [ ] A review workspace with sample data that keeps working during review, and an account whose sign-in does not
      need a code the reviewer cannot receive

**Apple**

- [ ] Agreements accepted, EU trader status declared, app record created for `com.nextlevelbuilder.dewee`
- [ ] Distribution certificate and profile with Associated Domains
- [ ] Archive with Xcode 26 or later, TestFlight on two iPhones and an iPad
- [ ] Questionnaires, review account and contact details entered in App Store Connect
- [ ] Submit, with manual release

**Google**

- [ ] Developer account verification finished
- [ ] Play App Signing on, with a new upload key kept outside the repository
- [ ] Internal test; if the account is a personal one made after 13 November 2023, a closed test with 12 testers for 14
      days before production
- [ ] Questionnaires, app access and the deletion web address entered in Play Console
- [ ] Submit, with managed publishing

# `xcodebuild -exportArchive` upload: "Failed to Use Accounts" even though Xcode is signed in

**Found:** 3 Dec 2026, iPhone app 0.2.1 (LAB-2441). It happened again for 0.3.0 and 0.3.1 on 4 Dec.

**Symptom.** `xcodebuild -exportArchive … -exportOptionsPlist build/release/ExportOptions.plist` (with `destination upload`) stops with `error: exportArchive Failed to Use Accounts`. The distribution log says `Failed to find an account with App Store Connect access for team NP93NS36XB`. The same command uploaded 0.1.0 and 0.2.0 on 2 Dec. The owner is signed in under Xcode → Settings → Accounts, and signing in again doesn't help. Running it outside the command sandbox doesn't help either. `xcodebuild archive` still works.

**Workaround (owner, about 1 minute).** Run `open ios/build/release/OneRoof-<build>.xcarchive` to open the archive in Xcode Organizer. Then click Distribute App → App Store Connect → Upload. "Uploaded with warnings" is fine.

**Lasting fix (open, LAB-2441).** Use an App Store Connect API key (App Manager role) stored in `_common/access_admin`. The upload step then passes `-authenticationKeyPath`, `-authenticationKeyID` and `-authenticationKeyIssuerID`, so it never depends on Xcode's login.

# RunTrack

A running app for iPhone and Apple Watch: track runs, see progress, get coached.

## Layout

- `App/iOS` is the iPhone app, `App/Watch` is the Apple Watch app (works without the phone).
- `Packages/RunTrackCore` holds shared logic and its unit tests.
- `project.yml` describes the Xcode project. The `.xcodeproj` is generated with
  [XcodeGen](https://github.com/yonaskolb/XcodeGen) and is not committed.

## Building

There is no local Mac in this project. Every push to `main` is built and tested by
GitHub Actions on a Mac runner (`.github/workflows/ci.yml`).

On a Mac: `brew install xcodegen && xcodegen generate && open RunTrack.xcodeproj`.

## TestFlight

`.github/workflows/testflight.yml` builds, signs and uploads to TestFlight with no Mac.
Run it from Actions > TestFlight > Run workflow (tick "Only check" to test the setup
cheaply on Linux). It needs, once:

1. App IDs `com.neolyth.runtrack` and `com.neolyth.runtrack.watchkitapp` with HealthKit
   (the workflow registers them if missing).
2. An app in App Store Connect using `com.neolyth.runtrack`.
3. An App Store Connect API key with the Admin role, saved as the Actions secrets
   `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (the whole text of the .p8 file).

Each run makes a short-lived distribution certificate and App Store profiles through the
API (`scripts/asc_signing.py`) and revokes the certificate at the end. Builds already in
TestFlight are not affected by that. The build number is the workflow's run number.

## iCloud: following and sharing

The Friends tab (follow each other, see runs and weekly progress, kudos, shared routes)
keeps its data in the public database of the iCloud container `iCloud.com.neolyth.runtrack`.
Everyone is known by a friend code; records can be read by anyone with the app but only
changed by whoever made them. Record types are in `cloudkit/schema.ckdb`.

Setup, once, all in a browser:

1. developer.apple.com > Certificates, Identifiers & Profiles > Identifiers > + >
   iCloud Containers: identifier `iCloud.com.neolyth.runtrack`.
2. Identifiers > the App ID `com.neolyth.runtrack` > tick iCloud, choose "Include CloudKit
   support", Edit, tick the container, Continue, Save.
3. CloudKit Console (icloud.developer.apple.com) > your account menu > Settings > Tokens:
   make a management token and save it as the Actions secret `CLOUDKIT_MANAGEMENT_TOKEN`.
4. Run Actions > iCloud schema (loads the schema into Development), then in CloudKit
   Console open the container and use "Deploy Schema Changes" to put it in Production.
   TestFlight builds always use Production.

Until step 2 is done, the TestFlight workflow builds without iCloud (it checks the
profile) and the Friends tab says it is not on. After changing `cloudkit/schema.ckdb`,
repeat step 4. CloudKit only accepts changes that keep existing data (adding is fine).

## Build secrets

Release builds read these GitHub Actions secrets and pass them to `xcodebuild` as build
settings. They end up in the iPhone app's Info.plist; nothing is committed.

| Secret | Build setting | Info.plist key | Used for |
| --- | --- | --- | --- |
| `STRAVA_CLIENT_ID`, `STRAVA_CLIENT_SECRET` | same names | `StravaClientID`, `StravaClientSecret` | Strava upload |
| `RUNTRACK_SECRET` (the Anthropic API key) | `ANTHROPIC_API_KEY` | `AnthropicAPIKey` | The AI coach (Claude). A key typed in Settings > AI coach takes precedence. |

The TestFlight workflow passes them (`ANTHROPIC_API_KEY: ${{ secrets.RUNTRACK_SECRET }}`);
CI and screenshot builds leave them empty.
A key built into the app can be read by anyone who has the app, so only share such builds
with people you trust, and set a monthly spend limit for the key in the Anthropic Console.

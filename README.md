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

## Build secrets

Release builds read these GitHub Actions secrets and pass them to `xcodebuild` as build
settings. They end up in the iPhone app's Info.plist; nothing is committed.

| Secret | Build setting | Info.plist key | Used for |
| --- | --- | --- | --- |
| `STRAVA_CLIENT_ID`, `STRAVA_CLIENT_SECRET` | same names | `StravaClientID`, `StravaClientSecret` | Strava upload |
| `RUNTRACK_SECRET` (the Anthropic API key) | `ANTHROPIC_API_KEY` | `AnthropicAPIKey` | The AI coach (Claude). A key typed in Settings > AI coach takes precedence. |

The release (TestFlight) workflow must pass them, for example
`xcodebuild ... STRAVA_CLIENT_ID="$STRAVA_CLIENT_ID" ANTHROPIC_API_KEY="$ANTHROPIC_API_KEY"`
with `env:` set from the secrets, e.g. `ANTHROPIC_API_KEY: ${{ secrets.RUNTRACK_SECRET }}`. CI and screenshot builds leave them empty.
A key built into the app can be read by anyone who has the app, so only share such builds
with people you trust, and set a monthly spend limit for the key in the Anthropic Console.

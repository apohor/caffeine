# Caffeine for iPhone

A native iPhone app (Swift, SwiftUI, SwiftData) that talks to a Meticulous machine on the home Wi-Fi, records shots from a Decent Scale
or Bookoo scale over Bluetooth, and asks a hosted AI coach about a shot. It needs no Caffeine server at home: shots and beans stay on the
phone.

## Layout

- `CaffeineKit/`: a Swift package with everything that needs no device: the machine's socket.io messages, the shot recorder, the two
  scales' Bluetooth messages, the scale-only shot recorder (flow from weight, auto start and stop), shot metrics and the coach API.
  `swift test --package-path ios/CaffeineKit` runs its tests on a Mac.
- `Caffeine/`: the app. `Machine/` (websocket to the machine, and finding it: each machine answers as `<model>-<serial>.local`, not
  `meticulous.local`, and advertises no Bonjour service, so the app asks every address on the phone's /24 for `/api/v1/machine`), `Scale/` (CoreBluetooth), `Store/` (StoreKit 2), `Coach/`, `Model/`
  (SwiftData), `Views/`.
- `CaffeineTests/`: the app's unit tests.
- `StoreKitConfig/Caffeine.storekit`: the two Pro products for Xcode runs and tests only. Prices there are test values.
- `project.yml`: XcodeGen manifest. The `.xcodeproj` is generated and not checked in:

```sh
brew install xcodegen
cd ios && xcodegen && open Caffeine.xcodeproj
```

CI (`.github/workflows/ios.yml`) runs the package tests and the app's unit tests on an iOS 26.2 simulator with Xcode 26.3, unsigned.

## Build settings to fill in

| Setting | Where | What |
| --- | --- | --- |
| Bundle id `dev.apohor.caffeine` | `project.yml` | Placeholder. Register the real one in the Apple developer account and change it here and on the coach service. |
| `COACH_URL` | `project.yml` or `xcodebuild COACH_URL=https://…` | The hosted coach's https address. Empty: the app shows the coach as not set up. |
| `PRIVACY_URL` | same | Privacy policy link on the paywall. App Store review expects one. |
| Product ids `dev.apohor.caffeine.pro.monthly` / `.yearly` | `Caffeine/Store/ProStore.swift` | Must match the products in App Store Connect and `COACH_PRODUCTS` on the service. |
| Signing team | Xcode, or the `testflight` environment's `APPLE_TEAM_ID` | Not in the repository. |

## TestFlight

`.github/workflows/ios-testflight.yml` (ported from Rivolt's) signs the app with Xcode's automatic cloud signing and uploads it
to TestFlight for internal testers. It runs on an `ios-vX.Y.Z` tag, or by hand once the file is on `main`, in the `testflight`
environment. That environment deploys only from `main` and `ios-v*` tags and has no required reviewer (as in Rivolt, until the
app is public), so pushing a tag uploads with no approval step. Set up so far:

1. App Store Connect has the app record "Caffeine Coach" for the bundle id `dev.apohor.caffeine` (the name "Caffeine" was
   taken; the home-screen name is still Caffeine).
2. The repository has the environment `testflight` with the secrets `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and
   `APPLE_TEAM_ID` (Rivolt's App Store Connect API key and team). Add a required reviewer there when the app goes public.
3. Optional variables in that environment: `COACH_URL` and `PRIVACY_URL`. Without `COACH_URL` the build works with the
   machine and scales and shows the coach as not set up.
4. Keep at least one device registered in the developer portal (automatic signing needs it for the archive).

An upload goes ahead only when the iPhone checks passed on the tagged commit. A manual run with `dry_run` signs and
exports without uploading.

## Not in this first build

- Live Activity for a running shot, iCloud sync between devices (needs a signed build with the CloudKit entitlement), shot compare,
  widgets and Shortcuts, camera scan of bean bags. These are in the plan for 1.1.
- Profile editing and starting a shot from the phone. The app reads the machine's live stream only.

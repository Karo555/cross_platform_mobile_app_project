# cross_platform_mobile_app_project
CPMA project winter 2026/27
Hospital Patient Tracking System - CPMA project

## Minimum platform versions

| Platform | Minimum | Where it is set |
|---|---|---|
| Android | API 24 (Android 7.0) | `minSdk` in `android/app/build.gradle.kts` |
| iOS | 15.0 | `IPHONEOS_DEPLOYMENT_TARGET` in `ios/Runner.xcodeproj/project.pbxproj` |

These are the lowest versions Flutter 3.47 supports. Both are pinned explicitly so that upgrading Flutter cannot change them without anyone noticing. If a plugin we add later (Firebase, NFC) needs a higher minimum, raise it here and in the file listed above.

## Architecture

### Folder layout

```
lib/
  main.dart   starts the app inside a Riverpod ProviderScope
  app.dart    MaterialApp + the go_router routes
  core/       shared, non-Firebase code (theme, constants, helpers)
  data/       models + repositories; the only code that talks to Firebase
  features/   one folder per feature (auth, scan, patients, transfer, history)
```

Each folder has its own `README.md` saying what belongs there. Create a feature folder when you start its issue.

### State management: Riverpod

We use [`flutter_riverpod`](https://pub.dev/packages/flutter_riverpod), without code generation.
- Firestore live updates map directly onto a `StreamProvider`, which we need for live sync between devices.
- Tests can replace a repository with a fake through `ProviderScope(overrides: ...)`, so they don't need Firebase.
- Widgets read state with `ref.watch(...)` in a `ConsumerWidget`.

### Routing: go_router

We use [`go_router`](https://pub.dev/packages/go_router), maintained by the Flutter team.
- Routes are paths, for example `/patients/:patientId`, which fits "scan a wristband, open that patient".
- The router is created in `routerProvider` (`lib/app.dart`). It can read other providers, so the login redirect is one central rule instead of a check on every screen.

## Development

### First-time setup, in order

1. Install the [prerequisites](#prerequisites).
2. `git clone https://github.com/Karo555/cross_platform_mobile_app_project.git`, then `cd cross_platform_mobile_app_project`. Run every command in this README from that folder unless it says otherwise.
3. `flutter pub get`
4. Do the [Firebase setup](#firebase-setup-4). If you are not a member of our Firebase project, do [Use your own Firebase project](#use-your-own-firebase-project) as part of it.
5. Set up Python for the [seed script](#test-data-seed-script-10).
6. [Run the app locally](#run-the-app-locally).

### Prerequisites

| Tool | Version | Needed for |
|---|---|---|
| [Flutter](https://docs.flutter.dev/get-started/install) | 3.50.1, the version CI uses. The minimum is Dart 3.13.7 (`environment` in `pubspec.yaml`) | Everything |
| [Node.js](https://nodejs.org) | 22 or above | Firebase CLI, rules tests |
| Java JDK | 25 or above | Firestore emulator |
| Python | 3.10 or above | Test data |
| [Android Studio](https://developer.android.com/studio) with an Android SDK | current | Android |
| Xcode, on a Mac | current | iOS |

`flutter doctor` shows what is missing for Android and iOS. With another Flutter version, `flutter pub get` may change `pubspec.lock`; do not commit that change.

### Run the app locally

Debug builds talk to the local Firebase emulators. `flutter run` does not start them, so use two terminals. Do the [first-time setup](#first-time-setup-in-order) once first.

1. Terminal 1, keep it running: `firebase emulators:start --only auth,firestore`
2. Terminal 2: activate the Python venv and run `python tools/seed.py` (see [Test data](#test-data-seed-script-10)). It creates the test accounts and patients.
3. Terminal 2: `flutter devices` to find the device ID.
4. Terminal 2: `flutter run -d <device-id>` with the `EMULATOR_HOST` for that device, from the table in [Point the app at the emulators](#point-the-app-at-the-emulators). A bare `flutter run` uses `10.0.2.2`, which only works from an Android emulator.
5. Sign in as `nurse1@test.local` or `doctor1@test.local`, password `test1234`.

**The app shows built-in demo patients by default, not the ones in Firestore.** To use the seeded patients, add `--dart-define=USE_FIRESTORE_DATA=true` to `flutter run`. You need it for live sync between two devices, and to see transfers in the Emulator UI. For example, on the iOS simulator:

```bash
flutter run -d <device-id> --dart-define=EMULATOR_HOST=localhost --dart-define=USE_FIRESTORE_DATA=true
```

`--dart-define` values are fixed at build time, so restart the app after changing one; hot reload keeps the old value. In VS Code, `.vscode/launch.json` has a ready-made configuration for each target. They all use the demo patients.

The Auth emulator starts empty and the app has no sign-up screen, so seed again after every emulator restart. An account you create yourself in the Emulator UI also needs a `role` custom claim (`nurse` or `doctor`), or it stops at the "no access" screen.

### Run on an iPhone

This needs a Mac with Xcode. The simulator needs no signing; a real iPhone does:

1. Open `ios/Runner.xcworkspace` in Xcode, not `Runner.xcodeproj`.
2. Under Runner > Signing & Capabilities, tick "Automatically manage signing" and choose your team. If Xcode says the bundle ID is not available, someone else's team has registered it: use your own ID, and generate the Firebase config files again with it.
3. On the iPhone, turn on Developer Mode (Settings > Privacy & Security). With a free Apple account, also trust the developer under Settings > General > VPN & Device Management after the first install.
4. Connect the iPhone and the Mac to the same Wi-Fi, and run the app with the Mac's IP as `EMULATOR_HOST` (see [Point the app at the emulators](#point-the-app-at-the-emulators)).

Do not commit the team or bundle ID that Xcode writes to `project.pbxproj`.

NFC on iOS also needs the *Near Field Communication Tag Reading* capability, which requires a paid Apple Developer account (#5). QR codes work without it once scanning is merged (#13, #14).

For Android phones, see [docs/devices.md](docs/devices.md).

### Checks

```bash
flutter analyze        # must report no issues (CI fails otherwise)
flutter test           # must pass (CI runs this too)
```

The lint rules in `analysis_options.yaml` are stricter than the Flutter defaults, for example `unawaited_futures` and `strict-casts`. The project-specific ones have a comment saying why. Even "info" findings fail `flutter analyze`, so run it before every push.

### End-to-end tests

`integration_test/` runs the real app against the emulators on a simulator or phone. It creates its own test accounts, and patient data comes from the in-app demo repository, so there is nothing to seed.

```bash
firebase emulators:start --only auth,firestore
flutter test integration_test --dart-define=EMULATOR_HOST=YOUR_EMULATOR_HOST
```

Replace `YOUR_EMULATOR_HOST` with the same value as for `flutter run` (see the table under [Point the app at the emulators](#point-the-app-at-the-emulators)).

CI runs these on an Android emulator in the `integration-test` job (#38). iOS needs a macOS runner and a signing identity (#5), so run iOS by hand and record the result in `docs/test-results.md`.

## Firebase setup (#4)

Firebase project: `patient-tracker-cpma` (Spark plan). During development the app talks to the **local Firebase Emulator Suite**, never to real data.

### One-time install
1. `npm install -g firebase-tools`
2. `java -version` must show 25 or above (firebase-tools rejects anything below 21)
3. `firebase login`. Ask Akash to add you to the project, or [use your own](#use-your-own-firebase-project).
4. FlutterFire CLI: `dart pub global activate flutterfire_cli`. If the terminal does not find `flutterfire` afterwards, add the folder that this command prints to your `PATH`.
5. On a Mac: `gem install xcodeproj`, which FlutterFire needs for iOS. This fails with the old Ruby that comes with macOS. Install a newer one with `brew install ruby` and put it first in your `PATH`.
6. Only for the Functions emulator, which nothing uses yet: `npm install` in `functions/`

On Windows, if PowerShell says running scripts is disabled, use `firebase.cmd` instead of `firebase`.

### Generate the config files (not committed)
`lib/firebase_options.dart`, `android/app/google-services.json` and `ios/Runner/GoogleService-Info.plist` are gitignored. Generate them once:

```bash
flutterfire configure --project=patient-tracker-cpma --platforms=android,ios,web --android-package-name=com.cpma.patient_tracker --ios-bundle-id=com.cpma.patientTracker --yes
```

If your copy of `lib/firebase_options.dart` was generated before web support was added (#68), run the command again. Otherwise the app throws `UnsupportedError` in the browser.

The command also rewrites `firebase.json` on one line. Unless you changed the project on purpose, undo that with `git checkout firebase.json`.

The iOS plist is only written on a Mac. CI uses the fake `lib/firebase_options.example.dart` instead (see `.github/workflows/ci.yml`).

### Use your own Firebase project
Skip this if you are a member of `patient-tracker-cpma`.

1. Create a project in the [Firebase console](https://console.firebase.google.com). The free Spark plan is enough.
2. Replace `patient-tracker-cpma` with your project ID in these files. They must all match, or accounts and data end up in different projects:
   - `.firebaserc`
   - `tools/seed.py`
   - `tools/bypass_demo.py`
   - `integration_test/support/emulator.dart`
3. Run the `flutterfire configure` command above with `--project=<your project ID>`. Keep its changes to `firebase.json`.

That is all the local emulators need. To also use the real project from the app:

4. In the console, under Authentication, turn on the **Email/Password** sign-in method.
5. Under Firestore Database, create the `(default)` database in **production mode**.
6. Deploy the security rules: `firebase deploy --only firestore:rules`. There are no indexes to deploy ([docs/schema.md](docs/schema.md#indexes)) and no functions: the app does not use any, and the Spark plan cannot deploy them.
7. Create a service account key (Project settings > Service accounts) and seed with `--cloud`, see [Test data](#test-data-seed-script-10).
8. Run the app with `--dart-define=USE_EMULATOR=false --dart-define=USE_FIRESTORE_DATA=true`.

Do not commit these changes to this repository.

### Run the emulators
```bash
firebase emulators:start --only auth,firestore
```
Auth `9099`, Firestore `8080`, Emulator UI at http://localhost:4000. Rules come from `firestore.rules`. Run `firebase emulators:start` without `--only` if you also need the Functions emulator (`5001`); run `npm install` in `functions/` first.

### Security-rules tests
`firestore-tests/` checks `firestore.rules` against the Firestore emulator: each test acts as a nurse, a doctor, a user without a role, or someone not signed in, and checks that Firestore allows or rejects the request. Run them before every PR that touches the rules:

```bash
cd firestore-tests
npm install
npm run test:emulator
```

`test:emulator` starts the Firestore emulator, runs the tests and stops it again, so no other emulator may be using port 8080. The `PERMISSION_DENIED` lines in the output are expected: they are the rejections the tests check for. CI runs these tests on every PR (`.github/workflows/rules-tests.yml`).

### UI-bypass demo (#20)
`tools/bypass_demo.py` signs in as the test accounts and sends writes straight to Firestore, without the app, to show that the backend itself rejects what a role may not do. Run it with the emulators running and seeded (see [Test data: seed script (#10)](#test-data-seed-script-10) for the Python setup):

```bash
python tools/bypass_demo.py
```

### Point the app at the emulators
Debug builds use the emulators automatically (`lib/data/firebase/firebase_setup.dart`). Tell the app where your PC is:

| Device | Command |
|---|---|
| Android emulator | `flutter run` (default host `10.0.2.2`) |
| Android phone over USB | `adb reverse tcp:9099 tcp:9099` and `adb reverse tcp:8080 tcp:8080`, then `flutter run --dart-define=EMULATOR_HOST=localhost` |
| Phone over Wi-Fi | `flutter run --dart-define=EMULATOR_HOST=<your PC's IP>` (firewall must allow ports 8080/9099) |
| iOS simulator | `flutter run --dart-define=EMULATOR_HOST=localhost`. The flag is required: the simulator cannot reach `10.0.2.2` |
| Web (Chrome) | `flutter run -d chrome --dart-define=EMULATOR_HOST=localhost`. The flag is required, because the browser cannot reach `10.0.2.2`. Without Chrome, use `-d web-server --web-port 8000` and open http://localhost:8000 in any browser |

Add `-d <device-id>` when more than one device is connected. A phone over Wi-Fi must be on the same network as the PC.

If the login screen says **"No connection. Check your network and try again."**:
1. Check that `firebase emulators:start --only auth,firestore` is still running.
2. Check that `EMULATOR_HOST` matches the device, as in the table above.
3. Over Wi-Fi, check that the firewall lets the phone reach ports `9099` and `8080` on the PC.

Add `--dart-define=USE_EMULATOR=false` only to use the real Firebase project on purpose. It needs a network connection and a real account in the project. Release and profile builds always use the real project.

## Test data: seed script (#10)

`tools/seed.py` fills the emulators with **synthetic** data: 7 locations, 15 patients (`HPT-000001` to `HPT-000015`) and 5 test accounts. It is the only place where roles are assigned (as the `role` custom claim on the account).

One-time setup (Python 3.10+):

1. Create the venv: `python -m venv tools/.venv` (on macOS and Linux: `python3 -m venv tools/.venv`)
2. Activate it, depending on your shell. Do this again in every new terminal:

| Shell | Command |
|---|---|
| PowerShell | `tools\.venv\Scripts\Activate.ps1` |
| cmd | `tools\.venv\Scripts\activate` |
| Git Bash | `source tools/.venv/Scripts/activate` |
| macOS / Linux | `source tools/.venv/bin/activate` |

3. Install the packages: `pip install -r tools/requirements.txt`

With the emulators running (`firebase emulators:start --only auth,firestore`):

```bash
python tools/seed.py            # safe to run again: nothing is duplicated
python tools/seed.py --reset    # also put every patient back to its seed values
```

Test accounts (emulator only, password `test1234`):

| Email | Role |
|---|---|
| `nurse1@test.local`, `nurse2@test.local` | nurse |
| `doctor1@test.local`, `doctor2@test.local` | doctor |
| `receptionist1@test.local` | receptionist (only the dashboard, #92) |
| `norole1@test.local` | none (should see "No access") |

The emulator forgets everything when it stops, so run the script again after each restart.

`--cloud` seeds the real project. For `patient-tracker-cpma`, only Akash runs it. It needs a service account key in `GOOGLE_APPLICATION_CREDENTIALS` (never commit the key file), a `SEED_PASSWORD` of at least 12 characters, and you type the project ID to confirm.

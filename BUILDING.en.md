# Building from Source

[中文](BUILDING.md) | English

This project is **not a plain Flutter project**: it requires patches to the Flutter SDK and a correction to the Android SDK directory layout. Missing either one fails the build. Follow the order below.

---

## 1. Requirements

| Item | Version (verified) |
|---|---|
| Flutter | 3.47.9 (Dart 3.13.7) |
| JDK | 21 (used by Gradle) |
| Android SDK | Platform 37, Build-Tools 36.0.0, Platform-Tools |
| OS | Windows 10/11 (the environment used for build verification) |

---

## 2. Mandatory prerequisites

### 2.1 Patch the Flutter SDK and material_ui

Upstream applies **26 Flutter SDK patches + 9 material_ui patches** via `lib/scripts/patch.ps1 android` (for example `MediaQuery.isTabletOf`, `TextSpan(rawText:)`). Without them, `flutter analyze lib` reports roughly 228 errors.

Caveats:

1. The script hardcodes the pub cache path to the Linux layout `~/.pub-cache/hosted/pub.dev`. On Windows the actual path is `%LOCALAPPDATA%\Pub\Cache\hosted\<host>`; apply the same patch list in the same order against the real path.
2. **material_ui patches must be applied to the copy that `package_config.json` actually resolves.** A common mistake is patching the mirror cache (`pub.flutter-io.cn`) while the build uses another copy (`pub.dev`); the symptom is `flutter analyze` passing while `flutter build bundle` reports 60+ errors.
3. The android branch of `patch.ps1` runs `git reset --hard HEAD` first, which discards other local modifications on the SDK. Be aware before re-running.

Verify: `flutter analyze lib` should report **0 error / 0 warning** (the remaining 41 infos are pre-existing upstream).

### 2.2 Correct the `android-37` directory

Recent command-line tools only ship `platforms/android-37.0`, while Gradle/AGP looks for an integer `android-37`, so the first build fails with:

```
Failed to find target with hash string 'android-37' in: <sdk>
```

Fix: copy `platforms/android-37.0` to `platforms/android-37`, then set `AndroidVersion.ApiLevel` and `Platform.Version` in the copy's `source.properties` to `37`.

### 2.3 Dependency resolution

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn      # optional if pub.dev is reachable
flutter pub get
```

If GitHub git dependencies are unreachable, use a process-scoped git rewrite (do not modify the global config):

```bash
export GIT_CONFIG_COUNT=1
export GIT_CONFIG_KEY_0=url.https://ghproxy.net/https://github.com/.insteadOf
export GIT_CONFIG_VALUE_0=https://github.com/
```

If Java compilation reports "cannot find symbol", the git dependency cache likely lost files due to the Windows MAX_PATH limit: run `git config core.longpaths true` in the cached repository, then `git checkout -- .`.

---

## 3. Build

```bash
flutter analyze lib
flutter test test/sponsor_block test/services/download   # expect 148 passed
flutter build apk --release
```

Output: `build/app/outputs/flutter-apk/app-release.apk`.

Debug and release builds share the same signing configuration (`buildTypes.all`), so they can overwrite-install each other.

---

## 4. Signing configuration

`android/key.properties` (already git-ignored; you must provide your own):

```properties
storePassword=<your-store-password>
keyPassword=<your-key-password>
keyAlias=<your-alias>
storeFile=<path to jks, resolved relative to the android/app module>
```

> This repository **does not include** the official release keystore. Generate your own for local builds; to overwrite-install an official build you must use the identical keystore.

---

## 5. Desktop (Windows / Linux)

Flutter creates directory symlinks for plugins, which requires the privilege:

- Re-toggle Developer Mode from an elevated context, or grant the "Create symbolic links" user right to your account and **sign in again**;
- Then enable the platforms:

```bash
flutter config --enable-windows-desktop --enable-linux-desktop
```

Without this, only Android can be built. Desktop runtime has not yet been verified for this project.

---

## 6. Troubleshooting

| Symptom | Cause / action |
|---|---|
| `flutter analyze lib` reports 228 errors | SDK patches missing or applied to the wrong copy |
| Only `flutter build bundle` fails | material_ui patches applied to the wrong cache path |
| `Failed to find target android-37` | The `android-37` directory copy was not created |
| `flutter pub get` complains about symlink support | Developer Mode / symlink privilege not effective |
| Java "cannot find symbol" | git dependency cache missing files (MAX_PATH) |
| Kotlin incremental cache errors | `kotlin.incremental` is already disabled in `android/gradle.properties` |
| Release build shows a blank screen | If you changed the package name: check the keep rules in `proguard-rules.pro` and the JNI class paths in `lib/utils/android/bindings.g.dart` |
| All downloads return 403 | The bilibili CDN requires a `Referer` header; verify it is sent |

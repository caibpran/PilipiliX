# PilipiliX

> A fork of [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) that turns the skip-segment feature from **server-driven** into a **local rule engine**, and adds an **optional** multi-threaded download accelerator.

[中文](README.md) | English

![license](https://img.shields.io/badge/license-GPL--3.0-blue)
![platform](https://img.shields.io/badge/platform-Android%20%7C%20Windows%20%7C%20Linux-lightgrey)
![flutter](https://img.shields.io/badge/Flutter-3.47.9-02569B)

- App name: **PilipiliX** ｜ Version: **1.0.0** ｜ Package: `com.pilipilix`
- Scope: a personal, self-buildable third-party client fork. **No bundled segment data, no upload of viewing activity.**

---

## Differences from upstream PiliPlus

| Area | Upstream PiliPlus | PilipiliX |
|---|---|---|
| Segment source | Server API (fetch / report / vote) | **Local only** (Hive), works offline |
| Skip execution | Position polling, seek to segment end | **Ported rule engine**: visit state, undo, rewind protection, overlap protection, adjacent merge |
| Category policy | 5 skip modes | **16 categories × 4 policies** (auto / manual / mark only / ignore) |
| Extra behaviors | — | Speed-up instead of skip, mute segments, pause/buffer suppression, resume preference |
| Data transfer | — | Export / import (SponsorBlock-compatible array, 3 merge strategies) |
| Download | Single stream | Optional multi-threaded range download (off by default, adaptive probe) |
| Version | 2.2.x | 1.0.0 (independent fork, upstream update check disabled) |
| Package / signing | `com.example.piliplus` / debug cert | `com.pilipilix` / own release keystore |

---

## Features

### Skip Assistant (core)

- **Local first**: segments live only on the device; no report, no voting, no port binding. Works in airplane mode.
- **Faithful engine port**: ported from `skipRules` of [BilibiliSponsorBlock/plugin](https://github.com/BilibiliSponsorBlock/plugin); 116 test cases aligned with upstream behavior.
- **Undoable and no repeated skips**: a completed skip offers undo back to the segment start; scrubbing backwards will not auto-skip again.
- **Adjacent merge**: back-to-back segments are skipped in one seek, without a one-frame flash in between.
- **Speed-up / mute**: optionally replace skipping with playback rate boost or muting, restoring the original state afterwards. A manual rate change or volume restore by the user takes ownership back.
- **Pause / buffering suppression**: no new action is started while paused or buffering; it applies after resume.
- **Import / export**: JSON array interoperable with the browser extension; merge, overwrite or skip existing.

### Download accelerator (optional)

- Multi-threaded range chunks, multiple CDN URLs with failover, resumable transfers, automatic fallback to single stream.
- **Off by default.** The adaptive mode first samples 2 MB to compare 1 vs 4 connections and only enables parallelism when throughput is ≥ 1.2×.
  > Rationale: measured on a locally proxied, aggregate-limited link, 8 connections reached only 0.85× of single stream and spreading across three hosts only 0.48× — hence not enabled by default.

### Privacy

- No telemetry, no crash reporting, no account data exfiltration.
- Only the necessary upstream requests remain (login, playback, comments, etc.); all skip-segment related calls were removed.

---

## Quick start

### Install the APK

Download `PilipiliX-1.0.0.apk` from Releases (Android 8.0+, arm64).

### Build from source

The build has non-obvious prerequisites: 35 patches applied to the Flutter SDK and a corrected `android-37` directory. **Read [BUILDING.en.md](BUILDING.en.md) first** instead of running `flutter build apk` directly.

```bash
flutter pub get
flutter analyze lib        # expect 0 error / 0 warning
flutter test test/sponsor_block test/services/download   # expect 148 passed
flutter build apk --release
```

### Using the Skip Assistant

1. Settings → Other settings → Skip Assistant → enable it;
2. Import segments from a file (this project's export format or the raw SponsorBlock array), or mark them in the post panel during playback;
3. Adjust the 16 category policies, minimum duration, speed-up rate, notifications and resume behavior as needed.

---

## Project layout

```
lib/
  services/sponsor_block/
    rule/                  # Rule engine (pure functions, ported from upstream skipRules)
    skip_runtime.dart      # Player events -> rule events -> plan application
    playback_port.dart     # Player abstraction (enables testing without a device)
    local_store.dart       # Local segment store (Hive)
  services/download/
    range_downloader.dart  # Multi-threaded range downloader
    range_speed_probe.dart # Adaptive probe (1 vs 4 connections)
  pages/sponsor_block/     # Settings page and playback-side integration
test/sponsor_block/        # 139 cases (engine / data layer / runtime)
test/services/download/    # 9 cases (downloader)
tool/acceptance/           # On-device acceptance checklist and adb helpers
tool/bench/                # Real-CDN throughput and end-to-end scripts
docs/                      # Design and engineering documents (Chinese)
```

---

## Implementation notes

| Topic | Detail |
|---|---|
| Pure engine | `evaluateRules` performs no IO and reads no clock; inputs and outputs are value types, so it can be verified without a device |
| Units | Milliseconds (`int`) inside the engine; seconds (`double`) only at the storage/export boundary |
| Seek echo suppression | A position within ±350 ms / 700 ms after our own seek is treated as an echo, not a user scrub |
| Effect ownership | Only restores rate/volume when the current value still equals our target; a user takeover releases ownership |
| Download fallback | Unknown host, no range support, or exhausted retries always fall back to a single stream |

### Verification status

| Item | Result |
|---|---|
| `flutter analyze lib` | 0 error / 0 warning (remaining 41 infos are pre-existing upstream) |
| Unit / component tests | **148 passed** |
| Android release build | Succeeded (~69 MB) |
| Real device | Redmi K60E / Android 14: auto-skip, adjacent merge, import, settings verified |
| Real CDN download | All three modes completed; MD5 identical to single stream |

---

## Known limitations

1. **On-device matrix incomplete**: 6 of the 12 acceptance scenarios (rewind, undo, pause/buffer, speed-up and manual rate change, mute, PGC/offline) are not yet verified individually due to automation timing issues. See `tool/acceptance/`.
2. **Desktop untested**: the code stays cross-platform compilable, but Windows/Linux builds require restoring the symlink privilege of Developer Mode.
3. **iOS unsupported**: out of scope.
4. **`versionCode` is 1**: every future release must increment it, otherwise it cannot upgrade in place.
5. **No data migration across package names**: migrating from upstream PiliPlus requires re-importing segments.

---

## Contributing

Issues and PRs are welcome. Suggested scope:

- Preferred: completing the on-device matrix, desktop builds, re-measuring the download accelerator on high-latency links;
- Not accepted: community servers, voting/contribution systems, bundled segment libraries — these conflict with the "local only" design.

Please make sure `flutter analyze lib` and the relevant tests pass before submitting. See [CONTRIBUTING.en.md](CONTRIBUTING.en.md).

---

## License

Released under the **GNU General Public License v3.0**; see [LICENSE](LICENSE).

Derivation and third-party notices are in [NOTICE.md](NOTICE.md) (Chinese; the content is mostly tables and proper nouns):

- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) (GPL-3.0) — base project;
- [BilibiliSponsorBlock/plugin](https://github.com/BilibiliSponsorBlock/plugin) (GPL-3.0) — source of the ported rule engine;
- [Bilibili-thread-ripper](https://github.com/MrTangLuyao/Bilibili-thread-ripper) (MIT) — scheduling ideas only; the code is a Dart reimplementation.

---

## Disclaimer

- This is an **unofficial** third-party client and is not affiliated with bilibili in any way.
- No segment data is bundled or redistributed; no capability to bypass permissions or paid content is provided.
- Third-party clients may violate the platform's terms of service; usage scope and consequences are the user's responsibility.
- For learning and personal use only; commercial use is not permitted.

---

## Acknowledgements

PiliPlus and its contributors, the BilibiliSponsorBlock project, the author of Bilibili-thread-ripper, and the open-source projects Flutter, media_kit, Hive and dio.

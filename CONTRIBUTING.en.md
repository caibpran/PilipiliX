# Contributing

[中文](CONTRIBUTING.md) | English

## Accepted scope

| Priority | Area |
|---|---|
| High | Completing the on-device acceptance scenarios (see `tool/acceptance/README.md`) |
| High | Fixing Windows / Linux desktop builds and runtime |
| Medium | Re-measuring the download accelerator on high-latency (overseas direct) links and improving scheduling |
| Medium | Behavioral alignment of the rule engine with upstream `skipRules` (new test cases first) |
| Low | Card styling and configurable options (e.g. card dwell time) |

**Not accepted**: community servers, voting/contribution systems, bundled segment libraries, or any form of data reporting. These conflict with the project's "local only" design.

## Workflow

1. Fork and create a branch: `feat/xxx` or `fix/xxx`;
2. Run the local checks:
   ```bash
   flutter analyze lib
   flutter test test/sponsor_block test/services/download
   ```
3. Changes touching build scripts or the package name must include evidence that `flutter build apk --release` succeeds;
4. In the PR description, state what changed, why, and how it was verified.

## Code conventions

- **Units**: milliseconds (`int`) inside the rule engine; seconds (`double`) only at the storage and export boundary.
- **Pure engine**: nothing under `lib/services/sponsor_block/rule/` may introduce IO, network, clock or Flutter dependencies.
- **No shared state**: `evaluateRules` must not mutate the incoming `RuleState`; return a new state.
- **Order matters**: the six engine stages are semantically ordered; any reordering requires dedicated test coverage.
- **Commit messages**: `type(scope): subject`, e.g. `fix(runtime): avoid re-taking over after user rate change`.

## Testing requirements

| Change area | Minimum requirement |
|---|---|
| Rule engine | New or changed behavior must have matching cases; must not reduce the existing 116 passing tests |
| Runtime adapter | Cover the three invariants: seek echo, effect ownership, pause/buffering |
| Downloader | Cover chunking, concurrency cap, failover, resume, backoff |
| UI | Attach screenshots or a screen recording |

## License

By submitting, you agree to license your contribution under **GPL-3.0** and to have the derivation recorded in [NOTICE.md](NOTICE.md).

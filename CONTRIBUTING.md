# Contributing to TelStorage

Thanks for taking the time to improve TelStorage! Bug reports, documentation fixes, tests, and features are all welcome.

By participating in this project you agree to follow our [Code of Conduct](CODE_OF_CONDUCT.md).

## Before you start

- Search [existing issues](https://github.com/umairahmadx/telstorage/issues) and pull requests before opening a new one.
- For larger features or design changes, open an issue first so the approach can be discussed.
- Read the engineering rules in [`.agents/AGENTS.md`](.agents/AGENTS.md) and the architecture notes in [`architecture/ARCHITECTURE.md`](architecture/ARCHITECTURE.md).
- Never include `.env` files, bot tokens, channel IDs, keystores, or personal data in issues, commits, or logs.

## Development setup

Follow the [Getting started](README.md#getting-started) guide to configure `.env`, Telegram, the reference auth endpoint, and Flutter dependencies.

## Branching and commits

- Never commit directly to `main`. Work on a dedicated branch:

  ```bash
  git checkout -b feat/short-description
  git checkout -b fix/short-description
  git checkout -b docs/short-description
  git checkout -b chore/short-description
  ```

- Use clear, imperative [Conventional Commits](https://www.conventionalcommits.org/):

  ```text
  feat(backup): add per-source skip reasons
  fix(upload): resume interrupted chunk uploads
  docs(readme): rewrite project documentation
  ```

- Keep commits focused and avoid unrelated formatting or refactoring in the same change.

## Verification

Run the following checks before opening a pull request:

```bash
dart format lib test
flutter analyze --fatal-infos
flutter test
python3 scripts/architecture_guardrails.py
python3 -m unittest discover -s scripts -p 'test_*.py' -v
```

If you change a Hive model, regenerate adapters instead of editing generated files:

```bash
dart run build_runner build --delete-conflicting-outputs
```

Bug fixes should include a regression test that fails before the fix and passes after it. UI changes should include or update widget tests where practical.

## Coding expectations

- Keep every Dart file in `lib/` under 500 lines.
- Return `Result<T>` for async operations that can fail and surface graceful fallback UI.
- Use centralized theme tokens (`AppColors` / `AppColorsExtension`) instead of hardcoded colors.
- Reuse shared components from `lib/shared/widgets/` instead of duplicating widgets.
- Respect the import boundaries enforced by `scripts/architecture_guardrails.py`.
- Do not add new `ServiceLocator.instance` calls in feature presentation files.
- Add doc comments for new classes and non-trivial public APIs.
- Never log secrets or file payload contents.

## Pull requests

1. Fill out the pull request template.
2. Link related issues.
3. Describe the change, how it was tested, and any residual risks or follow-up work.
4. Include screenshots or screen recordings for visible UI changes.
5. Update [`README.md`](README.md) or [`CHANGELOG.md`](CHANGELOG.md) when behavior, setup, or versions change.
6. Ensure CI is green.

All pull requests are squash-merged to keep `main` linear. After merging, the head branch is deleted automatically and local branches should be pruned.

## Release process (maintainers)

See the release and versioning sections of [`README.md`](README.md#ci-and-releases). In short: update `pubspec.yaml`, user-facing version text, and `CHANGELOG.md` in a pull request, merge it, then tag the merged commit as `vX.Y.Z` and push the tag. The release workflow verifies the tag matches `pubspec.yaml` and publishes APK artifacts with checksums.

## Security

Do not report security vulnerabilities through public issues. Follow [`SECURITY.md`](SECURITY.md) instead.

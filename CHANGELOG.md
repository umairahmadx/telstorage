# Changelog

All notable changes to TelStorage are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- Made the Dart formatting check a blocking quality gate now that the tree is format-clean.

### Fixed

- Formatted all Dart sources under `lib/` and `test/` with the CI Dart formatter and split large files into helpers/extensions to keep every file under the 500-line limit.
- Removed the broken Android CMake cache restore step from Flutter CI that produced false `/usr/bin/tar` cache restore failure annotations.

## [1.2.2] - 2026-12-18

### Added

- Production Android release signing via repository keystore secrets; signed releases are published as the latest non-prerelease build.

### Changed

- Upgraded Android Gradle Plugin to 9.5.3, Gradle wrapper to 9.9.3, and Kotlin Android plugin to 2.4.21 with AGP 9 compatibility settings and plugin `compileSdk` alignment.
- Updated GitHub Actions dependencies: `actions/checkout` v7, `actions/setup-java` v6, `actions/setup-python` v7, `actions/cache` v6, `actions/upload-artifact` v7, and `softprops/action-gh-release` v3.
- Updated `screen_brightness_android` to 2.1.7 for AGP 9 compatibility.
- Removed unused `docs/superpowers` and `.commandcode` folders and cleaned repository housekeeping references.
- Bumped application version to `1.2.2+3` and updated user-facing version labels.

### Fixed

- Android AAR metadata compile SDK compatibility for Flutter plugins under AGP 9.

## [1.2.1] - 2026-12-17

### Added

- Complete open-source repository documentation: rewritten `README.md`, `LICENSE` (MIT), `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `CHANGELOG.md`, issue forms, and a pull request template.
- Updated web app metadata description and manifest branding.

### Changed

- Bumped application version to `1.2.1+2` and updated user-facing version labels.
- Updated backend setup docs to use `WORKER_URL` in `.env` instead of editing source code.
- Documented optional `OPENSUBTITLES_API_KEY` in `.env.example`.

### Fixed

- Backup rules with legacy Hive rows missing appended counters now default those counters safely instead of failing to load ([#46](https://github.com/umairahmadx/telstorage/pull/46)).
- CI now validates Dependabot and fork pull requests without repository secrets ([#44](https://github.com/umairahmadx/telstorage/pull/44)).

## [1.2.0] - 2026-12-06

### Added

- Private Telegram channel storage backend with pinned metadata index, per-folder partitions, and per-file manifests.
- Streaming 19 MB chunked uploads with crash-safe per-chunk resume, SHA-256 verification, instant deduplication, and MP4 FastStart projection.
- Offline-first Hive cache, optimistic file/folder operations, and persistent sync queue with anti-reversion reconciliation.
- Folder management with rename, move, copy, delete, batch operations, search, filters, and storage analytics.
- Media viewers for images, streaming video, audio with LRCLIB lyrics, PDF documents, text/code editing, and Office fallback.
- Auto backup sources for albums and folders with scheduling, filters, retention, backfill, ledger deduplication, and backup health dashboard.
- Backup restore to device with conflict policies.
- Android share-sheet intake and public share links via storage.to with password, expiry, download cap, vanity slug, and folder ZIP sharing.
- In-app diagnostics with persisted logs, uncaught-error capture in UI and WorkManager isolates, and shareable reports.
- Architecture guardrails, Flutter CI pipeline, Dependabot configuration, and tag-driven release workflow producing signed or debug-signed Android APKs with SHA-256 checksums.

[1.2.2]: https://github.com/umairahmadx/telstorage/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/umairahmadx/telstorage/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/umairahmadx/telstorage/releases/tag/v1.2.0

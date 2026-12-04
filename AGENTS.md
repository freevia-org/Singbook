# Singbook contributor instructions

This repository contains the Flutter mobile app. The Dart package is `singbook`
and the Android application ID and iOS bundle ID are `org.freevia.singbook`.
Earlier test installs used `org.freevia.verse`; preserve their data and use
explicit library export/import when moving to the release app. Keep existing
database names and `x_verse` ChordPro payloads, timing, and provenance compatible.

## Development

- Localize user-facing strings in the ARBs under `lib/l10n`. Regenerate Dart
  output with `flutter gen-l10n` after integrating the source translations.
- Preserve themes, text scaling, accessibility, RTL behavior, phone/tablet
  layouts, and portrait/landscape support.
- Use `scripts/build-android.ps1` for Android builds. Keep ignored local
  credentials, signing files, generated outputs, and caches out of commits
  and messages.

## Release numbering

- Use exactly one canonical `MAJOR.MINOR.PATCH+BUILD` value in `pubspec.yaml`.
  For example, `1.0.51+51` is followed by `1.0.52+52`. Keep `BUILD` monotonic
  across version changes, and derive store-specific numeric identifiers from
  this tuple rather than maintaining an independent code. For cross-store
  alignment with Microsoft's package format, the Singbook release `PATCH` and
  `BUILD` components advance together.
- Update `pubspec.yaml`, `lib/ui/app_version.dart`,
  `lib/providers/transport.dart`, and the current README release example
  together. Run the existing displayed-version and User-Agent drift checks.
- One release uses the same number for its APK, AAB, internal testing and
  production promotion. Retrying its build does not create a new release.
  Preserve published history and verified artifacts; never reset a build number.
- Tag each platform release on its built commit as
  `<platform>-v<MAJOR.MINOR.PATCH>-build<BUILD>` (`docs/release-tags.md`).
  Never move or delete a release tag.

## Subagents and shared work

- Use subagents for substantial independent tasks when parallel work helps.
  Prefer Luna for bounded implementation, investigation, and review, following
  the user's model preference. Keep one coordinator responsible for integration.
- Give each agent a concrete objective, relevant interfaces, acceptance criteria,
  file ownership, and resource limits. Do not include secrets. Further delegation
  needs the coordinator's assignment.
- Inspect `git status` before editing. Treat pre-existing changes as another
  contributor's work until ownership is clear. Never reset, clean, overwrite,
  or stash shared work without coordination.
- Keep one writer per file and one owner per device/build output directory.
  Reviewers send findings to the owner rather than making competing edits.
  Use isolated worktrees when independent builds or edits require them.
- Coordinate model/interface changes and localization regeneration before
  combining dependent work. Do not duplicate an already completed investigation.
- Report changed files, base commit, validation results, limitations, and whether
  work is ready. Distinguish local preparation from integrated or installed work.
  Explicitly lift temporary file/build/device reservations after handoff.
- Stage only owned, reviewed files. Avoid blanket staging in dirty shared
  checkouts. Do not commit another session's unfinished work.

## Integration and validation

- Use the public repository's current history. Older local Singbook histories
  predate the public repository recreation: port bounded changes onto clean
  history rather than merging or pushing those old refs.
- Review actual diffs and resolve overlaps while preserving accepted behavior.
  Agent reports alone are not sufficient integration evidence.
- Run focused meaningful checks, then appropriate combined checks. Repeat them
  when subsequent changes invalidate results; avoid redundant broad runs.
- Inspect fresh screenshots for visual changes, including compact screens,
  large text, localization, themes, and relevant orientations. Widget geometry
  tests do not replace visual review.
- Keep source commits, test evidence, and built artifacts traceable. Do not
  overwrite verified artifacts with stale or overlapping builds.
- Report actual checks and material limitations. Account for outstanding
  delegated work before claiming completion.

## Android devices

- Run `adb devices` first and reuse the existing emulator when available.
- Coordinate physical-device use with its current owner. Preserve app data;
  do not uninstall or clear a physical app to work around an install failure.
- Flutter integration tests uninstall their application package at teardown by
  default. Use an isolated test installation without a user library, and pass
  `--no-uninstall` whenever package retention is required. A later
  `adb install -r` cannot recover data from a package already uninstalled.
- Before testing an existing installation, preserve a complete, consistent
  library snapshot and verify song IDs and content hashes after normal launch.
  Check signer/version compatibility before installing: Flutter can also retry
  a failed installation by uninstalling the package. Never allow that fallback
  against an installation whose data must be preserved.
- Serialize operations sharing build directories or device state. Do not stop
  unrelated processes or reset an ADB server used by another session.

# Release tags

Every platform release is tagged on the exact commit it was built from, so a
store build or download can always be traced back to its source.

## Scheme

```
<platform>-v<MAJOR.MINOR.PATCH>-build<BUILD>
```

`<platform>` is one of `android`, `ios`, `macos`, `windows` or `linux`. The
version and build are the canonical `MAJOR.MINOR.PATCH+BUILD` value from
`pubspec.yaml` at the tagged commit (see "Release numbering" in `AGENTS.md`).
Git allows `+` in tag names, but it is awkward in URLs and shells, so the build
is written as `-build<BUILD>`. Examples:

| Release | Tag |
| --- | --- |
| Android 1.0.56+56 on Play | `android-v1.0.56-build56` |
| iOS 1.0.56+56 on TestFlight/App Store | `ios-v1.0.56-build56` |
| macOS 1.0.56+56 | `macos-v1.0.56-build56` |
| Microsoft Store 1.0.56+56 | `windows-v1.0.56-build56` |
| Linux 1.0.55+55 prerelease | `linux-v1.0.55-build55` (already in use) |

Store-specific numbers, such as the Play `versionCode`, are derived from the
same tuple and go in the tag message rather than the tag name.

## Rules

- One tag per platform per release. Several platforms built from the same commit
  get one tag each.
- A tag is never moved or deleted. A retried build or a track promotion keeps
  the same release number and therefore the same tag.
- Tag only a commit that is on GitHub and built with a clean working tree. A
  build with uncommitted changes is not releasable (the build scripts warn).
- Tag once the package is verified and handed to its store or release page, not
  for previews or local validation builds.

## Who creates the tag

| Platform | Built by | Tag created by |
| --- | --- | --- |
| Linux | `release-linux.yml` | The same workflow, as the GitHub prerelease tag on the built commit. |
| Windows | `ci.yml` bundle, packaged by `package-windows-store-release.yml` | The packaging workflow's `tag` job, after the MSIX smoke test passes, on the pinned release head. |
| Android | `scripts/build-android.ps1` | Dispatch `tag-release.yml` after the AAB is verified and uploaded. |
| iOS | `scripts/build-ios.sh` | Dispatch `tag-release.yml` after the IPA is uploaded. |
| macOS | `scripts/build-macos.sh` | Dispatch `tag-release.yml` after the signed export is published. |

The local build scripts print the commit and the exact command at the end of a
release build. macOS also records it in the build evidence as
`source-commit.txt`. For example:

```sh
gh workflow run tag-release.yml --ref main \
  -f platform=android \
  -f commit=<full 40-character SHA> \
  -f expected_version=1.0.56+56 \
  -f note="Play versionCode 100056056"
```

The same run can be started from the Actions tab ("Tag a platform release").

## What `tag-release.yml` checks

- It runs only from `main` and only creates tags; it uploads nothing to any
  store.
- The commit must exist in the repository as a full SHA.
- The version comes from `pubspec.yaml` at that commit. If `expected_version`
  is given, it must match, which catches a package built from a different
  commit than the one entered.
- If the tag already exists on the same commit, the run succeeds without
  changes. If it exists on a different commit, the run fails and leaves it.
- New tags are annotated with the platform, commit, workflow run and optional
  note.

## Older tags

Tags created before this scheme are left as they are: plain `v0.2.16` to
`v0.2.26` (GitHub Android/desktop downloads) and `macos-v0.2.17`. Missing tags
for past releases can be added with the same dispatch when the built commit is
known, for example from a Windows release pin or macOS `source-commit.txt`.

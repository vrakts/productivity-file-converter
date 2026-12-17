# Notes for Claude

## Pull requests, merging and releases (owner's standing rule)

- For your own pull requests in this repository, enable auto-merge
  (squash is not required; use the merge method GitHub offers) and let the
  PR merge once the required checks pass. If the `main` ruleset lists no
  required status checks, wait until every job of the Build workflow is
  green before enabling auto-merge.
- Bump the version for a release **only when the owner asks for one**.
  To release, raise `version:` in `pubspec.yaml` (e.g. `1.0.0+1` →
  `1.1.0+2`: semver before `+`, build number after it, always increasing)
  in a PR. When that PR merges, the Build workflow publishes GitHub Release
  `v<version>` with the Android, Windows, Linux, macOS and web builds.
- Never create or push release tags by hand; the workflow does it.

## Checks before pushing

```bash
flutter analyze
flutter test
```

`flutter test integration_test -d linux` runs the OCR and rendering tests
in the real app (needs a display, e.g. `xvfb-run`, and `tesseract`).

## Layout

- `lib/core`: pure Dart conversion engine (no Flutter imports).
- `lib/services`: engine selection, LibreOffice, OCR, file output.
- `lib/app`, `lib/ui`: state and interface; texts live in `lib/app/strings.dart` (Greek and English).
- `third_party/tesseract_ocr`: patched plugin copy, see its `VENDORED.md`.

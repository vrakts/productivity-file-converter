# Vendored copy of `tesseract_ocr` 0.6.0

Source: https://pub.dev/packages/tesseract_ocr (BSD 3-Clause, see LICENSE).

Changes for File Converter:

- Only the Android, iOS and web implementations are kept. The published
  macOS plugin declares `sharedDarwinSource` but ships its code in `macos/`,
  so macOS builds fail; the Linux plugin requires `libtesseract-dev` at build
  time. On desktop the app calls the `tesseract` program directly instead
  (see `lib/services/ocr/`).
- Removed the example, tests and promotional images.

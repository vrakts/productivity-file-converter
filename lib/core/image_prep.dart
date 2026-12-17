/// Prepares images for text recognition (pure Dart).
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'util.dart';

/// Decodes any supported image, converts it to greyscale and scales it to a
/// size Tesseract reads well, then encodes it as PNG. Multi-page TIFF and
/// animated GIF files give one PNG per frame.
List<Uint8List> prepareForOcr(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  if (decoder == null) throw ConversionException('Unsupported or damaged image.');
  final decoded = decoder.decode(bytes);
  if (decoded == null) throw ConversionException('Unsupported or damaged image.');
  final frames = decoded.numFrames > 1 && decoder is img.TiffDecoder
      ? decoded.frames
      : [decoded.frames.isEmpty ? decoded : decoded.frames.first];
  return [for (final f in frames) _prepare(f)];
}

Uint8List _prepare(img.Image image) {
  // Phone photos are stored sideways with an EXIF orientation tag.
  var im = image.exif.imageIfd.hasOrientation ? img.bakeOrientation(image) : image;
  // Flatten transparency onto white.
  if (im.hasAlpha) {
    final bg = img.Image(width: im.width, height: im.height)..clear(img.ColorRgb8(255, 255, 255));
    im = img.compositeImage(bg, im);
  }
  im = img.grayscale(im);
  final longest = im.width > im.height ? im.width : im.height;
  if (longest < 1200) {
    // Small text is recognised much better when enlarged. Whole factors
    // keep strokes sharp.
    final factor = (1800 / longest).ceilToDouble().clamp(1.0, 3.0);
    im = img.copyResize(im,
        width: (im.width * factor).round(), height: (im.height * factor).round(), interpolation: img.Interpolation.linear);
  } else if (longest > 4200) {
    final factor = 4200 / longest;
    im = img.copyResize(im,
        width: (im.width * factor).round(), height: (im.height * factor).round(), interpolation: img.Interpolation.average);
  }
  return img.encodePng(im, level: 1);
}

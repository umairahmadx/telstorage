/*
 * File: thumbnail_image_decoder.dart
 * Description: Modular image thumbnail decoder supporting all 33 raster, RAW camera, vector, and advanced image formats.
 */

import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image/image.dart' as img;
import '../theme/app_colors.dart';
import 'app_logger.dart';
import 'app_mime_helper.dart';
import 'media_preview_helper.dart';
import 'thumbnail_generator.dart';

/// Helper class specializing in image thumbnail decoding across all media formats.
class ThumbnailImageDecoder {
  ThumbnailImageDecoder._();

  /// Maximum target dimension for thumbnails.
  static const int maxDimension = 400;

  /// Compression quality for thumbnail output.
  static const int quality = 80;

  /// Decodes and generates a <= 50KB JPEG thumbnail from arbitrary image bytes and filename.
  static Future<Uint8List?> decodeThumbnail({
    required Uint8List bytes,
    required String filename,
    required String mimeType,
  }) async {
    final lower = filename.toLowerCase();
    final ext = lower.contains('.') ? lower.split('.').last : '';

    // 1. Vector SVG rendering
    if (ext == 'svg' || mimeType == 'image/svg+xml') {
      final svgThumb = await _renderSvgThumbnail(bytes);
      if (svgThumb != null) return svgThumb;
    }

    // 2. Camera RAW & HEIC/HEIF: Embedded JPEG extraction
    if (AppMimeHelper.cameraRawExtensions.contains(ext) ||
        ext == 'heic' ||
        ext == 'heif' ||
        mimeType == 'image/heic' ||
        mimeType == 'image/heif') {
      final embedded =
          await compute(MediaPreviewHelper.extractEmbeddedJpeg, bytes);
      if (embedded != null) {
        final thumb = await _downsampleAndCompress(embedded);
        if (thumb != null) return thumb;
      }
    }

    // 3. DOS EPS Binary Header: Embedded TIFF extraction
    if (ext == 'eps') {
      final tiffBytes = MediaPreviewHelper.extractDosEpsTiff(bytes);
      if (tiffBytes != null) {
        final decodedTiff = img.decodeTiff(tiffBytes);
        if (decodedTiff != null) {
          final encoded = _resizeAndEncode(decodedTiff);
          if (encoded != null) return encoded;
        }
      }
    }

    // 4. JPEG 2000 (JP2 / J2K / JPX)
    if (AppMimeHelper.jpeg2000Extensions.contains(ext) ||
        mimeType.contains('jp2') ||
        mimeType.contains('jpeg2000')) {
      final decodedJ2k =
          await compute(MediaPreviewHelper.decodeJpeg2000, bytes);
      if (decodedJ2k != null) {
        final encoded = _resizeAndEncode(decodedJ2k);
        if (encoded != null) return encoded;
      }
    }

    // 5. JPEG XL (JXL)
    if (ext == 'jxl' || mimeType == 'image/jxl') {
      final decodedJxl = await compute(MediaPreviewHelper.decodeJpegXl, bytes);
      if (decodedJxl != null) {
        final encoded = _resizeAndEncode(decodedJxl);
        if (encoded != null) return encoded;
      }
    }

    // 6. Hardware-accelerated Skia downsampling (JPG, PNG, WebP, GIF, BMP, ICO, AVIF)
    try {
      final decoded = await _decodeWithSkia(bytes);
      if (decoded != null) {
        return _resizeAndEncode(decoded);
      }
    } catch (e) {
      AppLogger.d('Native image codec decode failed/skipped: $e',
          tag: 'ThumbnailImageDecoder');
    }

    // 7. General fallback decode via background isolate (TIFF, BMP variants, etc.)
    try {
      final isolateResult = await compute(_isolateProcessImage, bytes);
      if (isolateResult != null &&
          isolateResult.length <= ThumbnailGenerator.maxByteSize) {
        return isolateResult;
      }
    } catch (_) {}

    return null;
  }

  /// Renders scalable vector graphics to a 400px JPEG thumbnail.
  static Future<Uint8List?> _renderSvgThumbnail(Uint8List bytes) async {
    try {
      final rawSvg = utf8.decode(bytes, allowMalformed: true);
      final PictureInfo pictureInfo =
          await vg.loadPicture(SvgStringLoader(rawSvg), null);
      ui.Picture? scaledPicture;
      ui.Image? rendered;
      try {
        final size = pictureInfo.size;
        final double targetDim = maxDimension.toDouble();

        final double originalW = size.width > 0 ? size.width : targetDim;
        final double originalH = size.height > 0 ? size.height : targetDim;

        // Calculate scale to fit inside 400x400 box preserving aspect ratio
        final double scaleX = targetDim / originalW;
        final double scaleY = targetDim / originalH;
        final double scale = scaleX < scaleY ? scaleX : scaleY;

        final int targetW = (originalW * scale).round().clamp(1, maxDimension);
        final int targetH = (originalH * scale).round().clamp(1, maxDimension);

        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);

        // Dark neutral surface (AppColors.navy800) prevents harsh white boxes on dark theme
        final bgPaint = ui.Paint()..color = AppColors.navy800;
        canvas.drawRect(
          ui.Rect.fromLTWH(0, 0, targetW.toDouble(), targetH.toDouble()),
          bgPaint,
        );

        final double dx = (targetW - (originalW * scale)) / 2;
        final double dy = (targetH - (originalH * scale)) / 2;
        canvas.translate(dx, dy);
        canvas.scale(scale, scale);
        canvas.drawPicture(pictureInfo.picture);

        scaledPicture = recorder.endRecording();
        rendered = await scaledPicture.toImage(targetW, targetH);

        final ByteData? byteData =
            await rendered.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final decoded = img.decodeImage(byteData.buffer.asUint8List());
          if (decoded != null) {
            final encoded =
                Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
            return ThumbnailGenerator.compressUnder50KB(encoded);
          }
        }
      } finally {
        rendered?.dispose();
        scaledPicture?.dispose();
        pictureInfo.picture.dispose();
      }
    } catch (e) {
      AppLogger.d('SVG thumbnail rendering failed: $e',
          tag: 'ThumbnailImageDecoder');
    }
    return null;
  }

  /// Downsamples an image buffer to 400px and compresses to <= 50KB.
  static Future<Uint8List?> _downsampleAndCompress(Uint8List candidate) async {
    try {
      final decoded = await _decodeWithSkia(candidate);
      if (decoded != null) return _resizeAndEncode(decoded);
    } catch (_) {}
    try {
      final isolateResult = await compute(_isolateProcessImage, candidate);
      if (isolateResult != null) return isolateResult;
    } catch (_) {}
    return null;
  }

  /// Decodes using the platform codec within the 400px box, preserving aspect
  /// ratio without upscaling, then resizes to the bounded thumbnail box.
  static Future<img.Image?> _decodeWithSkia(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final size = boundedDecodeSize(descriptor.width, descriptor.height);
      final ui.Codec codec = await descriptor.instantiateCodec(
        targetWidth: size.width,
        targetHeight: size.height,
      );
      try {
        final ui.FrameInfo fi = await codec.getNextFrame();
        try {
          final ByteData? byteData = await fi.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (byteData == null) return null;
          return img.decodeImage(byteData.buffer.asUint8List());
        } finally {
          fi.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  /// Computes decode dimensions that fit inside [maxDimension] while
  /// preserving aspect ratio and never upscaling either axis.
  @visibleForTesting
  static ({int width, int height}) boundedDecodeSize(int width, int height) {
    if (width <= 0 || height <= 0) {
      return (width: maxDimension, height: maxDimension);
    }
    if (width <= maxDimension && height <= maxDimension) {
      return (width: width, height: height);
    }
    if (width >= height) {
      final targetH = (height * maxDimension / width).round();
      return (width: maxDimension, height: targetH.clamp(1, maxDimension));
    }
    final targetW = (width * maxDimension / height).round();
    return (width: targetW.clamp(1, maxDimension), height: maxDimension);
  }

  /// Resizes [img.Image] and encodes to compressed JPEG.
  static Uint8List? _resizeAndEncode(img.Image decoded) {
    int targetW = decoded.width;
    int targetH = decoded.height;
    if (targetW > maxDimension || targetH > maxDimension) {
      if (targetW >= targetH) {
        targetH = (targetH * maxDimension / targetW).round();
        targetW = maxDimension;
      } else {
        targetW = (targetW * maxDimension / targetH).round();
        targetH = maxDimension;
      }
    }
    targetW = targetW.clamp(1, maxDimension);
    targetH = targetH.clamp(1, maxDimension);
    final resized = img.copyResize(decoded, width: targetW, height: targetH);
    final encoded =
        Uint8List.fromList(img.encodeJpg(resized, quality: quality));
    return ThumbnailGenerator.compressUnder50KB(encoded);
  }

  /// Background isolate processing for standard image resizing.
  static Uint8List? _isolateProcessImage(Uint8List bytes) {
    try {
      final decoded = img.decodeImage(bytes);
      if (decoded != null) {
        return _resizeAndEncode(decoded);
      }
    } catch (_) {}
    return null;
  }
}

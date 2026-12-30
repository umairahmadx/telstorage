/*
 * File: thumbnail_generator.dart
 * Description: Generates 400px high-efficiency media previews compressed to <= 50KB for images, videos, PDFs, APKs, and code/text files, strictly preserving non-1:1 aspect ratios.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;
import 'package:archive/archive.dart';
import 'package:pdfx/pdfx.dart';
import '../constants/app_constants.dart';
import '../theme/app_colors.dart';
import '../utils/app_logger.dart';
import 'app_mime_helper.dart';
import 'thumbnail_image_decoder.dart';

import 'thumbnail_helper_native.dart'
    if (dart.library.js_interop) 'thumbnail_helper_web.dart';

/// Holds compressed thumbnail bytes and file format extension.
class ThumbnailResult {
  /// Binary payload of the compressed thumbnail.
  final Uint8List bytes;

  /// Target file extension (e.g. 'jpg').
  final String extension;

  /// Constructs ThumbnailResult.
  const ThumbnailResult(this.bytes, this.extension);
}

/// Central generator creating 400px previews compressed to <= 50KB with aspect ratio preservation.
class ThumbnailGenerator {
  /// Maximum width/height dimension for generated thumbnails (400px).
  static const int maxDimension = AppConstants.thumbnailMaxDimension;

  /// Default compression quality percentage (80%).
  static const int quality = AppConstants.thumbnailQuality;

  /// Strict 50 KB ceiling limit for thumbnail file sizes.
  static const int maxByteSize = AppConstants.thumbnailMaxByteSize;

  /// Supported code and text extensions for canvas snippet previews.
  static const Set<String> codeExtensions = {
    'dart',
    'json',
    'txt',
    'md',
    'py',
    'js',
    'ts',
    'html',
    'css',
    'yaml',
    'yml',
    'xml',
    'log',
    'sh',
    'sql',
    'cpp',
    'c',
    'h',
    'java',
    'kt',
    'rs',
  };

  /// Ensures thumbnail output stays within 400px and under 50KB without ratio distortion.
  static Uint8List? compressUnder50KB(Uint8List rawBytes) {
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        return rawBytes.length <= maxByteSize ? rawBytes : null;
      }
      final oversized =
          decoded.width > maxDimension || decoded.height > maxDimension;
      if (!oversized && rawBytes.length <= maxByteSize) return rawBytes;
      int q = quality;
      int maxDim = maxDimension;
      while (maxDim >= 100) {
        int targetW = decoded.width;
        int targetH = decoded.height;
        if (targetW >= targetH) {
          targetH = (targetH * maxDim / targetW).round();
          targetW = maxDim;
        } else {
          targetW = (targetW * maxDim / targetH).round();
          targetH = maxDim;
        }
        final resized = img.copyResize(
          decoded,
          width: targetW.clamp(1, maxDim),
          height: targetH.clamp(1, maxDim),
        );
        final encoded = Uint8List.fromList(img.encodeJpg(resized, quality: q));
        if (encoded.length <= maxByteSize) return encoded;
        if (q > 30) {
          q -= 15;
        } else {
          maxDim -= 50;
          q = 75;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Generates a 400px JPEG thumbnail with max 50KB size for the given file data or path.
  static Future<ThumbnailResult?> generate({
    Uint8List? bytes,
    String? filePath,
    required String filename,
    required String mimeType,
  }) async {
    try {
      Uint8List? thumbBytes;
      const ext = 'jpg';
      final lowerName = filename.toLowerCase();
      final fileExt = lowerName.contains('.') ? lowerName.split('.').last : '';

      Uint8List? effectiveBytes = bytes;

      if (mimeType.startsWith('video/')) {
        // Zero-copy direct video path: Never load 1GB/100GB video bytes into Dart heap!
        thumbBytes = await generateVideoThumbnail(
          effectiveBytes ?? Uint8List(0),
          filename,
          sourceFilePath: filePath,
        );
        if (thumbBytes == null &&
            effectiveBytes != null &&
            effectiveBytes.isNotEmpty) {
          thumbBytes = await generateImageThumbnail(
            effectiveBytes,
            filename: filename,
            mimeType: mimeType,
          );
        }
      } else if (codeExtensions.contains(fileExt) ||
          mimeType.startsWith('text/') ||
          mimeType.contains('json') ||
          mimeType.contains('javascript')) {
        // Read ONLY the first 4 KB header for text/code preview without loading entire log/file
        if (effectiveBytes == null && filePath != null && filePath.isNotEmpty) {
          effectiveBytes =
              await ThumbnailHelper.readHeaderBytes(filePath, 4096);
        }
        if (effectiveBytes != null && effectiveBytes.isNotEmpty) {
          thumbBytes = await generateCodeThumbnail(effectiveBytes, filename);
        }
      } else {
        // For images, PDFs, APKs, etc., only read file from disk if <= 50 MB ceiling
        if (effectiveBytes == null && filePath != null && filePath.isNotEmpty) {
          final size = ThumbnailHelper.getFileSize(filePath);
          if (size == null || size <= 50 * 1024 * 1024) {
            effectiveBytes = await ThumbnailHelper.readFileBytes(filePath);
          }
        }

        if (effectiveBytes != null) {
          if (mimeType.startsWith('image/') ||
              AppMimeHelper.isImageExtension(filename)) {
            thumbBytes = await generateImageThumbnail(
              effectiveBytes,
              filename: filename,
              mimeType: mimeType,
            );
          } else if (mimeType == 'application/pdf' || fileExt == 'pdf') {
            thumbBytes = await generatePdfThumbnail(effectiveBytes);
          } else if (fileExt == 'apk' ||
              mimeType.contains('android.package-archive')) {
            thumbBytes = await generateApkThumbnail(effectiveBytes);
          }
        }
      }

      if (thumbBytes == null &&
          effectiveBytes != null &&
          (mimeType.startsWith('image/') ||
              AppMimeHelper.isImageExtension(filename))) {
        try {
          thumbBytes = await generateImageThumbnail(
            effectiveBytes,
            filename: filename,
            mimeType: mimeType,
          );
        } catch (_) {}
      }

      if (thumbBytes != null) {
        final compressedBytes = compressUnder50KB(thumbBytes);
        if (compressedBytes != null && compressedBytes.length <= maxByteSize) {
          return ThumbnailResult(compressedBytes, ext);
        }
      }
    } catch (e) {
      AppLogger.w('Thumbnail generation failed for $filename ($mimeType): $e',
          tag: 'ThumbnailGenerator');
    }
    return null;
  }

  /// Generates image thumbnail scaled proportionally to max 400px preserving original aspect ratio.
  static Future<Uint8List?> generateImageThumbnail(
    Uint8List bytes, {
    String filename = '',
    String mimeType = '',
  }) async {
    return ThumbnailImageDecoder.decodeThumbnail(
      bytes: bytes,
      filename: filename,
      mimeType: mimeType,
    );
  }

  /// Extracts JPEG video frame thumbnail scaled to max 400px at 80% quality.
  static Future<Uint8List?> generateVideoThumbnail(
    Uint8List videoBytes,
    String filename, {
    String? sourceFilePath,
  }) async {
    final sourcePath = sourceFilePath ??
        await ThumbnailHelper.prepareVideoSource(videoBytes, filename);
    try {
      final uint8list =
          await ThumbnailHelper.extractVideoThumbnailData(sourcePath);
      if (uint8list == null) return null;
      return compressUnder50KB(uint8list);
    } catch (e) {
      AppLogger.d('Video thumbnail extraction skipped: $e',
          tag: 'ThumbnailGenerator');
      return null;
    } finally {
      if (sourceFilePath == null) {
        ThumbnailHelper.cleanVideoSource(sourcePath);
      }
    }
  }

  /// Renders PDF first-page preview scaled proportionally to max 400px.
  ///
  /// Uses [runZonedGuarded] because `pdfx`'s `PdfDocument.openData` throws
  /// `PlatformNotSupportedException` through a Dart Zone callback on
  /// unsupported platforms (e.g. Linux CI runners), which escapes a normal
  /// `try/catch`. The guarded zone captures these zone-level errors and
  /// returns `null` gracefully.
  static Future<Uint8List?> generatePdfThumbnail(Uint8List pdfBytes) async {
    final completer = Completer<Uint8List?>();
    runZonedGuarded(() async {
      try {
        final document = await PdfDocument.openData(pdfBytes);
        final page = await document.getPage(1);
        final pageW = page.width > 0 ? page.width : 1.0;
        final pageH = page.height > 0 ? page.height : 1.0;
        final longest = pageW > pageH ? pageW : pageH;
        final scale = maxDimension / longest;
        final renderW =
            (pageW * scale).round().clamp(1, maxDimension).toDouble();
        final renderH =
            (pageH * scale).round().clamp(1, maxDimension).toDouble();
        final pageImage = await page.render(
          width: renderW,
          height: renderH,
          format: PdfPageImageFormat.png,
        );
        await page.close();
        await document.close();
        if (pageImage == null) {
          if (!completer.isCompleted) completer.complete(null);
          return;
        }
        final decoded = img.decodeImage(pageImage.bytes);
        if (decoded != null) {
          final encoded =
              Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
          if (!completer.isCompleted) {
            completer.complete(compressUnder50KB(encoded));
          }
        } else {
          if (!completer.isCompleted) completer.complete(null);
        }
      } catch (e) {
        AppLogger.d('PDF thumbnail generation skipped: $e',
            tag: 'ThumbnailGenerator');
        if (!completer.isCompleted) completer.complete(null);
      }
    }, (error, stack) {
      AppLogger.d('PDF thumbnail generation skipped (zone): $error',
          tag: 'ThumbnailGenerator');
      if (!completer.isCompleted) completer.complete(null);
    });
    return completer.future;
  }

  /// Extracts the launcher icon from an Android APK archive in memory without disk writes.
  static Future<Uint8List?> generateApkThumbnail(Uint8List apkBytes) async {
    try {
      final archive = ZipDecoder().decodeBytes(apkBytes, verify: false);
      ArchiveFile? bestIcon;
      int bestRank = -1;

      for (final file in archive) {
        if (!file.isFile) continue;
        final path = file.name.toLowerCase();
        if (path.endsWith('.png') || path.endsWith('.webp')) {
          if (path.contains('mipmap-xxxhdpi') && path.contains('ic_launcher')) {
            bestIcon = file;
            bestRank = 5;
          } else if (path.contains('mipmap-xxhdpi') &&
              path.contains('ic_launcher') &&
              bestRank < 4) {
            bestIcon = file;
            bestRank = 4;
          } else if (path.contains('mipmap-xhdpi') &&
              path.contains('ic_launcher') &&
              bestRank < 3) {
            bestIcon = file;
            bestRank = 3;
          } else if (path.contains('ic_launcher') && bestRank < 2) {
            bestIcon = file;
            bestRank = 2;
          } else if ((path.contains('icon') || path.contains('logo')) &&
              bestRank < 1) {
            bestIcon = file;
            bestRank = 1;
          }
        }
      }

      if (bestIcon != null) {
        final iconRaw = bestIcon.content as List<int>;
        return await generateImageThumbnail(Uint8List.fromList(iconRaw));
      }
    } catch (e) {
      AppLogger.d('APK icon extraction skipped: $e', tag: 'ThumbnailGenerator');
    }
    return null;
  }

  /// Renders a 400px dark-mode code snippet preview card with line numbers and file header.
  static Future<Uint8List?> generateCodeThumbnail(
    Uint8List textBytes,
    String filename,
  ) async {
    try {
      if (textBytes.isEmpty) return null;
      final maxLen = textBytes.length > 2048 ? 2048 : textBytes.length;
      final rawStr =
          utf8.decode(textBytes.sublist(0, maxLen), allowMalformed: true);
      final lines = rawStr.split('\n').take(12).toList();
      if (lines.isEmpty || lines.every((l) => l.trim().isEmpty)) return null;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 400, 400));

      // Background Card
      final bgPaint = Paint()..color = AppColors.codeCanvasBg;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 0, 400, 400), const Radius.circular(28)),
        bgPaint,
      );

      // Header Bar
      final headerPaint = Paint()..color = AppColors.codeCanvasHeader;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 0, 400, 48), const Radius.circular(28)),
        headerPaint,
      );

      // Mac-like traffic dots
      canvas.drawCircle(
          const Offset(24, 24), 5, Paint()..color = AppColors.codeCanvasDotRed);
      canvas.drawCircle(const Offset(40, 24), 5,
          Paint()..color = AppColors.codeCanvasDotYellow);
      canvas.drawCircle(const Offset(56, 24), 5,
          Paint()..color = AppColors.codeCanvasDotGreen);

      // Header Filename
      final titleBuilder = ui.ParagraphBuilder(
        ui.ParagraphStyle(
            textAlign: TextAlign.right, fontSize: 13, maxLines: 1),
      )
        ..pushStyle(ui.TextStyle(
            color: AppColors.codeCanvasTextSecondary,
            fontWeight: FontWeight.bold))
        ..addText(filename);
      final titleParagraph = titleBuilder.build()
        ..layout(const ui.ParagraphConstraints(width: 300));
      canvas.drawParagraph(titleParagraph, const Offset(80, 16));

      // Code Lines with Line Numbers
      double yOffset = 64;
      for (int i = 0; i < lines.length; i++) {
        final line = lines[i];
        final lineNum = '${i + 1}'.padLeft(2, ' ');
        final lineBuilder = ui.ParagraphBuilder(
          ui.ParagraphStyle(fontSize: 12, maxLines: 1),
        )
          ..pushStyle(ui.TextStyle(color: AppColors.codeCanvasLineNumber))
          ..addText('$lineNum  ')
          ..pushStyle(ui.TextStyle(color: AppColors.codeCanvasTextPrimary))
          ..addText(line.length > 35 ? '${line.substring(0, 35)}…' : line);

        final lineParagraph = lineBuilder.build()
          ..layout(const ui.ParagraphConstraints(width: 360));
        canvas.drawParagraph(lineParagraph, Offset(18, yOffset));
        yOffset += 24;
      }

      final picture = recorder.endRecording();
      final renderedImage = await picture.toImage(400, 400);
      final byteData =
          await renderedImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;

      final decoded = img.decodeImage(byteData.buffer.asUint8List());
      if (decoded != null) {
        final encoded =
            Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
        return compressUnder50KB(encoded);
      }
    } catch (e) {
      AppLogger.d('Code thumbnail skipped: $e', tag: 'ThumbnailGenerator');
    }
    return null;
  }
}

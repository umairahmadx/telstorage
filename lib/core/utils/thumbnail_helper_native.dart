/*
 * File: thumbnail_helper_native.dart
 * Description: Platform file helper caching 400px JPEG media thumbnails to device disk.
 */

import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'package:get_thumbnail_video/index.dart';
import 'package:get_thumbnail_video/video_thumbnail.dart';
import 'package:path_provider/path_provider.dart';

class ThumbnailHelper {
  static int _videoSourceCounter = 0;

  static const _windowsReservedNames = {
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
  };

  /// Normalizes a file identifier into a safe cache filename base.
  static String sanitizeCacheFileId(String fileId) {
    var clean = fileId
        .trim()
        .replaceAll('..', '')
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'_+'), '_');

    while (clean.startsWith('_') ||
        clean.startsWith('.') ||
        clean.startsWith(' ')) {
      clean = clean.substring(1).trim();
    }
    while (clean.endsWith('_') || clean.endsWith('.') || clean.endsWith(' ')) {
      clean = clean.substring(0, clean.length - 1).trim();
    }

    if (clean.isEmpty) return 'unknown';

    final stem = clean.split('.').first.trim().toUpperCase();
    if (_windowsReservedNames.contains(stem)) {
      clean = 'file_$clean';
    }
    return clean;
  }

  static Future<String> prepareVideoSource(Uint8List bytes, String name) async {
    final tempDir = await getTemporaryDirectory();
    final baseName = name.replaceAll('\\', '/').split('/').last;
    final safeName = baseName
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
        .replaceAll(RegExp(r'^\.+'), '');
    final unique =
        '${DateTime.now().microsecondsSinceEpoch}_${_videoSourceCounter++}';
    final tempFile = File(
      '${tempDir.path}/telstorage_thumb_${unique}_${safeName.isEmpty ? 'video' : safeName}',
    );
    await tempFile.writeAsBytes(bytes);
    return tempFile.path;
  }

  static void cleanVideoSource(String source) {
    try {
      final file = File(source);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  static Future<String?> cachedThumbnailPath(String fileId) async {
    final tempDir = await getTemporaryDirectory();
    final safeId = sanitizeCacheFileId(fileId);
    final jpgFile = File('${tempDir.path}/thumbnails/$safeId.jpg');
    return jpgFile.existsSync() ? jpgFile.path : null;
  }

  static Future<String> cacheThumbnail(String fileId, Uint8List bytes) async {
    final tempDir = await getTemporaryDirectory();
    final safeId = sanitizeCacheFileId(fileId);
    final directory = Directory('${tempDir.path}/thumbnails');
    await directory.create(recursive: true);
    final file = File('${directory.path}/$safeId.jpg');
    await file.writeAsBytes(bytes);
    return file.path;
  }

  static Future<String?> cachedVideoThumbnailPath(String fileId) async {
    final tempDir = await getTemporaryDirectory();
    final safeId = sanitizeCacheFileId(fileId);
    final jpgFile = File('${tempDir.path}/video_thumbs/$safeId.jpg');
    return jpgFile.existsSync() ? jpgFile.path : null;
  }

  static Future<String?> generateVideoThumbnail(
      String fileId, String videoPath) async {
    final tempDir = await getTemporaryDirectory();
    final directory = Directory('${tempDir.path}/video_thumbs');
    await directory.create(recursive: true);
    final thumbnail = await VideoThumbnail.thumbnailFile(
      video: videoPath,
      thumbnailPath: directory.path,
      imageFormat: ImageFormat.JPEG,
      maxWidth: 400,
      quality: 80,
    );
    return thumbnail.path;
  }

  static Future<Uint8List?> extractVideoThumbnailData(String videoPath) async {
    return await VideoThumbnail.thumbnailData(
      video: videoPath,
      imageFormat: ImageFormat.JPEG,
      maxWidth: 400,
      quality: 80,
    );
  }

  static Future<void> deleteCachedThumbnail(String fileId) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final safeId = sanitizeCacheFileId(fileId);
      final jpgFile = File('${tempDir.path}/thumbnails/$safeId.jpg');
      if (jpgFile.existsSync()) await jpgFile.delete();
      final vJpgFile = File('${tempDir.path}/video_thumbs/$safeId.jpg');
      if (vJpgFile.existsSync()) await vJpgFile.delete();
    } catch (_) {}
  }

  static ImageProvider? imageProviderFromPath(String path) =>
      FileImage(File(path));

  /// Reads binary payload from a local file path if accessible.
  static Future<Uint8List?> readFileBytes(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        return await file.readAsBytes();
      }
    } catch (_) {}
    return null;
  }

  /// Reads up to [maxBytes] from the beginning of a file without buffering the entire file into RAM.
  static Future<Uint8List?> readHeaderBytes(String path, int maxBytes) async {
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      final raf = await file.open(mode: FileMode.read);
      try {
        final len = await raf.length();
        final toRead = len < maxBytes ? len : maxBytes;
        return await raf.read(toRead);
      } finally {
        await raf.close();
      }
    } catch (_) {}
    return null;
  }

  /// Returns file size in bytes if file exists on disk, or null.
  static int? getFileSize(String path) {
    try {
      final file = File(path);
      return file.existsSync() ? file.lengthSync() : null;
    } catch (_) {
      return null;
    }
  }
}

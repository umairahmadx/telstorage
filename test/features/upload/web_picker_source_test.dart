/*
 * File: web_picker_source_test.dart
 * Description: Regression tests for web-safe media and subtitle picker source resolution.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/subtitle_service.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_file_picker_helper.dart';

/// PlatformFile that reproduces the browser throwing on `path` access.
class _ThrowingPathPlatformFile extends PlatformFile {
  _ThrowingPathPlatformFile({
    required super.name,
    required super.size,
    super.bytes,
  });

  @override
  String? get path =>
      throw StateError('PlatformFile.path is unavailable on web');
}

void main() {
  group('UploadFilePickerHelper.buildMediaTasks', () {
    test('uses bytes on web without touching PlatformFile.path', () {
      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final file = _ThrowingPathPlatformFile(
        name: 'clip.mp4',
        size: bytes.length,
        bytes: bytes,
      );

      final tasks = UploadFilePickerHelper.buildMediaTasks(
        [file],
        'folder-1',
        web: true,
      );

      expect(tasks, hasLength(1));
      expect(tasks.single.bytes, equals(bytes));
      expect(tasks.single.path, isNull);
      expect(tasks.single.name, equals('clip.mp4'));
      expect(tasks.single.size, equals(bytes.length));
      expect(tasks.single.folderId, equals('folder-1'));
    });

    test('uses filesystem path on native', () {
      final file = PlatformFile(
        path: '/tmp/clip.mp4',
        name: 'clip.mp4',
        size: 123,
      );

      final tasks = UploadFilePickerHelper.buildMediaTasks(
        [file],
        'folder-2',
        web: false,
      );

      expect(tasks, hasLength(1));
      expect(tasks.single.path, equals('/tmp/clip.mp4'));
      expect(tasks.single.bytes, isNull);
      expect(tasks.single.size, equals(123));
      expect(tasks.single.folderId, equals('folder-2'));
    });
  });

  group('SubtitleService.resolvePickedSubtitleSource', () {
    test('creates WebVTT blob URL from SRT bytes on web without touching path',
        () {
      const srt = '1\n00:00:01,000 --> 00:00:02,000\nHi';
      final bytes = Uint8List.fromList(srt.codeUnits);
      final file = _ThrowingPathPlatformFile(
        name: 'movie.srt',
        size: bytes.length,
        bytes: bytes,
      );

      final source = SubtitleService.resolvePickedSubtitleSource(
        file,
        web: true,
        blobUrlFactory: (data, mime) {
          expect(utf8.decode(data), equals(SubtitleService.toWebVtt(srt)));
          expect(mime, equals('text/vtt'));
          return 'blob:subtitle';
        },
      );

      expect(source, equals('blob:subtitle'));
    });

    test('returns native filesystem path', () {
      final file = PlatformFile(
        path: '/tmp/movie.srt',
        name: 'movie.srt',
        size: 10,
      );

      final source = SubtitleService.resolvePickedSubtitleSource(
        file,
        web: false,
      );

      expect(source, equals('/tmp/movie.srt'));
    });
  });
}

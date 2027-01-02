/*
 * File: upload_task_thumbnail_cleanup_test.dart
 * Description: Regression tests ensuring completed or cancelled upload tasks clean their pending thumbnail cache without touching original files.
 */

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/utils/thumbnail_helper_native.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_task.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('upload_thumb_cleanup_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async => tempDir.path,
    );
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  File cachedThumbnail(String id) => File('${tempDir.path}/thumbnails/$id.jpg');

  test('cleanupCacheFile removes pending thumbnail cache and keeps original',
      () async {
    final original = File('${tempDir.path}/original.jpg')
      ..writeAsBytesSync([1, 2, 3]);
    final thumbnail = cachedThumbnail('pending_original');
    await ThumbnailHelper.cacheThumbnail(
        'pending_original', Uint8List.fromList([9, 8, 7]));
    expect(thumbnail.existsSync(), isTrue);

    final task = UploadTask(
      id: 'pending_original',
      name: 'original.jpg',
      path: original.path,
    );
    await task.cleanupCacheFile();

    expect(thumbnail.existsSync(), isFalse);
    expect(original.existsSync(), isTrue);
  });

  test('cleanupCacheFile removes both temporary upload and pending thumbnail',
      () async {
    final temporary = File('${tempDir.path}/temporary.jpg')
      ..writeAsBytesSync([4, 5, 6]);
    final thumbnail = cachedThumbnail('pending_temporary');
    await ThumbnailHelper.cacheThumbnail(
        'pending_temporary', Uint8List.fromList([7, 8, 9]));
    expect(thumbnail.existsSync(), isTrue);

    final task = UploadTask(
      id: 'pending_temporary',
      name: 'temporary.jpg',
      path: temporary.path,
      isTemporaryCacheFile: true,
    );
    await task.cleanupCacheFile();

    expect(thumbnail.existsSync(), isFalse);
    expect(temporary.existsSync(), isFalse);
  });
}

/*
 * File: media_preview_helper_filename_test.dart
 * Description: Regression tests for output filenames produced by converted image previews.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/utils/media_preview_helper.dart';

void main() {
  group('MediaPreviewHelper.viewableFilename', () {
    test('keeps standard image filenames unchanged', () {
      expect(MediaPreviewHelper.viewableFilename('photo.jpg'), 'photo.jpg');
      expect(MediaPreviewHelper.viewableFilename('scan.PNG'), 'scan.PNG');
      expect(
        MediaPreviewHelper.viewableFilename('archive.name.webp'),
        'archive.name.webp',
      );
    });

    test('uses jpg extension for formats converted to JPEG previews', () {
      expect(MediaPreviewHelper.viewableFilename('raw.CR2'), 'raw.jpg');
      expect(MediaPreviewHelper.viewableFilename('scan.eps'), 'scan.jpg');
      expect(MediaPreviewHelper.viewableFilename('frame.jp2'), 'frame.jpg');
      expect(MediaPreviewHelper.viewableFilename('photo.jxl'), 'photo.jpg');
      expect(
        MediaPreviewHelper.viewableFilename('night.shot.nef'),
        'night.shot.jpg',
      );
    });
  });

  group('MediaPreviewHelper.saveFilenameForSource', () {
    test('renames converted cache saves to jpg', () {
      expect(
        MediaPreviewHelper.saveFilenameForSource(
          'raw.cr2',
          '/tmp/image_cache/id.jpg',
          '/tmp/image_cache/id.jpg',
        ),
        'raw.jpg',
      );
    });

    test('keeps original filename when saving an original download', () {
      expect(
        MediaPreviewHelper.saveFilenameForSource(
          'raw.cr2',
          '/Downloads/TelStorage/raw.cr2',
          '/tmp/image_cache/id.jpg',
        ),
        'raw.cr2',
      );
    });
  });
}

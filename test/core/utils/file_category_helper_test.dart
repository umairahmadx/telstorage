/*
 * File: file_category_helper_test.dart
 * Description: Regression tests ensuring supported media extensions map to their matching download folders.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/utils/app_mime_helper.dart';
import 'package:telstorage/core/utils/file_category_helper.dart';

void main() {
  group('getSubfolderForExtension', () {
    test('classifies every supported image format as photo', () {
      for (final ext in AppMimeHelper.allImageExtensions) {
        expect(
          getSubfolderForExtension('sample.$ext'),
          'photo',
          reason: '.$ext is a supported image extension',
        );
      }
      expect(getSubfolderForExtension('PORTRAIT.TIFF'), 'photo');
      expect(getSubfolderForExtension('vector.svg'), 'photo');
    });

    test('classifies supported opus and oga audio formats as audio', () {
      expect(getSubfolderForExtension('voice.opus'), 'audio');
      expect(getSubfolderForExtension('track.oga'), 'audio');
    });

    test('keeps existing media and fallback categories intact', () {
      expect(getSubfolderForExtension('clip.mp4'), 'video');
      expect(getSubfolderForExtension('bundle.tar.gz'), 'zip');
      expect(getSubfolderForExtension('report.pdf'), 'documents');
      expect(getSubfolderForExtension('unknown.bin'), 'others');
    });
  });
}

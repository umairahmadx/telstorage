/*
 * File: metadata_category_test.dart
 * Description: Unit tests verifying MIME category classification for Office, RTF, and EPUB documents.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/metadata_category.dart';

void main() {
  group('metadataCategoryForMimeType', () {
    test('classifies legacy Office and RTF documents as documents', () {
      expect(metadataCategoryForMimeType('application/msword'), 'documents');
      expect(
          metadataCategoryForMimeType('application/vnd.ms-excel'), 'documents');
      expect(
        metadataCategoryForMimeType('application/vnd.ms-powerpoint'),
        'documents',
      );
      expect(metadataCategoryForMimeType('application/rtf'), 'documents');
    });

    test('classifies EPUB as a document rather than an archive', () {
      expect(metadataCategoryForMimeType('application/epub+zip'), 'documents');
    });

    test('keeps archives and other buckets intact', () {
      expect(metadataCategoryForMimeType('application/zip'), 'archives');
      expect(metadataCategoryForMimeType('video/mp4'), 'videos');
      expect(metadataCategoryForMimeType('application/octet-stream'), 'others');
    });
  });
}

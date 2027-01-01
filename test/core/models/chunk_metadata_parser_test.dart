/*
 * File: chunk_metadata_parser_test.dart
 * Description: Unit tests for chunk metadata validation and zero/one-based chunk index detection.
 */

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/video_stream_models.dart';

Uint8List _meta(List<int> indices) {
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'chunks': [
          for (final index in indices)
            {
              'index': index,
              'message_id': index + 100,
              'file_id': 'chunk_$index',
              'size_mb': 10.0,
            },
        ],
      }),
    ),
  );
}

void main() {
  test('accepts multi-chunk zero-based metadata', () {
    final map = ChunkMetadataParser.parseAndValidate(
      fileId: 'zero_based',
      chunkCount: 3,
      metaBytes: _meta([0, 1, 2]),
    );

    expect(map.keys.toList()..sort(), [0, 1, 2]);
  });

  test('accepts one-based metadata and rejects missing chunk', () {
    expect(
      ChunkMetadataParser.parseAndValidate(
        fileId: 'one_based',
        chunkCount: 2,
        metaBytes: _meta([1, 2]),
      ).keys.toList()
        ..sort(),
      [1, 2],
    );
    expect(
      () => ChunkMetadataParser.parseAndValidate(
        fileId: 'one_based_missing',
        chunkCount: 3,
        metaBytes: _meta([1, 2]),
      ),
      throwsException,
    );
  });
}

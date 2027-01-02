/*
 * File: thumbnail_svg_dispose_test.dart
 * Description: Regression test verifying SVG thumbnail rasterization disposes its ui.Image handle.
 */

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/utils/thumbnail_image_decoder.dart';

void main() {
  testWidgets('SVG thumbnail rendering disposes rasterized ui.Image',
      (tester) async {
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64">'
        '<rect width="64" height="64" fill="#ff0000"/></svg>';
    final bytes = Uint8List.fromList(utf8.encode(svg));

    final created = <ui.Image>[];
    final disposed = <ui.Image>[];
    void listener(ObjectEvent event) {
      if (event is ObjectCreated && event.object is ui.Image) {
        created.add(event.object as ui.Image);
      } else if (event is ObjectDisposed && event.object is ui.Image) {
        disposed.add(event.object as ui.Image);
      }
    }

    FlutterMemoryAllocations.instance.addListener(listener);
    Uint8List? thumb;
    try {
      thumb = await tester.runAsync<Uint8List?>(
        () => ThumbnailImageDecoder.decodeThumbnail(
          bytes: bytes,
          filename: 'icon.svg',
          mimeType: 'image/svg+xml',
        ),
      );
    } finally {
      FlutterMemoryAllocations.instance.removeListener(listener);
    }

    expect(thumb, isNotNull);
    expect(created, isNotEmpty);
    expect(disposed, containsAll(created));
  });
}

/*
 * File: device_media_picker_selection_test.dart
 * Description: Regression test ensuring media picker select-all checks actual current album selection rather than selected count.
 */

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/device_file_picker/device_media_picker_sheet.dart';

class _FakeVideoAsset extends Fake implements AssetEntity {
  @override
  final String id;
  @override
  final int duration;

  _FakeVideoAsset(this.id, this.duration);

  @override
  AssetType get type => AssetType.video;

  @override
  String? get title => '$id.mp4';

  @override
  Future<Uint8List?> thumbnailDataWithSize(
    ThumbnailSize size, {
    ThumbnailFormat format = ThumbnailFormat.jpeg,
    int quality = 100,
    PMProgressHandler? progressHandler,
    PMCancelToken? cancelToken,
    int frame = 0,
  }) async =>
      null;
}

void main() {
  tearDown(() {
    DeviceMediaScanner.requestPermissionOverride = null;
    DeviceMediaScanner.loadAlbumsOverride = null;
    DeviceMediaScanner.loadAlbumMediaOverride = null;
  });

  testWidgets('select-all reflects actual selection across album switches',
      (tester) async {
    const albumA = MediaAlbum(
      id: 'album_a',
      name: 'Album A',
      mediaCount: 1,
      pathEntity: null,
    );
    const albumB = MediaAlbum(
      id: 'album_b',
      name: 'Album B',
      mediaCount: 1,
      pathEntity: null,
    );
    DeviceMediaScanner.requestPermissionOverride = () async => true;
    DeviceMediaScanner.loadAlbumsOverride = () async => [albumA, albumB];
    DeviceMediaScanner.loadAlbumMediaOverride =
        (album, {page = 0, pageSize = 60}) async => album.id == albumA.id
            ? [_FakeVideoAsset('a1', 10)]
            : [_FakeVideoAsset('b1', 20)];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: DeviceMediaPickerSheet()),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('00:10'), findsOneWidget);

    await tester.tap(find.text('00:10'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.text('Album A (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Album B'));
    await tester.pumpAndSettle();
    expect(find.text('00:20'), findsOneWidget);

    expect(find.text('Select All'), findsOneWidget);
    expect(find.text('Deselect All'), findsNothing);

    await tester.tap(find.text('Select All'));
    await tester.pump();

    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Deselect All'), findsOneWidget);
  });
}

/*
 * File: device_media_picker_album_race_test.dart
 * Description: Regression test ensuring a stale album page response cannot append to a newly selected album.
 */

import 'dart:async';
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

  testWidgets('stale album page cannot append after switching albums',
      (tester) async {
    const albumA = MediaAlbum(
      id: 'album_a',
      name: 'Album A',
      mediaCount: 2,
      pathEntity: null,
    );
    const albumB = MediaAlbum(
      id: 'album_b',
      name: 'Album B',
      mediaCount: 1,
      pathEntity: null,
    );
    final aCompleter = Completer<List<AssetEntity>>();
    final bCompleter = Completer<List<AssetEntity>>();

    DeviceMediaScanner.requestPermissionOverride = () async => true;
    DeviceMediaScanner.loadAlbumsOverride = () async => [albumA, albumB];
    DeviceMediaScanner.loadAlbumMediaOverride =
        (album, {page = 0, pageSize = 60}) {
      return album.id == albumA.id ? aCompleter.future : bCompleter.future;
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: DeviceMediaPickerSheet()),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Album A (2)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Album B'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    bCompleter.complete([_FakeVideoAsset('b1', 12)]);
    await tester.pump();
    expect(find.text('00:12'), findsOneWidget);

    aCompleter.complete([
      _FakeVideoAsset('a1', 34),
      _FakeVideoAsset('a2', 56),
    ]);
    await tester.pump();

    expect(find.text('00:12'), findsOneWidget);
    expect(find.text('00:34'), findsNothing);
    expect(find.text('00:56'), findsNothing);
  });
}

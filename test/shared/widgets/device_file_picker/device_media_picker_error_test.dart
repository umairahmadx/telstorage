/*
 * File: device_media_picker_error_test.dart
 * Description: Regression tests ensuring media picker load failures show an error with retry instead of a stuck spinner.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/device_file_picker/device_media_picker_sheet.dart';

void main() {
  tearDown(() {
    DeviceMediaScanner.requestPermissionOverride = null;
    DeviceMediaScanner.loadAlbumsOverride = null;
    DeviceMediaScanner.loadAlbumMediaOverride = null;
  });

  testWidgets('album listing failure surfaces an error and retry recovers',
      (tester) async {
    var failAlbums = true;
    DeviceMediaScanner.requestPermissionOverride = () async => true;
    DeviceMediaScanner.loadAlbumsOverride = () async {
      if (failAlbums) throw Exception('catalog failed');
      return const [];
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: DeviceMediaPickerSheet()),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('catalog failed'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    failAlbums = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();

    expect(find.text('No photos or videos found'), findsOneWidget);
  });

  testWidgets('album page failure surfaces an error instead of spinning',
      (tester) async {
    DeviceMediaScanner.requestPermissionOverride = () async => true;
    DeviceMediaScanner.loadAlbumsOverride = () async => const [
          MediaAlbum(
              id: 'album_x', name: 'Album X', mediaCount: 1, pathEntity: null),
        ];
    DeviceMediaScanner.loadAlbumMediaOverride =
        (album, {page = 0, pageSize = 60}) async {
      throw Exception('page failed');
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: DeviceMediaPickerSheet()),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('page failed'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}

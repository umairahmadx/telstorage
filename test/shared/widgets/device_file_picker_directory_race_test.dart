/*
 * File: device_file_picker_directory_race_test.dart
 * Description: Regression test ensuring stale directory listings cannot overwrite a newer navigation in the device file picker.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/device_file_picker/device_file_picker_sheet.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  tearDown(() {
    DeviceFilePickerSheet.directoryExistsOverride = null;
    DeviceFilePickerSheet.listDirectoryOverride = null;
  });

  testWidgets(
      'ignores a stale directory listing after navigating back during load',
      (tester) async {
    final slowListing = Completer<List<FileSystemEntity>>();
    DeviceFilePickerSheet.directoryExistsOverride = (_) async => true;
    DeviceFilePickerSheet.listDirectoryOverride = (dir) {
      switch (dir.path) {
        case '/root':
          return Future.value([Directory('/root/A')]);
        case '/root/A':
          return Future.value([Directory('/root/A/slow')]);
        case '/root/A/slow':
          return slowListing.future;
        default:
          return Future.value(<FileSystemEntity>[]);
      }
    };

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: DeviceFilePickerSheet(initialDirectory: '/root'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('A'), findsOneWidget);

    await tester.tap(find.text('A'));
    await tester.pump();
    await tester.pump();
    expect(find.text('slow'), findsOneWidget);

    await tester.tap(find.text('slow'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.byTooltip('Previous'));
    await tester.pump();
    await tester.pump();
    expect(find.text('A'), findsOneWidget);

    slowListing.complete([Directory('/root/A/slow/stale')]);
    await tester.pump();
    await tester.pump();

    expect(find.text('stale'), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });
}

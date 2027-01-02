/*
 * File: device_file_picker_media_icon_test.dart
 * Description: Regression test ensuring device file picker rows classify media extensions from the shared category sets.
 */

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/device_file_picker/device_file_picker_sheet.dart';
import 'package:telstorage/shared/widgets/device_file_picker/device_file_thumbnail.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  tearDown(() {
    DeviceFilePickerSheet.directoryExistsOverride = null;
    DeviceFilePickerSheet.listDirectoryOverride = null;
    DeviceFileThumbnail.videoThumbnailLoaderOverride = null;
  });

  testWidgets('uses video and audio icons for categorized extensions',
      (tester) async {
    DeviceFilePickerSheet.directoryExistsOverride = (_) async => true;
    DeviceFilePickerSheet.listDirectoryOverride = (_) async => [
          File('/root/clip.m4v'),
          File('/root/song.wma'),
        ];
    DeviceFileThumbnail.videoThumbnailLoaderOverride = (_) async => null;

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

    expect(find.byIcon(AppIcons.fileVideo), findsOneWidget);
    expect(find.byIcon(AppIcons.fileAudio), findsOneWidget);
    expect(find.byIcon(AppIcons.fileGeneric), findsNothing);
  });
}

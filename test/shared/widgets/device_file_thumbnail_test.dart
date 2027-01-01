/*
 * File: device_file_thumbnail_test.dart
 * Description: Automated tests for DeviceFileThumbnail verifying image thumbnail rendering,
 * category icon fallbacks, and tap-to-open callback execution.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/device_file_picker/device_file_thumbnail.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('DeviceFileThumbnail Tests', () {
    testWidgets('Renders image thumbnail and triggers onOpen on tap',
        (tester) async {
      bool opened = false;
      const testImagePath = 'test_assets/sample.png';

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: DeviceFileThumbnail(
              filePath: testImagePath,
              fileName: 'sample.png',
              icon: AppIcons.fileImage,
              iconColor: Colors.blue,
              onOpen: () => opened = true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Expect Image.file widget is rendered for image files
      expect(find.byType(Image), findsOneWidget);

      // Tap thumbnail
      await tester.tap(find.byType(DeviceFileThumbnail));
      await tester.pump();

      expect(opened, isTrue,
          reason: 'Tapping thumbnail must trigger onOpen callback');
    });

    testWidgets(
        'Renders fallback icon for generic file and triggers onOpen on tap',
        (tester) async {
      bool opened = false;
      const testDocPath = 'documents/notes.txt';

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: DeviceFileThumbnail(
              filePath: testDocPath,
              fileName: 'notes.txt',
              icon: AppIcons.fileGeneric,
              iconColor: Colors.grey,
              onOpen: () => opened = true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Expect fallback icon is rendered
      expect(find.byIcon(AppIcons.fileGeneric), findsOneWidget);

      // Tap thumbnail
      await tester.tap(find.byType(DeviceFileThumbnail));
      await tester.pump();

      expect(opened, isTrue,
          reason: 'Tapping thumbnail must trigger onOpen callback');
    });

    testWidgets(
        'ignores a stale video thumbnail load after the file path changes',
        (tester) async {
      final firstLoad = Completer<Uint8List?>();
      final secondLoad = Completer<Uint8List?>();
      DeviceFileThumbnail.videoThumbnailLoaderOverride = (path) =>
          path.endsWith('first.mp4') ? firstLoad.future : secondLoad.future;
      addTearDown(
          () => DeviceFileThumbnail.videoThumbnailLoaderOverride = null);

      final firstPng = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC');
      final secondPng = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC');

      Widget buildThumbnail(String path, String name) => MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: DeviceFileThumbnail(
                filePath: path,
                fileName: name,
                icon: AppIcons.fileVideo,
                iconColor: Colors.blue,
                onOpen: () {},
              ),
            ),
          );

      await tester.pumpWidget(buildThumbnail('/tmp/first.mp4', 'first.mp4'));
      await tester.pump();
      await tester.pumpWidget(buildThumbnail('/tmp/second.mp4', 'second.mp4'));
      await tester.pump();

      secondLoad.complete(secondPng);
      await tester.pump();
      await tester.pump();
      expect(
        (tester.widget<Image>(find.byType(Image)).image as MemoryImage).bytes,
        equals(secondPng),
      );

      firstLoad.complete(firstPng);
      await tester.pump();
      await tester.pump();
      expect(
        (tester.widget<Image>(find.byType(Image)).image as MemoryImage).bytes,
        equals(secondPng),
      );
    });

    testWidgets(
        'loads video thumbnails for extensions from the shared video category',
        (tester) async {
      final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC');
      DeviceFileThumbnail.videoThumbnailLoaderOverride = (path) async => png;
      addTearDown(
          () => DeviceFileThumbnail.videoThumbnailLoaderOverride = null);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: DeviceFileThumbnail(
              filePath: '/tmp/clip.m4v',
              fileName: 'clip.m4v',
              icon: AppIcons.fileVideo,
              iconColor: Colors.blue,
              onOpen: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(Image), findsOneWidget);
    });
  });
}

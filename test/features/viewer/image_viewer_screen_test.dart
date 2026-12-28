/*
 * File: image_viewer_screen_test.dart
 * Description: Widget tests for ImageViewerScreen verifying initial index, swipe navigation, immersive mode toggling, and UI actions.
 */

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view_gallery.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_icons.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/image_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/widgets/image_viewer_bottom_bar.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/widgets/image_viewer_top_bar.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/widgets/image_zoom_page.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/widgets/responsive_page_scroll_physics.dart';

class _GatedSaveDownloadService extends Fake implements DownloadService {
  _GatedSaveDownloadService(this.gate);

  final Completer<void> gate;
  int saveCalls = 0;

  @override
  Future<SaveResult> saveAndOpen(
    Uint8List bytes,
    String filename, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async {
    saveCalls++;
    await gate.future;
    return const SaveResult(success: true, message: 'Saved');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;
  late ThemeData testTheme;

  setUp(() async {
    tempDir =
        await Directory.systemTemp.createTemp('image_viewer_widget_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );

    testTheme = ThemeData(
      brightness: Brightness.dark,
      extensions: const [
        AppColorsExtension(
          bgPrimary: AppColors.black,
          bgSurface: AppColors.grey900,
          bgSurfaceInset: AppColors.grey800,
          borderSubtle: AppColors.grey800,
          textPrimary: AppColors.white,
          textSecondary: AppColors.grey600,
          textTertiary: AppColors.grey700,
          accentPrimary: AppColors.white,
          filePdf: AppColors.filePdf,
          fileVideo: AppColors.fileVideo,
          fileZip: AppColors.fileZip,
          fileFolder: AppColors.fileFolder,
          fileFolderBg: AppColors.fileFolderBgDark,
          filePalette: AppColors.filePalette,
          fileVideoBg: AppColors.grey800,
          fileTextBg: AppColors.grey800,
          fileGenericBg: AppColors.grey800,
          filePdfBg: AppColors.filePdfBgDark,
          glowColor: AppColors.glowDark,
          heroGradient: [AppColors.black, AppColors.grey900],
          primaryGradient: [AppColors.white, AppColors.white],
          selectionColor: AppColors.grey800,
          selectionColorAlt: AppColors.grey800,
          success: AppColors.success,
          error: AppColors.error,
          warning: AppColors.warning,
        ),
      ],
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  final sampleImages = [
    FileRecord(
      fileId: 'img_01',
      name: 'vacation_beach.jpg',
      metadataMessageId: 101,
      sizeMb: 2.4,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 6, 15, 10, 30),
      chunkCount: 1,
      sha256Hash: 'hash_01',
    ),
    FileRecord(
      fileId: 'img_02',
      name: 'mountain_sunset.png',
      metadataMessageId: 102,
      sizeMb: 4.1,
      mimeType: 'image/png',
      uploadedAt: DateTime(2026, 6, 16, 18, 45),
      chunkCount: 2,
      sha256Hash: 'hash_02',
    ),
    FileRecord(
      fileId: 'img_03',
      name: 'family_gathering.webp',
      metadataMessageId: 103,
      sizeMb: 1.8,
      mimeType: 'image/webp',
      uploadedAt: DateTime(2026, 6, 17, 14, 00),
      chunkCount: 1,
      sha256Hash: 'hash_03',
    ),
  ];

  Widget buildTestViewer({int initialIndex = 0}) {
    return MaterialApp(
      theme: testTheme,
      home: ImageViewerScreen(
        images: sampleImages,
        initialIndex: initialIndex,
      ),
    );
  }

  group('ImageViewerScreen Widget Tests', () {
    testWidgets('TC-01: Displays initial image and counter accurately',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 1));
      await tester.pump();

      // Verify that image 2 of 3 is displayed
      expect(find.text('mountain_sunset.png'), findsOneWidget);
      expect(find.text('2 of 3'), findsOneWidget);
      expect(find.text(sampleImages[1].formattedSize), findsOneWidget);

      // Verify TopBar and BottomBar are visible
      expect(find.byType(ImageViewerTopBar), findsOneWidget);
      expect(find.byType(ImageViewerBottomBar), findsOneWidget);
    });

    testWidgets('TC-02: Swiping horizontally updates active image and counter',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      expect(find.text('vacation_beach.jpg'), findsOneWidget);
      expect(find.text('1 of 3'), findsOneWidget);

      // Swipe left to transition to next image
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();

      expect(find.text('mountain_sunset.png'), findsOneWidget);
      expect(find.text('2 of 3'), findsOneWidget);
    });

    testWidgets('TC-03: Single tap toggles toolbar visibility (Immersive Mode)',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      // Initially visible
      expect(
        tester
            .widget<ImageViewerTopBar>(find.byType(ImageViewerTopBar))
            .isVisible,
        isTrue,
      );

      // Tap on viewport (pump double-tap delay)
      await tester.tap(find.byType(PageView));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // Toolbars should now be toggled to hidden
      expect(
        tester
            .widget<ImageViewerTopBar>(find.byType(ImageViewerTopBar))
            .isVisible,
        isFalse,
      );

      // Tap again to restore
      await tester.tap(find.byType(PageView));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<ImageViewerTopBar>(find.byType(ImageViewerTopBar))
            .isVisible,
        isTrue,
      );
    });

    testWidgets('TC-04: Back button closes ImageViewerScreen', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => ImageViewerScreen.open(
                  context,
                  images: sampleImages,
                  initialIndex: 0,
                ),
                child: const Text('Open Viewer'),
              ),
            ),
          ),
        ),
      );

      // Open viewer
      await tester.tap(find.text('Open Viewer'));
      await tester.pumpAndSettle();

      expect(find.byType(ImageViewerScreen), findsOneWidget);

      // Tap back button
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      // ImageViewerScreen should be dismissed
      expect(find.byType(ImageViewerScreen), findsNothing);
      expect(find.text('Open Viewer'), findsOneWidget);
    });

    testWidgets(
        'TC-05: Bottom bar renders Download and Share buttons side-by-side without labels',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      // Ensure old label is gone
      expect(find.text('Save to Device'), findsNothing);

      // Verify download and share icons are present in bottom bar
      final bottomBar = find.byType(ImageViewerBottomBar);
      expect(bottomBar, findsOneWidget);

      expect(
        find.descendant(
            of: bottomBar, matching: find.byIcon(AppIcons.download)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bottomBar, matching: find.byIcon(AppIcons.share)),
        findsOneWidget,
      );
    });

    testWidgets(
        'TC-06: PageView pages have horizontal padding creating image gutter',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      // Check for horizontal padding wrapping ImageZoomPage
      final paddingFinder = find.ancestor(
        of: find.byType(ImageZoomPage).first,
        matching: find.byType(Padding),
      );
      expect(paddingFinder, findsWidgets);

      final paddingWidget = tester.widget<Padding>(paddingFinder.first);
      expect(
          paddingWidget.padding, const EdgeInsets.symmetric(horizontal: 8.0));
    });

    testWidgets(
        'TC-07: ImageZoomPage does not render bottom status pill or text',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      // No status text pill or text should appear
      expect(find.text('Reading file index…'), findsNothing);
      expect(find.text('Loading…'), findsNothing);
      expect(find.text('Ready'), findsNothing);
    });

    testWidgets(
        'TC-08: Gentle horizontal drag (<50% page width) commits page advance',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      expect(find.text('vacation_beach.jpg'), findsOneWidget);
      expect(find.text('1 of 3'), findsOneWidget);

      // Drag 180px horizontally (22.5% of 800px screen) with zero fling velocity
      await tester.drag(find.byType(PageView), const Offset(-180, 0));
      await tester.pumpAndSettle();

      // With ResponsivePageScrollPhysics, 22.5% (>18% threshold) commits to page 1
      expect(find.text('mountain_sunset.png'), findsOneWidget);
      expect(find.text('2 of 3'), findsOneWidget);
    });

    testWidgets(
        'TC-09: Diagonal swipe with horizontal dominance triggers page change',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      expect(find.text('vacation_beach.jpg'), findsOneWidget);

      // Simulate natural thumb arc: 300px horizontal and 50px vertical
      await tester.drag(find.byType(PageView), const Offset(-300, 50));
      await tester.pumpAndSettle();

      // Should advance to next image, not trigger dismiss
      expect(find.text('mountain_sunset.png'), findsOneWidget);
      expect(find.text('2 of 3'), findsOneWidget);
      expect(find.byType(ImageViewerScreen), findsOneWidget);
    });

    testWidgets('TC-10: Dominant vertical drag dismisses ImageViewerScreen',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => ImageViewerScreen.open(
                  context,
                  images: sampleImages,
                  initialIndex: 0,
                ),
                child: const Text('Open Viewer'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Viewer'));
      await tester.pumpAndSettle();

      expect(find.byType(ImageViewerScreen), findsOneWidget);

      // Drag vertically downwards (>120px threshold) to dismiss
      await tester.drag(find.byType(PageView), const Offset(0, 200));
      await tester.pumpAndSettle();

      // Screen should be dismissed back to parent
      expect(find.byType(ImageViewerScreen), findsNothing);
      expect(find.text('Open Viewer'), findsOneWidget);
    });

    testWidgets(
        'TC-11: Renders PhotoViewGallery with custom child ImageZoomPage',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      expect(find.byType(PhotoViewGallery), findsOneWidget);
      final gallery =
          tester.widget<PhotoViewGallery>(find.byType(PhotoViewGallery));
      expect(gallery.pageSnapping, isFalse);
      expect(gallery.itemCount, equals(sampleImages.length));
    });

    testWidgets('TC-12: Hero animation tag matches active fileId pattern',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      final heroFinder = find.byWidgetPredicate(
        (widget) =>
            widget is Hero &&
            widget.tag == 'image_hero_${sampleImages[0].fileId}',
      );
      expect(heroFinder, findsOneWidget);
    });

    testWidgets('TC-13: Double tap toggles zoom scale between 1.0x and 2.5x',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      // Initially at normal scale, toolbars visible
      expect(
        tester
            .widget<ImageViewerTopBar>(find.byType(ImageViewerTopBar))
            .isVisible,
        isTrue,
      );

      // Perform double-tap on active image
      final imagePageFinder = find.byType(ImageZoomPage).first;
      await tester.tap(imagePageFinder);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(imagePageFinder);
      await tester.pumpAndSettle();

      // Toolbars should be hidden in zoomed mode
      expect(
        tester
            .widget<ImageViewerTopBar>(find.byType(ImageViewerTopBar))
            .isVisible,
        isFalse,
      );

      // Verify Transform scale is zoomed to 2.5x
      final transformFinder = find.descendant(
        of: find.byType(PhotoViewGallery),
        matching: find.byType(Transform),
      );
      expect(transformFinder, findsWidgets);

      bool foundZoomedTransform = false;
      for (final element in transformFinder.evaluate()) {
        final transform = element.widget as Transform;
        final scaleX = transform.transform.getMaxScaleOnAxis();
        if ((scaleX - 2.5).abs() < 0.1) {
          foundZoomedTransform = true;
          break;
        }
      }
      expect(foundZoomedTransform, isTrue,
          reason: 'Expected active image to have zoomed to 2.5x scale');

      // Double tap again to zoom out to 1.0x
      await tester.tap(imagePageFinder);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(imagePageFinder);
      await tester.pumpAndSettle();

      bool foundNormalTransform = false;
      for (final element in transformFinder.evaluate()) {
        final transform = element.widget as Transform;
        final scaleX = transform.transform.getMaxScaleOnAxis();
        if ((scaleX - 1.0).abs() < 0.1) {
          foundNormalTransform = true;
          break;
        }
      }
      expect(foundNormalTransform, isTrue,
          reason: 'Expected active image to return to 1.0x scale');
    });

    testWidgets(
        'TC-14: Normal and sub-1.0x scale does not lock horizontal swiping',
        (tester) async {
      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();

      expect(find.text('vacation_beach.jpg'), findsOneWidget);

      // Verify gallery scrollPhysics allows scrolling at normal/sub-1.0x scale
      final galleryFinder = find.byType(PhotoViewGallery);
      final gallery = tester.widget<PhotoViewGallery>(galleryFinder);
      expect(gallery.scrollPhysics, isA<ResponsivePageScrollPhysics>());

      // Advance page via horizontal swipe
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pumpAndSettle();

      expect(find.text('mountain_sunset.png'), findsOneWidget);
      expect(find.text('2 of 3'), findsOneWidget);
    });

    testWidgets(
        'TC-15: save completing after a swipe marks the saved image, not the active one',
        (tester) async {
      final gate = Completer<void>();
      final fake = _GatedSaveDownloadService(gate);
      ServiceLocator.instance.setDownloadServiceForTesting(fake);
      ServiceLocator.instance.setInitializedForTesting(false);
      addTearDown(() {
        ServiceLocator.instance.setInitializedForTesting(false);
        if (!gate.isCompleted) gate.complete();
      });
      final cacheDir = Directory('${tempDir.path}/image_cache')
        ..createSync(recursive: true);
      final image = img.Image(width: 8, height: 8);
      img.fill(image, color: img.ColorRgb8(40, 120, 200));
      final jpeg = img.encodeJpg(image);
      File('${cacheDir.path}/img_01.jpg').writeAsBytesSync(jpeg);
      File('${cacheDir.path}/img_02.jpg').writeAsBytesSync(jpeg);

      await tester.pumpWidget(buildTestViewer(initialIndex: 0));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(ImageViewerBottomBar),
          matching: find.byIcon(AppIcons.download),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 20 && fake.saveCalls == 0; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(fake.saveCalls, equals(1));

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('mountain_sunset.png'), findsOneWidget);

      gate.complete();
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }

      var bottomBar = tester
          .widget<ImageViewerBottomBar>(find.byType(ImageViewerBottomBar));
      expect(bottomBar.file.fileId, equals('img_02'));
      expect(bottomBar.isSaving, isFalse);
      expect(bottomBar.isSaved, isFalse,
          reason: 'the image swiped to must not be marked as saved');

      await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      bottomBar = tester
          .widget<ImageViewerBottomBar>(find.byType(ImageViewerBottomBar));
      expect(bottomBar.file.fileId, equals('img_01'));
      expect(bottomBar.isSaved, isTrue,
          reason: 'the image that was actually saved must be marked');
    });
  });
}

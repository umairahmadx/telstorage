/*
 * File: image_zoom_page_stale_load_test.dart
 * Description: Regression tests ensuring ImageZoomPage ignores stale full-resolution loads after file switches.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/image_viewer/widgets/image_zoom_page.dart';

class _GatedDownloadService extends Fake implements DownloadService {
  final Map<String, Completer<Uint8List>> gates = {};
  final List<String> started = [];

  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) {
    started.add(record.fileId);
    onProgress(0.5, 'Downloading…');
    return gates.putIfAbsent(record.fileId, Completer<Uint8List>.new).future;
  }
}

FileRecord _record(String id, String name) => FileRecord(
      fileId: id,
      name: name,
      metadataMessageId: 1,
      sizeMb: 0.1,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash_$id',
    );

Uint8List _jpeg(int red) {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8(red, 80, 120));
  return Uint8List.fromList(img.encodeJpg(image));
}

ThemeData _testTheme() => ThemeData(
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

Widget _app(FileRecord file) => MaterialApp(
      theme: _testTheme(),
      home: Scaffold(body: ImageZoomPage(file: file, isActive: true)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _GatedDownloadService downloadService;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('image_zoom_stale_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    downloadService = _GatedDownloadService();
    ServiceLocator.instance.setDownloadServiceForTesting(downloadService);
  });

  tearDown(() async {
    for (final gate in downloadService.gates.values) {
      if (!gate.isCompleted) gate.complete(Uint8List(0));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> settle(
    WidgetTester tester, {
    int iterations = 1,
  }) async {
    for (var i = 0; i < iterations; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }
  }

  testWidgets(
      'late full-resolution download from previous file does not replace current image',
      (tester) async {
    final first = _record('stale_first', 'first.jpg');
    final second = _record('stale_second', 'second.jpg');
    final firstGate = Completer<Uint8List>();
    final secondGate = Completer<Uint8List>();
    downloadService.gates[first.fileId] = firstGate;
    downloadService.gates[second.fileId] = secondGate;

    FileImage? displayed() {
      for (final widget in tester.widgetList<Image>(find.byType(Image))) {
        if (widget.image is FileImage) return widget.image as FileImage;
      }
      return null;
    }

    await tester.pumpWidget(_app(first));
    await settle(tester);
    expect(downloadService.started, contains(first.fileId));

    await tester.pumpWidget(_app(second));
    await settle(tester);
    expect(downloadService.started, contains(second.fileId));

    secondGate.complete(_jpeg(40));
    for (var i = 0; i < 20; i++) {
      await settle(tester);
      if (displayed() != null) break;
    }
    expect(displayed()?.file.path, endsWith('${second.fileId}.jpg'));

    firstGate.complete(_jpeg(200));
    await settle(tester, iterations: 5);
    expect(
      displayed()?.file.path,
      endsWith('${second.fileId}.jpg'),
      reason: 'stale first-image download must not replace the active image',
    );
    await tester.pumpWidget(const SizedBox());
  });
}

/*
 * File: share_qr_card_save_test.dart
 * Description: Widget test verifying native QR image saving uses the public TelStorage save location.
 */

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/core/utils/native_save_helper.dart';
import 'package:telstorage/shared/widgets/dialogs/share_qr_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('share_qr_save_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets('Save QR writes PNG into TelStorage export folder',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          extensions: const [AppTheme.darkColorsExtension],
        ),
        home: const Scaffold(
          body: Center(
            child: ShareQrCard(
              shareUrl: 'https://storage.to/v/qr-test',
              title: 'vacation photo',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Save QR'), findsOneWidget);

    await tester.tap(find.text('Save QR'));
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      if (find.textContaining('saved to device').evaluate().isNotEmpty) break;
    }

    expect(find.textContaining('saved to device'), findsOneWidget);
    final qrDir = await resolveTargetDirectory(subpath: 'qr');
    final pngFiles = qrDir
        .listSync()
        .whereType<File>()
        .where((f) =>
            f.path.endsWith('.png') &&
            f.uri.pathSegments.last.startsWith('telstorage_qr_vacation_photo_'))
        .toList();
    expect(pngFiles, hasLength(1));
    expect(pngFiles.single.lengthSync(), greaterThan(0));
    for (final file in pngFiles) {
      file.deleteSync();
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });
}

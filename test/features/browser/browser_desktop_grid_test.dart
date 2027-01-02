/*
 * File: browser_desktop_grid_test.dart
 * Description: Widget tests verifying BrowserGridContent scales column count responsively between mobile and desktop widths.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/widgets/browser_grid_content.dart';
import 'package:telstorage/shared/widgets/tiles/app_file_grid_tile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final folders = List.generate(
    4,
    (i) => FolderRecord(
      id: 'folder_$i',
      name: 'Folder $i',
      createdAt: DateTime(2026, 1, 1),
    ),
  );

  final files = List.generate(
    8,
    (i) => FileRecord(
      fileId: 'file_$i',
      name: 'document_$i.pdf',
      metadataMessageId: 100 + i,
      sizeMb: 2.5,
      mimeType: 'application/pdf',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash_$i',
    ),
  );

  BrowserState sampleState() => BrowserState(
        isInitialized: true,
        isGridView: true,
        folders: folders,
        files: files,
      );

  testWidgets('renders 2 file columns on compact mobile width (390px)',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: BrowserGridContent(
            state: sampleState(),
            onToggleSelection: (_, {required isFolder}) {},
            onOpenFolder: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    final firstTop = tester.getTopLeft(find.byType(AppFileGridTile).at(0)).dy;
    final rowCount = tester
        .widgetList<AppFileGridTile>(find.byType(AppFileGridTile))
        .where((
          _,
        ) =>
            true)
        .length;
    var firstRowTiles = 0;
    for (var i = 0; i < rowCount; i++) {
      final dy = tester.getTopLeft(find.byType(AppFileGridTile).at(i)).dy;
      if ((dy - firstTop).abs() < 1.0) firstRowTiles++;
    }
    expect(firstRowTiles, 2);
  });

  testWidgets('renders at least 4 file columns on desktop width (1280px)',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: BrowserGridContent(
            state: sampleState(),
            onToggleSelection: (_, {required isFolder}) {},
            onOpenFolder: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    final firstTop = tester.getTopLeft(find.byType(AppFileGridTile).at(0)).dy;
    final total = tester.widgetList(find.byType(AppFileGridTile)).length;
    var firstRowTiles = 0;
    for (var i = 0; i < total; i++) {
      final dy = tester.getTopLeft(find.byType(AppFileGridTile).at(i)).dy;
      if ((dy - firstTop).abs() < 1.0) firstRowTiles++;
    }
    expect(firstRowTiles, greaterThanOrEqualTo(4));
  });
}

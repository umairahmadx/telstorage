/*
 * File: document_viewer_screen_test.dart
 * Description: Widget tests verifying DocumentViewerScreen route rendering, loading state, and adapter delegation.
 */

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/document_viewer/document_viewer_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/document_viewer/viewmodel/document_viewer_viewmodel.dart';
import 'package:telstorage/features/viewer/presentation/screens/document_viewer/widgets/office_fallback_card.dart';
import 'package:telstorage/features/viewer/presentation/screens/document_viewer/widgets/text_editor_adapter.dart';

void main() {
  group('DocumentViewerScreen Widget Tests', () {
    testWidgets('renders loading indicator when document is loading', (
      tester,
    ) async {
      final record = FileRecord(
        fileId: 'doc1',
        name: 'terms.pdf',
        metadataMessageId: 1,
        sizeMb: 1.0,
        mimeType: 'application/pdf',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'h',
      );

      final vm = DocumentViewerViewModel(file: record);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: DocumentViewerScreen(file: record, viewModel: vm),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('renders TextEditorAdapter for text files', (tester) async {
      final record = FileRecord(
        fileId: 'txt1',
        name: 'notes.txt',
        metadataMessageId: 2,
        sizeMb: 0.1,
        mimeType: 'text/plain',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'h',
      );

      final vm = DocumentViewerViewModel(file: record);
      final tempFile = File('${Directory.systemTemp.path}/test_screen_note.txt')
        ..writeAsStringSync('Hello Screen');
      vm.setLoadedForTest(tempFile, 'Hello Screen');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: DocumentViewerScreen(file: record, viewModel: vm),
        ),
      );

      expect(find.byType(TextEditorAdapter), findsOneWidget);

      if (tempFile.existsSync()) tempFile.deleteSync();
    });

    testWidgets('renders text editor from in-memory document bytes', (
      tester,
    ) async {
      final record = FileRecord(
        fileId: 'txt_bytes',
        name: 'notes.txt',
        metadataMessageId: 7,
        sizeMb: 0.1,
        mimeType: 'text/plain',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'h',
      );

      final vm = DocumentViewerViewModel(file: record);
      final bytes = Uint8List.fromList(utf8.encode('Hello from bytes'));
      vm.setLoadedBytesForTest(bytes, 'Hello from bytes');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: DocumentViewerScreen(file: record, viewModel: vm),
        ),
      );

      expect(vm.hasContent, isTrue);
      expect(find.byType(TextEditorAdapter), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('renders OfficeFallbackCard for office documents', (
      tester,
    ) async {
      final record = FileRecord(
        fileId: 'doc_office',
        name: 'sheet.xlsx',
        metadataMessageId: 3,
        sizeMb: 2.0,
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'h',
      );

      final vm = DocumentViewerViewModel(file: record);
      final tempFile = File('${Directory.systemTemp.path}/test_sheet.xlsx')
        ..writeAsStringSync('dummy');
      vm.setLoadedForTest(tempFile, '');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: DocumentViewerScreen(file: record, viewModel: vm),
        ),
      );

      expect(find.byType(OfficeFallbackCard), findsOneWidget);

      if (tempFile.existsSync()) tempFile.deleteSync();
    });

    testWidgets('loading progress card keeps a fixed height', (tester) async {
      final record = FileRecord(
        fileId: 'doc_fixed_load',
        name: 'terms.pdf',
        metadataMessageId: 5,
        sizeMb: 1.0,
        mimeType: 'application/pdf',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'h',
      );

      final vm = DocumentViewerViewModel(file: record);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: DocumentViewerScreen(file: record, viewModel: vm),
        ),
      );

      final card = find.byKey(const Key('loadingProgressCard'));
      expect(card, findsOneWidget);
      expect(tester.getSize(card).height, 100);
    });

    testWidgets('saving progress card keeps a fixed size as status text grows',
        (
      tester,
    ) async {
      final record = FileRecord(
        fileId: 'txt_fixed_save',
        name: 'fixed.txt',
        metadataMessageId: 6,
        sizeMb: 0.1,
        mimeType: 'text/plain',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'h',
      );

      final vm = DocumentViewerViewModel(file: record);
      final tempFile = File('${Directory.systemTemp.path}/test_fixed_size.txt')
        ..writeAsStringSync('Hello');
      vm.setLoadedForTest(tempFile, 'Hello');
      vm.setSavingForTest(isSaving: true, statusMessage: 'Saving…');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: DocumentViewerScreen(file: record, viewModel: vm),
        ),
      );

      final card = find.byKey(const Key('savingProgressCard'));
      expect(card, findsOneWidget);
      final shortMessageSize = tester.getSize(card);

      // A much longer status message plus a progress value must not resize
      // the card in either dimension.
      vm.setSavingForTest(
        isSaving: true,
        statusMessage:
            'Saving changes to Telegram… this status message is intentionally '
            'very long so the card would have grown taller and wider before '
            'the fixed-size progress card was implemented',
        progress: 0.42,
      );
      await tester.pump();

      final longMessageSize = tester.getSize(card);
      expect(longMessageSize, shortMessageSize);
      expect(shortMessageSize.width, 260);
      expect(shortMessageSize.height, 170);

      if (tempFile.existsSync()) tempFile.deleteSync();
    });
  });
}

/*
 * File: browser_restore_action_visibility_test.dart
 * Description: Regression test verifying the batch restore action is offered
 * when browsing nested folders inside a backup source tree.
 */

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/browser_screen.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _FakeRestoreStorageRepo implements StorageRepository {
  final List<FolderRecord> folders;
  final List<FileRecord> files;

  _FakeRestoreStorageRepo({required this.folders, required this.files});

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  List<FolderRecord> get currentFolders => folders;

  @override
  List<FileRecord> get currentFiles => files;

  @override
  List<FolderRecord> getFolders(String? parentId) =>
      folders.where((f) => f.parentId == parentId).toList();

  @override
  List<FileRecord> getFiles(String? folderId) =>
      files.where((f) => f.folderId == folderId).toList();

  @override
  FolderRecord? getFolder(String folderId) {
    for (final folder in folders) {
      if (folder.id == folderId) return folder;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('restore action is visible in nested backup folders',
      (tester) async {
    final now = DateTime(2026, 1, 1);
    final folders = [
      FolderRecord(
          id: 'backup', name: 'Backup', parentId: null, createdAt: now),
      FolderRecord(
        id: 'camera',
        name: 'Camera',
        parentId: 'backup',
        createdAt: now,
      ),
      FolderRecord(
          id: 'year', name: '2024', parentId: 'camera', createdAt: now),
    ];
    final files = [
      FileRecord(
        fileId: 'file-1',
        name: 'a.jpg',
        folderId: 'year',
        metadataMessageId: 1,
        sizeMb: 1,
        mimeType: 'image/jpeg',
        uploadedAt: now,
        chunkCount: 1,
        sha256Hash: 'hash',
      ),
    ];
    final repository = _FakeRestoreStorageRepo(folders: folders, files: files);
    ServiceLocator.instance.setStorageRepositoryForTesting(repository);

    final bloc = BrowserBloc(repository);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: BlocProvider<BrowserBloc>.value(
          value: bloc,
          child: const BrowserScreen(currentFolderId: 'year'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    bloc.add(ToggleItemSelection('file-1', isFolder: false));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byTooltip('Restore selected to device'), findsOneWidget);
  });
}

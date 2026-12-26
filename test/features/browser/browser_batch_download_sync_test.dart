/*
 * File: browser_batch_download_sync_test.dart
 * Description: Regression test ensuring batch download resolves unsynced nested folder trees before showing confirmation.
 */

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/sync_service.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/browser_screen.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _MutableRestoreStorageRepo implements StorageRepository {
  final List<FolderRecord> folders;
  final List<FileRecord> files;

  _MutableRestoreStorageRepo({required this.folders, required this.files});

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
  bool isFolderPartitionSynced(String folderId) => false;

  @override
  int getFilesInFolderCount(String folderId) =>
      files.where((f) => f.folderId == folderId).length +
      folders.where((f) => f.parentId == folderId).length;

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

class _SyncingSyncService extends Fake implements SyncService {
  final List<String> syncedFolderIds = [];
  final void Function(String folderId) onSync;

  _SyncingSyncService(this.onSync);

  @override
  Future<void> ensureFolderTreeSynced(String folderId) async {
    syncedFolderIds.add(folderId);
    onSync(folderId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  tearDown(() => Connectivity.mockConnectionStatus = null);

  testWidgets(
      'batch download syncs selected folder trees before counting files',
      (tester) async {
    Connectivity.mockConnectionStatus = true;
    final now = DateTime(2026, 1, 1);
    final folders = [
      FolderRecord(
          id: 'camera', name: 'Camera', parentId: null, createdAt: now),
      FolderRecord(
          id: 'year', name: '2024', parentId: 'camera', createdAt: now),
    ];
    final repository = _MutableRestoreStorageRepo(folders: folders, files: []);
    ServiceLocator.instance.setStorageRepositoryForTesting(repository);
    final syncService = _SyncingSyncService((folderId) {
      repository.files.add(FileRecord(
        fileId: 'nested-file',
        name: 'trip.jpg',
        folderId: folderId,
        metadataMessageId: 1,
        sizeMb: 2,
        mimeType: 'image/jpeg',
        uploadedAt: now,
        chunkCount: 1,
        sha256Hash: 'hash-sync',
      ));
    });
    ServiceLocator.instance.setSyncServiceForTesting(syncService);

    final bloc = BrowserBloc(repository);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          extensions: const [AppTheme.darkColorsExtension],
        ),
        home: BlocProvider<BrowserBloc>.value(
          value: bloc,
          child: const BrowserScreen(currentFolderId: 'camera'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    bloc.add(ToggleItemSelection('year', isFolder: true));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('Download selected'));
    await tester.pumpAndSettle();

    expect(syncService.syncedFolderIds, equals(['year']));
    expect(find.text('Download 1 file?'), findsOneWidget);
    expect(find.text('No Files Selected'), findsNothing);
  });
}

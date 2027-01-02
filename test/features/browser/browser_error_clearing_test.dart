/*
 * File: browser_error_clearing_test.dart
 * Description: Regression tests ensuring transient browser errors clear on successful actions and UI state changes.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import 'package:telstorage/features/storage/domain/repositories/storage_repository_contract.dart';

class _ToggleFailureRepository implements StorageRepositoryContract {
  bool fail = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  List<FolderRecord> get currentFolders => const [];

  @override
  List<FileRecord> get currentFiles => const [];

  @override
  List<FolderRecord> getFolders(String? parentId) => const [];

  @override
  List<FileRecord> getFiles(String? folderId) => const [];

  @override
  Future<Result<void>> enqueueDownload(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async =>
      fail
          ? const Failure(UnknownFailure('download queue unavailable'))
          : const Success(null);
}

FileRecord _file() => FileRecord(
      fileId: 'toggle_fail_file',
      name: 'photo.jpg',
      metadataMessageId: 1,
      sizeMb: 1,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

Future<void> _enqueueFailure(BrowserBloc bloc) async {
  bloc.add(EnqueueDownload(_file()));
  await Future<void>.delayed(const Duration(milliseconds: 50));
  expect(bloc.state.errorMessage, contains('download queue unavailable'));
}

void main() {
  test('selection changes clear stale browser errors', () async {
    final bloc = BrowserBloc(_ToggleFailureRepository());
    addTearDown(bloc.close);

    await _enqueueFailure(bloc);
    bloc.add(ToggleItemSelection('folder-1', isFolder: true));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(bloc.state.errorMessage, isNull);
  });

  test('search changes clear stale browser errors', () async {
    final bloc = BrowserBloc(_ToggleFailureRepository());
    addTearDown(bloc.close);

    await _enqueueFailure(bloc);
    bloc.add(SearchQueryChanged('photo'));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(bloc.state.errorMessage, isNull);
  });

  test('successful enqueue clears a previous browser error', () async {
    final repository = _ToggleFailureRepository();
    final bloc = BrowserBloc(repository);
    addTearDown(bloc.close);

    await _enqueueFailure(bloc);
    repository.fail = false;
    bloc.add(EnqueueDownload(_file()));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(bloc.state.errorMessage, isNull);
  });
}

/*
 * File: browser_enqueue_failure_test.dart
 * Description: Regression tests ensuring browser download/share enqueue Result failures surface an error state.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_view_model.dart';
import 'package:telstorage/features/storage/domain/repositories/storage_repository_contract.dart';

class _FailingEnqueueRepository implements StorageRepositoryContract {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Result<void>> enqueueDownload(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async =>
      const Failure(UnknownFailure('download queue unavailable'));

  @override
  Future<Result<void>> enqueueWebShare(
    FileRecord file, {
    String? password,
    int? expiryDays,
    String? vanitySlug,
    int? maxDownloads,
  }) async =>
      const Failure(UnknownFailure('share queue unavailable'));
}

FileRecord _file() => FileRecord(
      fileId: 'enqueue_fail_file',
      name: 'photo.jpg',
      metadataMessageId: 1,
      sizeMb: 1,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

void main() {
  test('download enqueue failure is surfaced in browser state', () async {
    final bloc = BrowserBloc(_FailingEnqueueRepository());
    addTearDown(bloc.close);

    bloc.add(EnqueueDownload(_file()));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(bloc.state.errorMessage, contains('download queue unavailable'));
  });

  test('share enqueue failure is surfaced in browser state', () async {
    final bloc = BrowserBloc(_FailingEnqueueRepository());
    addTearDown(bloc.close);

    bloc.add(EnqueueShare(_file()));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(bloc.state.errorMessage, contains('share queue unavailable'));
  });
}

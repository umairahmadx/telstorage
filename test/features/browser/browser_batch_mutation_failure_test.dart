/*
 * File: browser_batch_mutation_failure_test.dart
 * Description: Regression tests ensuring browser batch delete and copy surface repository failures instead of treating them as success.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/features/browser/presentation/screens/browser/viewmodel/browser_batch_helper.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _FailingBatchStorageRepo implements StorageRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<Result<void>> deleteFolder(String folderId) async =>
      const Failure(UnknownFailure('folder delete failed'));

  @override
  Future<Result<void>> deleteFile(String fileId) async =>
      const Failure(UnknownFailure('file delete failed'));

  @override
  Future<Result<void>> copyFile(String fileId, String? targetFolderId) async =>
      const Failure(UnknownFailure('file copy failed'));
}

void main() {
  test('batch delete propagates folder deletion failure', () async {
    await expectLater(
      BrowserBatchHelper.executeBatchDelete(
        folderIds: {'folder-1'},
        fileIds: const {},
        repository: _FailingBatchStorageRepo(),
      ),
      throwsA(isA<Exception>().having(
          (e) => e.toString(), 'message', contains('folder delete failed'))),
    );
  });

  test('batch delete propagates file deletion failure', () async {
    await expectLater(
      BrowserBatchHelper.executeBatchDelete(
        folderIds: const {},
        fileIds: {'file-1'},
        repository: _FailingBatchStorageRepo(),
      ),
      throwsA(isA<Exception>().having(
          (e) => e.toString(), 'message', contains('file delete failed'))),
    );
  });

  test('batch copy propagates file copy failure', () async {
    await expectLater(
      BrowserBatchHelper.executeBatchCopy(
        folderIds: const {},
        fileIds: {'file-1'},
        targetFolderId: 'target',
        repository: _FailingBatchStorageRepo(),
      ),
      throwsA(isA<Exception>().having(
          (e) => e.toString(), 'message', contains('file copy failed'))),
    );
  });
}

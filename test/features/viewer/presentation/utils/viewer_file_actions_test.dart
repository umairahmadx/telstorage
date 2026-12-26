/*
 * File: viewer_file_actions_test.dart
 * Description: Unit tests for viewer rename and delete execution helpers.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/features/storage/domain/repositories/storage_repository_contract.dart';
import 'package:telstorage/features/viewer/presentation/utils/viewer_file_actions.dart';

class _FakeViewerRepository implements StorageRepositoryContract {
  FileRecord? storedFile;
  Result<void> renameResult = const Success(null);
  Result<void> deleteResult = const Success(null);
  bool throwOnRename = false;
  bool throwOnDelete = false;
  int renameCalls = 0;
  int deleteCalls = 0;
  String? lastRename;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  FileRecord? getFile(String fileId) =>
      storedFile?.fileId == fileId ? storedFile : null;

  @override
  Future<Result<void>> renameFile(String fileId, String newName) async {
    renameCalls++;
    lastRename = newName;
    if (throwOnRename) throw StateError('disk full');
    if (renameResult.isSuccess) {
      storedFile?.name = newName;
    }
    return renameResult;
  }

  @override
  Future<Result<void>> deleteFile(String fileId) async {
    deleteCalls++;
    if (throwOnDelete) throw StateError('locked');
    return deleteResult;
  }
}

FileRecord _file() => FileRecord(
      fileId: 'viewer_action_file',
      name: 'vacation.jpg',
      metadataMessageId: 7,
      sizeMb: 1.5,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'viewer-action-hash',
    );

void main() {
  group('ViewerFileActions.renameFile', () {
    test('blank requested name is treated as cancellation', () async {
      final repository = _FakeViewerRepository()..storedFile = _file();
      final result = await ViewerFileActions.renameFile(
        repository: repository,
        file: repository.storedFile!,
        requestedName: '   ',
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<CancelledFailure>());
      expect(repository.renameCalls, 0);
    });

    test('trims the new name and returns the updated repository record',
        () async {
      final repository = _FakeViewerRepository()..storedFile = _file();
      final result = await ViewerFileActions.renameFile(
        repository: repository,
        file: repository.storedFile!,
        requestedName: '  beach.jpg  ',
      );

      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull?.name, 'beach.jpg');
      expect(repository.renameCalls, 1);
      expect(repository.lastRename, 'beach.jpg');
    });

    test('returns a renamed display copy when repository record is absent',
        () async {
      final repository = _FakeViewerRepository();
      final result = await ViewerFileActions.renameFile(
        repository: repository,
        file: _file(),
        requestedName: 'renamed.jpg',
      );

      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull?.fileId, 'viewer_action_file');
      expect(result.dataOrNull?.name, 'renamed.jpg');
      expect(result.dataOrNull?.metadataMessageId, 7);
      expect(result.dataOrNull?.mimeType, 'image/jpeg');
    });

    test('propagates repository failure without exposing a rename', () async {
      final repository = _FakeViewerRepository()
        ..storedFile = _file()
        ..renameResult = const Failure(NetworkFailure('offline'));
      final result = await ViewerFileActions.renameFile(
        repository: repository,
        file: repository.storedFile!,
        requestedName: 'offline.jpg',
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<NetworkFailure>());
      expect(repository.renameCalls, 1);
    });

    test('converts thrown rename errors into unknown failures', () async {
      final repository = _FakeViewerRepository()
        ..storedFile = _file()
        ..throwOnRename = true;
      final result = await ViewerFileActions.renameFile(
        repository: repository,
        file: repository.storedFile!,
        requestedName: 'locked.jpg',
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<UnknownFailure>());
    });
  });

  group('ViewerFileActions.deleteFile', () {
    test('unconfirmed delete is cancelled without touching repository',
        () async {
      final repository = _FakeViewerRepository()..storedFile = _file();
      final result = await ViewerFileActions.deleteFile(
        repository: repository,
        file: repository.storedFile!,
        confirmed: false,
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<CancelledFailure>());
      expect(repository.deleteCalls, 0);
    });

    test('confirmed delete invokes repository and returns success', () async {
      final repository = _FakeViewerRepository()..storedFile = _file();
      final result = await ViewerFileActions.deleteFile(
        repository: repository,
        file: repository.storedFile!,
        confirmed: true,
      );

      expect(result.isSuccess, isTrue);
      expect(repository.deleteCalls, 1);
    });

    test('propagates repository delete failure', () async {
      final repository = _FakeViewerRepository()
        ..storedFile = _file()
        ..deleteResult = const Failure(NotFoundFailure('missing'));
      final result = await ViewerFileActions.deleteFile(
        repository: repository,
        file: repository.storedFile!,
        confirmed: true,
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<NotFoundFailure>());
      expect(repository.deleteCalls, 1);
    });

    test('converts thrown delete errors into unknown failures', () async {
      final repository = _FakeViewerRepository()
        ..storedFile = _file()
        ..throwOnDelete = true;
      final result = await ViewerFileActions.deleteFile(
        repository: repository,
        file: repository.storedFile!,
        confirmed: true,
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<UnknownFailure>());
    });
  });
}

/*
 * File: home_view_model_result_failure_test.dart
 * Description: Unit tests verifying HomeCubit surfaces repository Result failures and clears stale errors after successful actions.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/features/home/presentation/screens/home/viewmodel/home_view_model.dart';
import 'package:telstorage/features/storage/data/repositories/storage_repository.dart';

class _FailableStorageRepository extends Fake implements StorageRepository {
  bool shouldFail = true;

  Result<void> _result() => shouldFail
      ? const Failure(UnknownFailure('disk full'))
      : const Success(null);

  @override
  Future<String?> getUserEmail() async => null;

  @override
  List<FileRecord> getRecentFiles(int limit) => const [];

  @override
  int getTotalFiles() => 0;

  @override
  double getTotalSizeMb() => 0.0;

  @override
  int getTotalShares() => 0;

  @override
  int getTotalCompletedDownloads() => 0;

  @override
  Future<Result<void>> enqueueDownload(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async =>
      _result();

  @override
  Future<Result<void>> enqueueWebShare(
    FileRecord file, {
    String? password,
    int? expiryDays,
    String? vanitySlug,
    int? maxDownloads,
  }) async =>
      _result();

  @override
  Future<Result<void>> renameFile(String fileId, String newName) async =>
      _result();

  @override
  Future<Result<void>> deleteFile(String fileId) async => _result();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FailableStorageRepository repository;

  final file = FileRecord(
    fileId: 'home_file_1',
    name: 'report.pdf',
    metadataMessageId: 1,
    sizeMb: 1.0,
    mimeType: 'application/pdf',
    uploadedAt: DateTime(2026, 1, 1),
    chunkCount: 1,
    sha256Hash: 'hash_home',
  );

  setUp(() {
    repository = _FailableStorageRepository();
    ServiceLocator.instance.setStorageRepositoryForTesting(repository);
  });

  group('HomeCubit repository result failures', () {
    test('surfaces download, share, rename, and delete failures', () async {
      final cubit = HomeCubit();

      await cubit.downloadFile(file);
      expect(cubit.state.errorMessage,
          equals('Failed to start download: disk full'));

      await cubit.shareFile(file);
      expect(cubit.state.errorMessage,
          equals('Failed to start sharing: disk full'));

      await cubit.renameFile(file.fileId, 'renamed.pdf');
      expect(
          cubit.state.errorMessage, equals('Failed to rename file: disk full'));

      await cubit.deleteFile(file.fileId);
      expect(
          cubit.state.errorMessage, equals('Failed to delete file: disk full'));

      await cubit.close();
    });

    test('clears prior error after a successful retry', () async {
      final cubit = HomeCubit();

      await cubit.downloadFile(file);
      expect(cubit.state.errorMessage, isNotNull);

      repository.shouldFail = false;
      await cubit.downloadFile(file);
      expect(cubit.state.errorMessage, isNull);

      await cubit.close();
    });
  });
}

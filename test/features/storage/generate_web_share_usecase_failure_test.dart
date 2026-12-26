/*
 * File: generate_web_share_usecase_failure_test.dart
 * Description: Regression test ensuring the web-share use case preserves repository Failures instead of reporting success.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/features/storage/domain/repositories/storage_repository_contract.dart';
import 'package:telstorage/features/storage/domain/usecases/generate_web_share_usecase.dart';

class _FailingShareEnqueuer implements WebShareEnqueuer {
  @override
  Future<Result<void>> enqueueWebShare(
    FileRecord file, {
    String? password,
    int? expiryDays,
    String? vanitySlug,
    int? maxDownloads,
  }) async =>
      const Failure(UnknownFailure('share queue full'));
}

void main() {
  test('web-share use case returns repository Failure', () async {
    final file = FileRecord(
      fileId: 'share_usecase_file',
      name: 'doc.pdf',
      metadataMessageId: 1,
      sizeMb: 1,
      mimeType: 'application/pdf',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash',
    );

    final result = await GenerateWebShareUseCase(_FailingShareEnqueuer())(
      GenerateWebShareParams(file: file, password: 'secret'),
    );

    expect(result.isFailure, isTrue);
    expect(result.failureOrNull?.message, equals('share queue full'));
  });
}

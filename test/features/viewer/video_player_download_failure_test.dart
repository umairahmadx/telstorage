/*
 * File: video_player_download_failure_test.dart
 * Description: Regression test ensuring failed video download enqueue reports an error instead of claiming the download started.
 */

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/thumbnail_repository.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/storage/domain/repositories/storage_repository_contract.dart';
import 'package:telstorage/features/storage/domain/usecases/download_file_usecase.dart';
import 'package:telstorage/features/viewer/presentation/screens/video_player/video_player_screen.dart';
import 'package:telstorage/features/viewer/presentation/screens/video_player/viewmodel/video_player_view_model.dart';

class _FakeThumbnailRepository extends Fake implements ThumbnailRepository {
  @override
  void pauseDownloads() {}

  @override
  void resumeDownloads() {}

  @override
  Future<dynamic> getThumbnailData(FileRecord file,
          {bool isPriority = false}) async =>
      null;

  @override
  Uint8List? getMemoryCachedBytes(String fileId) => null;
}

class _FailingDownloadEnqueuer implements DownloadEnqueuer {
  @override
  Future<Result<void>> enqueueDownload(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async =>
      const Failure(UnknownFailure('download queue full'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('failed video download start shows an error snackbar',
      (tester) async {
    final file = FileRecord(
      fileId: 'video_download_fail',
      name: 'clip.mp4',
      metadataMessageId: 1,
      sizeMb: 2,
      mimeType: 'video/mp4',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash',
    );
    ServiceLocator.instance
        .setThumbnailRepositoryForTesting(_FakeThumbnailRepository());
    ServiceLocator.instance.setDownloadFileUseCaseForTesting(
      DownloadFileUseCase(_FailingDownloadEnqueuer()),
    );
    ServiceLocator.instance.setInitializedForTesting(true);
    addTearDown(() => ServiceLocator.instance.setInitializedForTesting(false));
    final viewModel = VideoPlayerViewModel();
    addTearDown(viewModel.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: VideoPlayerScreen(
          videos: [file],
          initialIndex: 0,
          viewModel: viewModel,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('Save to Downloads'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      find.textContaining('Failed to start download: download queue full'),
      findsOneWidget,
    );
    expect(find.textContaining('Download started for'), findsNothing);
  });
}

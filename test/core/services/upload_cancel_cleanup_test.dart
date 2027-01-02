/*
 * File: upload_cancel_cleanup_test.dart
 * Description: Regression tests ensuring cancelled resumed uploads delete cached chunks and thumbnails.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/chunk_info.dart';
import 'package:telstorage/core/services/chunk_resume_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/upload_cancel_cleanup.dart';

class _RecordingTelegram extends Fake implements TelegramService {
  final List<int> deletedMessageIds = [];

  @override
  Future<void> deleteMessages(List<int> messageIds) async {
    deletedMessageIds.addAll(messageIds);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('upload_cancel_cleanup_');
    Hive.init(tempDir.path);
    await Hive.openBox(AppConstants.uploadChunksBox);
  });

  tearDown(() async {
    if (Hive.isBoxOpen(AppConstants.uploadChunksBox)) {
      await Hive.box(AppConstants.uploadChunksBox).deleteFromDisk();
    }
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
      'cancelling a resumed upload deletes cached chunk and thumbnail messages',
      () async {
    const resumeKey = 'resume_hash';
    final resume = ChunkResumeService.instance;
    await resume.saveUploadedChunk(
      resumeKey,
      1,
      ChunkInfo(index: 1, messageId: 51, sizeMb: 1.0),
    );
    await resume.saveUploadedChunk(
      resumeKey,
      2,
      ChunkInfo(index: 2, messageId: 52, sizeMb: 1.0),
    );
    await resume.saveThumbnailMessageId(resumeKey, 77);
    final telegram = _RecordingTelegram();

    await cleanupCancelledUpload(
      telegram: telegram,
      messageIds: [88, 0, 88],
      activeResumeKey: resumeKey,
      fileHash: resumeKey,
    );

    expect(
      telegram.deletedMessageIds.toSet(),
      equals({51, 52, 77, 88}),
    );
    expect(resume.getUploadedChunks(resumeKey), isEmpty);
    expect(resume.getCachedThumbnailMessageId(resumeKey), isNull);
  });
}

/*
 * File: file_remote_deletion_helper.dart
 * Description: Deletes remote Telegram metadata, chunks, and thumbnails for a file while preserving payloads shared by another local copy.
 */

import 'dart:convert';

import 'package:hive/hive.dart';

import '../constants/app_constants.dart';
import '../models/file_record.dart';
import '../utils/app_logger.dart';
import 'telegram_service.dart';

/// Whether another local file references the same remote metadata message/file.
bool isRemoteMetadataShared({
  required String fileId,
  int? metadataMessageId,
  String? metadataFileId,
}) {
  if (!Hive.isBoxOpen(AppConstants.filesBox)) return false;
  return Hive.box<FileRecord>(AppConstants.filesBox)
      .values
      .where((other) => other.fileId != fileId)
      .any((other) =>
          (metadataFileId != null &&
              metadataFileId.isNotEmpty &&
              other.metadataFileId == metadataFileId) ||
          (metadataMessageId != null &&
              metadataMessageId > 0 &&
              other.metadataMessageId == metadataMessageId));
}

/// Deletes remote messages owned by [fileId] unless another local file still
/// references the same metadata or content payload.
Future<void> deleteRemoteFileMessages({
  required TelegramService telegram,
  required String fileId,
  int? metadataMessageId,
  String? metadataFileId,
  String? sha256Hash,
}) async {
  final otherFiles = Hive.isBoxOpen(AppConstants.filesBox)
      ? Hive.box<FileRecord>(AppConstants.filesBox)
          .values
          .where((other) => other.fileId != fileId)
          .toList()
      : const <FileRecord>[];
  final metadataShared = isRemoteMetadataShared(
    fileId: fileId,
    metadataMessageId: metadataMessageId,
    metadataFileId: metadataFileId,
  );
  final contentShared = sha256Hash != null &&
      sha256Hash.isNotEmpty &&
      otherFiles.any((other) => other.sha256Hash == sha256Hash);

  final messageIdsToDelete = <int>{};
  if (!metadataShared && metadataMessageId != null && metadataMessageId > 0) {
    messageIdsToDelete.add(metadataMessageId);
  }

  if (!metadataShared &&
      !contentShared &&
      metadataFileId != null &&
      metadataFileId.isNotEmpty) {
    try {
      final bytes = await telegram.downloadByFileId(metadataFileId);
      final fileMeta = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final chunks = fileMeta['chunks'] as List? ?? [];
      for (final chunk in chunks) {
        final cId = chunk['message_id'];
        if (cId is int && cId > 0) messageIdsToDelete.add(cId);
      }
      final thumbMsgId = fileMeta['thumbnail_message_id'];
      if (thumbMsgId is int && thumbMsgId > 0) {
        messageIdsToDelete.add(thumbMsgId);
      }
    } catch (e) {
      AppLogger.w('Could not fetch remote chunk metadata: $e',
          tag: 'FileManager', error: e);
    }
  }

  if (messageIdsToDelete.isNotEmpty) {
    try {
      await telegram.deleteMessages(messageIdsToDelete.toList());
    } catch (e) {
      AppLogger.w('Bulk deletion failed for file messages: $e',
          tag: 'FileManager', error: e);
    }
  }
}

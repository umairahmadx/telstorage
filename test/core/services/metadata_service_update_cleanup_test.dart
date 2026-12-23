/*
 * File: metadata_service_update_cleanup_test.dart
 * Description: Regression test ensuring old metadata message cleanup failure does not fail a completed metadata update.
 */

import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/app_metadata.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _CleanupTelegram extends TelegramService {
  int deleteCalls = 0;
  int pinCalls = 0;

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async =>
      {'message_id': 250, 'file_id': 'new_meta_file'};

  @override
  Future<void> pinMessage(int messageId) async {
    pinCalls++;
  }

  @override
  Future<void> deleteMessage(int messageId) async {
    deleteCalls++;
    throw Exception('message already deleted');
  }
}

class _MemoryStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<String?> read(
          {required String key,
          IOSOptions? iOptions,
          AndroidOptions? aOptions,
          LinuxOptions? lOptions,
          WebOptions? webOptions,
          MacOsOptions? mOptions,
          WindowsOptions? wOptions}) async =>
      values[key];

  @override
  Future<void> write(
      {required String key,
      required String? value,
      IOSOptions? iOptions,
      AndroidOptions? aOptions,
      LinuxOptions? lOptions,
      WebOptions? webOptions,
      MacOsOptions? mOptions,
      WindowsOptions? wOptions}) async {
    if (value != null) values[key] = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('update succeeds when deleting the old metadata message fails',
      () async {
    final telegram = _CleanupTelegram();
    final storage = _MemoryStorage();
    final service = MetadataService(telegram, storage: storage);
    final meta = AppMetadata(
      owner: 'owner@example.com',
      storageUsedMb: 1,
      totalFiles: 1,
      metadataMessageId: 120,
      folders: <Folder>[],
      folderPartitionsMap: <String, int>{},
      recentFiles: <FileRef>[],
      categories: <String, CategoryStat>{},
      lastSynced: DateTime(2026),
    );

    await service.update(meta);

    expect(telegram.pinCalls, equals(1));
    expect(telegram.deleteCalls, equals(1));
    expect(meta.metadataMessageId, equals(250));
    expect(meta.lastSynced.year, greaterThanOrEqualTo(2026));
    expect(storage.values[AppConstants.keyMetadataMessageId], equals('250'));
    expect(storage.values[AppConstants.keyMetadataFileId],
        equals('new_meta_file'));
  });
}

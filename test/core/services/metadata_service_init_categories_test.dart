/*
 * File: metadata_service_init_categories_test.dart
 * Description: Regression test ensuring first-time metadata initialization uses
 * the canonical category buckets shared with uploads, deletes, and reset.
 */

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _InitTelegram extends TelegramService {
  Map<String, dynamic>? uploadedMetadata;

  @override
  Future<int> getPinnedMessageId() async {
    throw Exception('No pinned message found');
  }

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadedMetadata = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    return {'message_id': 77, 'file_id': 'fresh_meta'};
  }

  @override
  Future<void> unpinAllMessages() async {}

  @override
  Future<void> pinMessage(int messageId) async {}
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

  test('initMetadata creates canonical category buckets', () async {
    final telegram = _InitTelegram();
    final service = MetadataService(
      telegram,
      storage: _MemoryStorage(),
    );

    await service.initMetadata('owner@example.com');

    final categories = telegram.uploadedMetadata!['categories'] as Map;
    expect(
      categories.keys.toSet(),
      equals({
        'images',
        'videos',
        'documents',
        'audio',
        'archives',
        'others',
      }),
    );
    expect(categories.containsKey('docs'), isFalse);
    for (final stat in categories.values) {
      expect((stat as Map)['count'], equals(0));
      expect((stat['size_mb'] as num).toDouble(), equals(0.0));
    }
  });
}

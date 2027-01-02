/*
 * File: metadata_service_pinned_error_test.dart
 * Description: Regression test ensuring transient pinned-message lookup failures never trigger fresh metadata creation.
 */

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';

class _TransientPinnedTelegram extends Fake implements TelegramService {
  int uploadCalls = 0;
  int unpinCalls = 0;
  int pinCalls = 0;

  @override
  Future<int> getPinnedMessageId() async {
    throw Exception('socket timeout while reading pinned message');
  }

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    uploadCalls++;
    return {'message_id': 1, 'file_id': 'fresh_meta'};
  }

  @override
  Future<void> unpinAllMessages() async {
    unpinCalls++;
  }

  @override
  Future<void> pinMessage(int messageId) async {
    pinCalls++;
  }
}

void main() {
  test('initMetadata rethrows transient lookup errors without overwriting data',
      () async {
    final telegram = _TransientPinnedTelegram();
    final service = MetadataService(telegram);

    await expectLater(
      () => service.initMetadata('user@example.com'),
      throwsA(isA<Exception>()),
    );

    expect(telegram.uploadCalls, equals(0));
    expect(telegram.unpinCalls, equals(0));
    expect(telegram.pinCalls, equals(0));
  });
}

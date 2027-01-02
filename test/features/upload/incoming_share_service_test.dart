import 'dart:async';

import 'package:file_share_intent/file_share_intent.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/incoming_share_service.dart';

void main() {
  group('IncomingShareService', () {
    test('normalizes file URLs into local file paths', () {
      final sharedFile = SharedMediaFile(
        path: Uri.file('/tmp/shared/document.pdf').toString(),
        type: SharedMediaType.file,
      );

      expect(
        IncomingShareService.localPathFor(sharedFile),
        Uri.file('/tmp/shared/document.pdf').toFilePath(),
      );
    });

    test('leaves native paths unchanged', () {
      final sharedFile = SharedMediaFile(
        path: '/tmp/shared/document.pdf',
        type: SharedMediaType.file,
      );

      expect(
        IncomingShareService.localPathFor(sharedFile),
        '/tmp/shared/document.pdf',
      );
    });

    test('same file shared again right after completion is accepted', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final controller = StreamController<List<SharedMediaFile>>.broadcast();
      addTearDown(() async {
        debugDefaultTargetPlatformOverride = null;
        await controller.close();
      });
      final sharedFile = SharedMediaFile(
        path: '/tmp/shared/document.pdf',
        type: SharedMediaType.file,
      );
      FileShareIntent.setMockValues(
        initialMedia: [sharedFile],
        mediaStream: controller.stream,
      );
      final service = IncomingShareService.instance;

      await service.initialize();
      expect(service.hasPending, isTrue);
      await service.complete([sharedFile]);
      expect(service.hasPending, isFalse);

      controller.add([sharedFile]);
      await Future<void>.delayed(Duration.zero);

      expect(
        service.hasPending,
        isTrue,
        reason: 'completing a share must clear its dedupe window',
      );
    });
  });
}

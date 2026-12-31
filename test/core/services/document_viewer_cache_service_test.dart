/*
 * File: document_viewer_cache_service_test.dart
 * Description: Unit tests for DocumentViewerCacheService format detection and cache operations.
 */

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/document_viewer_cache_service.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';

class _GatedDownloadService extends Fake implements DownloadService {
  final Completer<Uint8List> gate = Completer<Uint8List>();
  final List<String> started = [];

  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    started.add(record.fileId);
    onProgress(0.5, 'Downloading');
    return await gate.future;
  }
}

class _BytesDownloadService extends Fake implements DownloadService {
  final Uint8List bytes;

  _BytesDownloadService(this.bytes);

  @override
  Future<Uint8List> downloadFile(
    FileRecord record,
    Function(double progress, String status) onProgress, {
    RequestPriority priority = RequestPriority.normal,
  }) async {
    onProgress(1.0, 'Done');
    return bytes;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('doc_cache_evict_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('DocumentViewerCacheService Format Detection', () {
    test('isPdfRecord identifies .pdf files correctly', () {
      final pdf = FileRecord(
        fileId: '1',
        name: 'contract.pdf',
        metadataMessageId: 1,
        sizeMb: 1.2,
        mimeType: 'application/pdf',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'abc',
      );
      expect(DocumentViewerCacheService.isPdfRecord(pdf), isTrue);
      expect(DocumentViewerCacheService.isDocumentRecord(pdf), isTrue);
      expect(DocumentViewerCacheService.isTextRecord(pdf), isFalse);
      expect(DocumentViewerCacheService.isOfficeRecord(pdf), isFalse);
    });

    test('isTextRecord identifies code and text files correctly', () {
      final textFiles = [
        'main.dart',
        'script.py',
        'app.js',
        'index.ts',
        'notes.txt',
        'README.md',
        'data.json',
        'config.yaml',
        'schema.sql',
        'run.sh',
      ];

      for (final name in textFiles) {
        final rec = FileRecord(
          fileId: name,
          name: name,
          metadataMessageId: 1,
          sizeMb: 0.1,
          mimeType: 'text/plain',
          uploadedAt: DateTime.now(),
          chunkCount: 1,
          sha256Hash: 'abc',
        );
        expect(DocumentViewerCacheService.isTextRecord(rec), isTrue,
            reason: '$name should be recognized as text/code');
        expect(DocumentViewerCacheService.isDocumentRecord(rec), isTrue);
        expect(DocumentViewerCacheService.isPdfRecord(rec), isFalse);
      }
    });

    test('isTextRecord recognizes hidden dotfiles without a text MIME', () {
      for (final name in ['.env', '.gitignore']) {
        final rec = FileRecord(
          fileId: name,
          name: name,
          metadataMessageId: 1,
          sizeMb: 0.1,
          mimeType: 'application/octet-stream',
          uploadedAt: DateTime.now(),
          chunkCount: 1,
          sha256Hash: 'abc',
        );
        expect(DocumentViewerCacheService.isTextRecord(rec), isTrue,
            reason: '$name should be recognized as text/code');
        expect(DocumentViewerCacheService.isDocumentRecord(rec), isTrue);
      }
    });

    test('isOfficeRecord identifies Office document formats', () {
      final officeFiles = [
        'report.docx',
        'sheets.xlsx',
        'slides.pptx',
        'legacy.doc',
        'data.xls',
        'deck.ppt',
        'doc.odt',
      ];

      for (final name in officeFiles) {
        final rec = FileRecord(
          fileId: name,
          name: name,
          metadataMessageId: 1,
          sizeMb: 2.0,
          mimeType: 'application/octet-stream',
          uploadedAt: DateTime.now(),
          chunkCount: 1,
          sha256Hash: 'abc',
        );
        expect(DocumentViewerCacheService.isOfficeRecord(rec), isTrue,
            reason: '$name should be recognized as office');
        expect(DocumentViewerCacheService.isDocumentRecord(rec), isTrue);
      }
    });

    test('Non-document files return false for all document checks', () {
      final nonDocs = ['song.mp3', 'video.mp4', 'pic.png', 'archive.zip'];
      for (final name in nonDocs) {
        final rec = FileRecord(
          fileId: name,
          name: name,
          metadataMessageId: 1,
          sizeMb: 5.0,
          mimeType: 'application/octet-stream',
          uploadedAt: DateTime.now(),
          chunkCount: 1,
          sha256Hash: 'abc',
        );
        expect(DocumentViewerCacheService.isDocumentRecord(rec), isFalse);
      }
    });
  });

  group('DocumentViewerCacheService Eviction', () {
    FileRecord record(String id) => FileRecord(
          fileId: id,
          name: '$id.pdf',
          metadataMessageId: 1,
          sizeMb: 0.2,
          mimeType: 'application/pdf',
          uploadedAt: DateTime.now(),
          chunkCount: 1,
          sha256Hash: 'hash_$id',
        );

    test('evict deletes cached document file from disk', () async {
      final service = DocumentViewerCacheService.instance;
      final file = record('evict_cached_doc');
      final target = await service.getCacheTargetFile(file);
      await target.writeAsBytes([1, 2, 3], flush: true);
      expect(target.existsSync(), isTrue);

      await service.evict(file.fileId);

      expect(target.existsSync(), isFalse);
    });

    test('evict during in-flight download prevents disk re-cache', () async {
      final downloadService = _GatedDownloadService();
      ServiceLocator.instance.setDownloadServiceForTesting(downloadService);
      final service = DocumentViewerCacheService.instance;
      final file = record('evict_inflight_doc');

      final future = service.getOrDownloadFile(file);
      for (var i = 0; i < 20 && downloadService.started.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(downloadService.started, contains(file.fileId));

      await service.evict(file.fileId);
      downloadService.gate.complete(Uint8List.fromList([4, 5, 6]));
      expect(await future, isNull);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      final target = await service.getCacheTargetFile(file);
      expect(target.existsSync(), isFalse);
    });

    test('getCacheTargetFile sanitizes traversal and Windows reserved ids',
        () async {
      final service = DocumentViewerCacheService.instance;
      final traversal = FileRecord(
        fileId: '..',
        name: 'eviltxt.pdf',
        metadataMessageId: 2,
        sizeMb: 0.1,
        mimeType: 'application/pdf',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash',
      );

      final traversalTarget = await service.getCacheTargetFile(traversal);
      expect(traversalTarget.parent.path, endsWith('document_cache'));
      expect(traversalTarget.uri.pathSegments.last, equals('unknown.pdf'));
      await traversalTarget.writeAsBytes([1, 2], flush: true);
      await service.evict('..');
      expect(traversalTarget.existsSync(), isFalse);

      final reserved = FileRecord(
        fileId: 'CON',
        name: 'note.txt',
        metadataMessageId: 3,
        sizeMb: 0.1,
        mimeType: 'text/plain',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash',
      );
      final reservedTarget = await service.getCacheTargetFile(reserved);
      expect(reservedTarget.uri.pathSegments.last, equals('file_CON.txt'));
    });

    test('downloading a document larger than cache limit keeps it for viewing',
        () async {
      SharedPreferences.setMockInitialValues({'app_cache_limit_mb': 1});
      addTearDown(() => SharedPreferences.setMockInitialValues({}));
      final largeBytes = Uint8List(1536 * 1024);
      ServiceLocator.instance.setInitializedForTesting(false);
      ServiceLocator.instance.setDownloadServiceForTesting(
        _BytesDownloadService(largeBytes),
      );
      final service = DocumentViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'over_limit_document',
        name: 'large.pdf',
        metadataMessageId: 5,
        sizeMb: 1.5,
        mimeType: 'application/pdf',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash_large_doc',
      );

      final cached = await service.getOrDownloadFile(file);

      expect(cached, isNotNull);
      expect(
        cached!.existsSync(),
        isTrue,
        reason: 'the active document must not be evicted before display',
      );
      expect(cached.lengthSync(), equals(largeBytes.length));
    });

    test('failed document cache promotion cleans up its staging file',
        () async {
      ServiceLocator.instance.setInitializedForTesting(false);
      ServiceLocator.instance.setDownloadServiceForTesting(
        _BytesDownloadService(Uint8List.fromList([7, 8, 9])),
      );
      final service = DocumentViewerCacheService.instance;
      final file = FileRecord(
        fileId: 'blocked_document_target',
        name: 'blocked.pdf',
        metadataMessageId: 4,
        sizeMb: 0.1,
        mimeType: 'application/pdf',
        uploadedAt: DateTime.now(),
        chunkCount: 1,
        sha256Hash: 'hash_blocked',
      );
      final target = await service.getCacheTargetFile(file);
      await Directory(target.path).create(recursive: true);

      final cached = await service.getOrDownloadFile(file);

      expect(cached, isNull);
      final stagingLeftovers = target.parent
          .listSync()
          .whereType<File>()
          .where((entry) => entry.path.contains('.tmp'))
          .toList();
      expect(
        stagingLeftovers,
        isEmpty,
        reason: 'failed cache writes must not leave .tmp staging files',
      );
    });
  });
}

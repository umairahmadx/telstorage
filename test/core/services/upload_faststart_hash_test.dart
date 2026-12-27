/*
 * File: upload_faststart_hash_test.dart
 * Description: Regression test verifying FastStart-projected uploads store the uploaded payload hash so downloads pass integrity checks.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/download_service.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_rate_limiter.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/core/services/upload_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import 'package:telstorage/core/utils/raw_stream_chunker.dart';

class _FakeHiveService extends Fake implements HiveService {
  final List<FileRecord> saved = [];

  @override
  List<FileRecord> get allFiles => saved;

  @override
  Future<void> saveFile(FileRecord file) async => saved.add(file);
}

class _FakeMetadataService extends Fake implements MetadataService {}

class _RecordingTelegram extends Fake implements TelegramService {
  final Map<String, Uint8List> byFileId = {};
  int _nextId = 1;

  @override
  Future<Map<String, dynamic>> uploadBytesWithFileId(
    Uint8List bytes,
    String filename, {
    void Function(int sent, int total)? onSendProgress,
  }) async {
    final id = _nextId++;
    final fileId = 'file_$id';
    byFileId[fileId] = Uint8List.fromList(bytes);
    return {'message_id': id, 'file_id': fileId};
  }

  @override
  Future<Uint8List> downloadByFileId(
    String fileId, [
    RequestPriority priority = RequestPriority.normal,
  ]) async {
    final bytes = byFileId[fileId];
    if (bytes == null) throw StateError('Missing file $fileId');
    return bytes;
  }
}

Uint8List _createBox(String type, Uint8List payload) {
  final size = 8 + payload.length;
  final bytes = Uint8List(size);
  final data = ByteData.sublistView(bytes);
  data.setUint32(0, size);
  bytes[4] = type.codeUnitAt(0);
  bytes[5] = type.codeUnitAt(1);
  bytes[6] = type.codeUnitAt(2);
  bytes[7] = type.codeUnitAt(3);
  bytes.setRange(8, size, payload);
  return bytes;
}

Uint8List _createMoovWithStco(List<int> offsets) {
  final payload = Uint8List(8 + offsets.length * 4);
  final data = ByteData.sublistView(payload);
  data.setUint32(4, offsets.length);
  for (var i = 0; i < offsets.length; i++) {
    data.setUint32(8 + i * 4, offsets[i]);
  }
  final stco = _createBox('stco', payload);
  final stbl = _createBox('stbl', stco);
  final minf = _createBox('minf', stbl);
  final mdia = _createBox('mdia', minf);
  final trak = _createBox('trak', mdia);
  return _createBox('moov', trak);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('faststart_upload_');
    Connectivity.mockConnectionStatus = true;
    ServiceLocator.instance.setInitializedForTesting(false);
    NotificationService.setMockInitialized(true);
    TransferQueueService.instance.clearAll();
  });

  tearDown(() async {
    TransferQueueService.instance.clearAll();
    Connectivity.mockConnectionStatus = null;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('FastStart upload stores payload hash that passes download verification',
      () async {
    final ftyp = _createBox('ftyp', Uint8List.fromList([1, 2, 3, 4]));
    final moov = _createMoovWithStco([ftyp.length + 8]);
    const mdatPayloadSize = (19 * 1024 * 1024) + 4096;
    const mdatSize = 8 + mdatPayloadSize;
    final file = File('${tempDir.path}/clip.mp4');
    final raf = await file.open(mode: FileMode.write);
    try {
      await raf.writeFrom(ftyp);
      final header = Uint8List(8);
      ByteData.sublistView(header).setUint32(0, mdatSize);
      header[4] = 'm'.codeUnitAt(0);
      header[5] = 'd'.codeUnitAt(0);
      header[6] = 'a'.codeUnitAt(0);
      header[7] = 't'.codeUnitAt(0);
      await raf.writeFrom(header);
      await raf.writeFrom(Uint8List(mdatPayloadSize));
      await raf.writeFrom(moov);
    } finally {
      await raf.close();
    }
    final sourceHash = (await RawStreamChunker.hashFile(file.path)).sha256;
    final telegram = _RecordingTelegram();
    final uploadService = UploadService(
      telegram,
      _FakeMetadataService(),
      _FakeHiveService(),
    );

    final result = await uploadService.uploadFile(
      null,
      'clip.mp4',
      null,
      (_, __) {},
      filePath: file.path,
      fileLength: await file.length(),
      skipGlobalMetadataUpdate: true,
      suppressCompletionNotification: true,
      taskId: 'faststart_task',
      precomputedHash: sourceHash,
      precomputedThumbnailBytes: Uint8List.fromList([1, 2, 3]),
      thumbnailExtension: 'jpg',
    );

    expect(result, isA<Success<Map<String, dynamic>>>());
    final meta = (result as Success<Map<String, dynamic>>).data;
    expect(meta['chunk_count'], equals(2));
    expect(meta['sha256'], isNot(equals(sourceHash)));

    final chunks = meta['chunks'] as List;
    final assembled = BytesBuilder(copy: false);
    for (final raw in chunks) {
      final chunk = Map<String, dynamic>.from(raw as Map);
      final uploaded = telegram.byFileId[chunk['file_id'] as String]!;
      assembled.add(uploaded);
    }
    final uploadedBytes = assembled.takeBytes();
    final payloadHash = sha256.convert(uploadedBytes).toString();
    expect(meta['sha256'], equals(payloadHash));

    final record = FileRecord.fromMap(meta);
    final downloaded =
        await DownloadService(telegram).downloadFile(record, (_, __) {});
    expect(downloaded, equals(uploadedBytes));
  });
}

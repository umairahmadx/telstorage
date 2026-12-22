/*
 * File: web_share_upload_source.dart
 * Description: File-backed and in-memory upload sources for storage.to share transfers.
 */

import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Abstraction over a file-backed or byte-backed upload payload.
abstract class WebShareUploadSource {
  /// Total payload length in bytes.
  Future<int> length();

  /// Uploads the whole payload as a single PUT request.
  Future<void> uploadSingle(
    Dio dio, {
    required String uploadUrl,
    required String mimeType,
    required int fileSize,
    required Duration timeout,
    required void Function(double pct) onProgress,
  });

  /// Reads [length] bytes starting at [start] for multipart uploads.
  Future<Uint8List> readRange(int start, int length);

  /// Releases any open file handles.
  Future<void> dispose();
}

/// Upload source streaming directly from a local file without whole-file buffering.
class FileWebShareUploadSource implements WebShareUploadSource {
  /// Local file to stream from.
  final File file;

  /// Lazily opened reader reused across multipart chunks.
  RandomAccessFile? _raf;

  /// Constructs a file-backed upload source.
  FileWebShareUploadSource(this.file);

  /// Opens and memoizes the file reader.
  Future<RandomAccessFile> _reader() async =>
      _raf ??= await file.open(mode: FileMode.read);

  @override
  Future<int> length() => file.length();

  @override
  Future<void> uploadSingle(
    Dio dio, {
    required String uploadUrl,
    required String mimeType,
    required int fileSize,
    required Duration timeout,
    required void Function(double pct) onProgress,
  }) async {
    await dio.put(
      uploadUrl,
      data: file.openRead(),
      options: Options(
        sendTimeout: timeout,
        receiveTimeout: timeout,
        headers: {
          Headers.contentLengthHeader: fileSize,
          Headers.contentTypeHeader: mimeType,
        },
      ),
      onSendProgress: (sent, total) {
        onProgress(total > 0 ? sent / total : 0.0);
      },
    );
  }

  @override
  Future<Uint8List> readRange(int start, int length) async {
    final raf = await _reader();
    await raf.setPosition(start);
    return raf.read(length);
  }

  @override
  Future<void> dispose() async {
    await _raf?.close();
    _raf = null;
  }
}

/// Upload source backed by in-memory bytes (used on web and for generated archives).
class BytesWebShareUploadSource implements WebShareUploadSource {
  /// In-memory payload bytes.
  final Uint8List bytes;

  /// Constructs a byte-backed upload source.
  BytesWebShareUploadSource(this.bytes);

  @override
  Future<int> length() async => bytes.length;

  @override
  Future<void> uploadSingle(
    Dio dio, {
    required String uploadUrl,
    required String mimeType,
    required int fileSize,
    required Duration timeout,
    required void Function(double pct) onProgress,
  }) async {
    await dio.put(
      uploadUrl,
      data: bytes,
      options: Options(
        sendTimeout: timeout,
        receiveTimeout: timeout,
        headers: {
          Headers.contentLengthHeader: fileSize,
          Headers.contentTypeHeader: mimeType,
        },
      ),
      onSendProgress: (sent, total) {
        onProgress(total > 0 ? sent / total : 0.0);
      },
    );
  }

  @override
  Future<Uint8List> readRange(int start, int length) async {
    final safeStart = start.clamp(0, bytes.length);
    final end = (safeStart + length).clamp(0, bytes.length);
    return Uint8List.sublistView(bytes, safeStart, end);
  }

  @override
  Future<void> dispose() async {}
}

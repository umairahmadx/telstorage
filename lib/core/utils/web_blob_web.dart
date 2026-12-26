/*
 * File: web_blob_web.dart
 * Description: Browser implementation creating and revoking object URLs for in-memory payloads.
 */

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Creates a blob object URL for [bytes] tagged with [mimeType].
String? createBlobUrl(Uint8List bytes, String mimeType) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  return web.URL.createObjectURL(blob);
}

/// Revokes a previously created blob object URL.
void revokeBlobUrl(String url) {
  try {
    web.URL.revokeObjectURL(url);
  } catch (_) {}
}

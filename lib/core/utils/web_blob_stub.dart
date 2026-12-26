/*
 * File: web_blob_stub.dart
 * Description: Native stub for browser blob URL helpers.
 */

import 'dart:typed_data';

/// Returns null because blob URLs only exist in browsers.
String? createBlobUrl(Uint8List bytes, String mimeType) => null;

/// No-op outside browsers.
void revokeBlobUrl(String url) {}

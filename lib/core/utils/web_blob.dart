/*
 * File: web_blob.dart
 * Description: Conditional export for browser blob URL helpers used by subtitles and downloads.
 */

export 'web_blob_stub.dart' if (dart.library.js_interop) 'web_blob_web.dart';

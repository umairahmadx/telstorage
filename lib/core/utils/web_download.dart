/*
 * File: web_download.dart
 * Description: Browser download helper creating an anchor with the download attribute for in-memory bytes.
 */

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Delay before releasing a download's object URL so slower browsers can
/// finish opening the blob stream before it is revoked.
const Duration webDownloadUrlRevokeDelay = Duration(seconds: 1);

/// Triggers a browser download for [bytes] with the given [filename].
void triggerWebDownload(Uint8List bytes, String filename) {
  final blob = web.Blob([bytes.toJS].toJS);
  final url = web.URL.createObjectURL(blob);

  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = filename
    ..style.display = 'none';

  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  Timer(webDownloadUrlRevokeDelay, () {
    try {
      web.URL.revokeObjectURL(url);
    } catch (_) {}
  });
}

/*
 * File: viewer_cache_staging.dart
 * Description: Atomic staging-file writes and cleanup for image and document viewer disk caches.
 */

import 'dart:io';

int _stagingSequence = 0;

/// Atomically writes [bytes] to [target] via a unique sibling staging file.
///
/// Returns `false` when [isCurrent] becomes false before or after promotion
/// (for example, an eviction happened mid-download). Any staging file is
/// removed on success, cancellation, or failure.
Future<bool> writeViewerCacheTarget(
  File target,
  List<int> bytes, {
  required bool Function() isCurrent,
}) async {
  final staging = File(
    '${target.path}.tmp_${DateTime.now().microsecondsSinceEpoch}_'
    '${_stagingSequence++}',
  );
  try {
    await staging.writeAsBytes(bytes, flush: true);
    if (!isCurrent()) return false;
    if (target.existsSync()) {
      try {
        await target.delete();
      } catch (_) {}
    }
    await staging.rename(target.path);
    if (!isCurrent()) {
      try {
        if (target.existsSync()) await target.delete();
      } catch (_) {}
      return false;
    }
    return true;
  } finally {
    try {
      if (staging.existsSync()) await staging.delete();
    } catch (_) {}
  }
}

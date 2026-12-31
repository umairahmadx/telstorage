/*
 * File: temp_export_cleanup.dart
 * Description: Best-effort pruning of stale QR-code export temp files left in the system temporary directory.
 */

import 'dart:io';
import 'package:path/path.dart' as p;

/// Deletes QR-code export PNGs older than [maxAge] from [tempDir].
///
/// Only files named `telstorage_qr_*.png` are touched; unrelated temp entries
/// are left alone. Missing directories and per-file delete failures are ignored.
Future<void> pruneStaleQrExports(
  Directory tempDir, {
  Duration maxAge = const Duration(hours: 1),
  DateTime? now,
}) async {
  try {
    if (!tempDir.existsSync()) return;
    final cutoff = (now ?? DateTime.now()).subtract(maxAge);
    for (final entity in tempDir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.startsWith('telstorage_qr_') || !name.endsWith('.png')) {
        continue;
      }
      try {
        if (entity.lastModifiedSync().isBefore(cutoff)) {
          await entity.delete();
        }
      } catch (_) {}
    }
  } catch (_) {}
}

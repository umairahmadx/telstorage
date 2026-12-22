/*
 * File: native_save_helper.dart
 * Description: Platform-specific native file saving with path sanitization, atomic overwrites, collision resolution, scoped storage, and fallback mechanisms.
 */
// Native save helper — Android, iOS, Desktop.
// Imported conditionally — not compiled on web.

import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';
import '../models/download_conflict_policy.dart';
import 'app_logger.dart';
import 'file_category_helper.dart';

export '../models/download_conflict_policy.dart';

/// Result from a native save operation.
class NativeSaveResult {
  final String? savedPath;
  final String message;
  final bool success;
  const NativeSaveResult(
      {this.savedPath, required this.message, required this.success});
}

const _windowsReservedList =
    'CON,PRN,AUX,NUL,COM1,COM2,COM3,COM4,COM5,COM6,COM7,COM8,COM9,'
    'LPT1,LPT2,LPT3,LPT4,LPT5,LPT6,LPT7,LPT8,LPT9';
final _windowsReservedNames = _windowsReservedList.split(',');

/// Prefixes names that would collide with Windows reserved device names.
String _guardWindowsReservedName(String value) {
  final stem = value.split('.').first.trim().toUpperCase();
  return _windowsReservedNames.contains(stem) ? 'file_$value' : value;
}

/// Resolves a safe, normalized subpath guaranteed not to escape the root TelStorage folder.
String resolveSafeSubpath(String? subpath, String filename) {
  if (subpath == null || subpath.trim().isEmpty) {
    return getSubfolderForExtension(filename);
  }

  final segments = subpath
      .split(RegExp(r'[\\/]'))
      .map((s) => s.trim())
      .map((s) => s
          .replaceAll('..', '')
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .replaceAll(RegExp(r'_+'), '_'))
      .map((s) {
        var str = s;
        while (
            str.startsWith('_') || str.startsWith('.') || str.startsWith(' ')) {
          str = str.substring(1).trim();
        }
        while (str.endsWith('_') || str.endsWith('.') || str.endsWith(' ')) {
          str = str.substring(0, str.length - 1).trim();
        }
        return _guardWindowsReservedName(str);
      })
      .where((s) => s.isNotEmpty && s != '.' && s != '..')
      .toList();

  if (segments.isEmpty) return getSubfolderForExtension(filename);

  return segments.join('/');
}

/// Sanitizes filename to remove forbidden OS characters and directory separators.
String resolveSafeFilename(String filename) {
  var clean = filename
      .trim()
      .replaceAll('..', '')
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'_\.'), '.');

  while (
      clean.startsWith('_') || clean.startsWith(' ') || clean.startsWith('.')) {
    clean = clean.substring(1).trim();
  }
  while (clean.endsWith('_') || clean.endsWith(' ') || clean.endsWith('.')) {
    clean = clean.substring(0, clean.length - 1).trim();
  }

  clean = _guardWindowsReservedName(clean);
  return clean.isEmpty ? 'unnamed_file' : clean;
}

/// Tests if a directory can be written to by creating and deleting a probe file.
Future<bool> _isDirWritable(Directory dir) async {
  try {
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final probe = File(p.join(
        dir.path, '.write_test_${DateTime.now().microsecondsSinceEpoch}'));
    await probe.writeAsString('test', flush: true);
    if (probe.existsSync()) await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}

/// Resolves the destination directory on the device.
Future<Directory> resolveTargetDirectory({String? subpath}) async {
  final cleanSubpath =
      subpath != null && subpath.isNotEmpty ? subpath : 'other';
  if (Platform.isAndroid) {
    try {
      final dlPath = await _androidDownloadsPath();
      final dir = Directory(p.join(dlPath, 'TelStorage', cleanSubpath));
      if (await _isDirWritable(dir)) return dir;
    } catch (_) {}

    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final extDir = Directory(p.join(ext.path, 'TelStorage', cleanSubpath));
        if (await _isDirWritable(extDir)) return extDir;
      }
    } catch (_) {}

    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'TelStorage', cleanSubpath));
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  } else if (Platform.isIOS) {
    final dir = await getApplicationDocumentsDirectory();
    final targetDir = Directory(p.join(dir.path, 'TelStorage', cleanSubpath));
    if (!targetDir.existsSync()) await targetDir.create(recursive: true);
    return targetDir;
  } else {
    Directory dir;
    try {
      dir = (await getDownloadsDirectory()) ??
          (await getApplicationDocumentsDirectory());
    } catch (_) {
      dir = Directory.systemTemp;
    }
    final targetDir = Directory(p.join(dir.path, 'TelStorage', cleanSubpath));
    if (!targetDir.existsSync()) await targetDir.create(recursive: true);
    return targetDir;
  }
}

/// Resolves canonical target file path on disk.
Future<String> resolveTargetFilePath(String filename, {String? subpath}) async {
  final safeFilename = resolveSafeFilename(filename);
  final safeSubpath = resolveSafeSubpath(subpath, safeFilename);
  final targetDir = await resolveTargetDirectory(subpath: safeSubpath);
  return p.join(targetDir.path, safeFilename);
}

/// Checks if a file with the given name physically exists at destination.
Future<bool> doesTargetFileExist(String filename, {String? subpath}) async {
  try {
    final targetPath = await resolveTargetFilePath(filename, subpath: subpath);
    return File(targetPath).existsSync();
  } catch (_) {
    return false;
  }
}

/// Resolves a non-colliding filename (e.g. `file (1).png`, `file (2).png`).
/// Bounded to [maxAttempts] iterations, falling back to timestamp suffix.
Future<String> resolveNonCollidingFilename(
  String filename, {
  String? subpath,
  int maxAttempts = 100,
}) async {
  final safeFilename = resolveSafeFilename(filename);
  final safeSubpath = resolveSafeSubpath(subpath, safeFilename);

  if (!(await doesTargetFileExist(safeFilename, subpath: safeSubpath))) {
    return safeFilename;
  }

  final ext = p.extension(safeFilename);
  final nameWithoutExt = p.basenameWithoutExtension(safeFilename);

  for (var i = 1; i <= maxAttempts; i++) {
    final candidate = '$nameWithoutExt ($i)$ext';
    if (!(await doesTargetFileExist(candidate, subpath: safeSubpath))) {
      return candidate;
    }
  }

  return '${nameWithoutExt}_${DateTime.now().millisecondsSinceEpoch}$ext';
}

/// Sweeps and deletes orphaned temporary staging files in the destination tree.
Future<void> cleanStaleTempFiles({String? subpath}) async {
  try {
    final dir = await resolveTargetDirectory(subpath: subpath);
    final root = subpath == null ? dir.parent : dir;
    if (!root.existsSync()) return;
    final cutoff = DateTime.now().subtract(const Duration(minutes: 5));
    final entries = root.listSync(
      recursive: subpath == null,
      followLinks: false,
    );
    for (final entry in entries) {
      if (entry is! File) continue;
      final name = p.basename(entry.path);
      if (!name.startsWith('.') || !name.contains('.tmp_')) continue;
      if (entry.lastModifiedSync().isAfter(cutoff)) continue;
      try {
        await entry.delete();
      } catch (_) {}
    }
  } catch (_) {}
}

/// Writes [bytes] to [targetFile] via temporary staging file and atomic rename.
Future<void> _writeWithAtomicRename(File targetFile, Uint8List bytes) async {
  final parentDir = targetFile.parent;
  if (!parentDir.existsSync()) {
    await parentDir.create(recursive: true);
  }

  final baseName = p.basename(targetFile.path);
  final randSuffix = const Uuid().v4().substring(0, 8);
  final tempFile = File(
      '${parentDir.path}/.$baseName.tmp_${DateTime.now().microsecondsSinceEpoch}_$randSuffix');

  try {
    await tempFile.writeAsBytes(bytes, flush: true);
    final writtenLen = await tempFile.length();
    if (writtenLen != bytes.length) {
      throw Exception(
          'Staged file length mismatch: expected ${bytes.length} bytes, wrote $writtenLen');
    }

    if (targetFile.existsSync()) {
      try {
        await targetFile.delete();
      } catch (_) {}
    }

    try {
      await tempFile.rename(targetFile.path);
    } catch (_) {
      // Fallback if cross-device / partition atomic rename fails
      await tempFile.copy(targetFile.path);
      try {
        if (tempFile.existsSync()) await tempFile.delete();
      } catch (_) {}
    }
  } catch (e) {
    if (tempFile.existsSync()) {
      try {
        await tempFile.delete();
      } catch (_) {}
    }
    rethrow;
  }
}

/// Creates a temporary hidden staging file in the target directory for streaming downloads.
Future<File> createStagedTempFile(String filename, {String? subpath}) async {
  final safeFilename = resolveSafeFilename(filename);
  final safeSubpath = resolveSafeSubpath(subpath, safeFilename);
  Directory targetDir;
  try {
    targetDir = await resolveTargetDirectory(subpath: safeSubpath);
  } catch (_) {
    targetDir = Directory.systemTemp;
  }
  if (!targetDir.existsSync()) {
    try {
      await targetDir.create(recursive: true);
    } catch (_) {
      targetDir = Directory.systemTemp;
    }
  }
  final randSuffix = const Uuid().v4().substring(0, 8);
  return File(p.join(
    targetDir.path,
    '.$safeFilename.tmp_${DateTime.now().microsecondsSinceEpoch}_$randSuffix',
  ));
}

/// Atomically finalizes a streamed [tempFile] into destination [filename] adhering to [policy].
Future<NativeSaveResult> finalizeStagedFile(
  File tempFile,
  String filename, {
  String? subpath,
  DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
}) async {
  try {
    if (!tempFile.existsSync()) {
      return const NativeSaveResult(
          success: false, message: 'Temporary staging file not found.');
    }
    var safeFilename = resolveSafeFilename(filename);
    final safeSubpath = resolveSafeSubpath(subpath, safeFilename);

    if (policy == DownloadConflictPolicy.keepBoth) {
      safeFilename =
          await resolveNonCollidingFilename(safeFilename, subpath: safeSubpath);
    } else if (policy == DownloadConflictPolicy.skip) {
      if (await doesTargetFileExist(safeFilename, subpath: safeSubpath)) {
        try {
          await tempFile.delete();
        } catch (_) {}
        final existingPath =
            await resolveTargetFilePath(safeFilename, subpath: safeSubpath);
        return NativeSaveResult(
          success: true,
          savedPath: existingPath,
          message: 'File already exists (skipped download).',
        );
      }
    }

    final targetPath =
        await resolveTargetFilePath(safeFilename, subpath: safeSubpath);
    final targetFile = File(targetPath);

    if (targetFile.existsSync()) {
      try {
        await targetFile.delete();
      } catch (_) {}
    }

    try {
      await tempFile.rename(targetFile.path);
    } catch (_) {
      await tempFile.copy(targetFile.path);
      try {
        if (tempFile.existsSync()) await tempFile.delete();
      } catch (_) {}
    }

    AppLogger.i('Streamed file finalized: ${targetFile.path}',
        tag: 'SaveHelper');
    final isPublic = targetFile.path.contains('/Download');
    return NativeSaveResult(
      success: true,
      savedPath: targetFile.path,
      message: isPublic
          ? '✅ Saved to Downloads: TelStorage/$safeSubpath/$safeFilename'
          : '✅ Saved to: TelStorage/$safeSubpath/$safeFilename',
    );
  } catch (e) {
    if (tempFile.existsSync()) {
      try {
        await tempFile.delete();
      } catch (_) {}
    }
    return NativeSaveResult(success: false, message: '❌ Save failed: $e');
  }
}

/// Save [bytes] as [filename] to the platform's public Downloads/Files location.
/// Optionally preserves a nested [subpath] directory structure safely.
Future<NativeSaveResult> saveNative(
  Uint8List bytes,
  String filename, {
  String? subpath,
  DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
}) async {
  var safeFilename = resolveSafeFilename(filename);
  final safeSubpath = resolveSafeSubpath(subpath, safeFilename);

  if (policy == DownloadConflictPolicy.keepBoth) {
    safeFilename =
        await resolveNonCollidingFilename(safeFilename, subpath: safeSubpath);
  } else if (policy == DownloadConflictPolicy.skip) {
    if (await doesTargetFileExist(safeFilename, subpath: safeSubpath)) {
      final existingPath =
          await resolveTargetFilePath(safeFilename, subpath: safeSubpath);
      return NativeSaveResult(
        success: true,
        savedPath: existingPath,
        message: 'File already exists (skipped download).',
      );
    }
  }

  if (Platform.isAndroid) {
    return _saveAndroid(bytes, safeFilename,
        subpath: safeSubpath, policy: policy);
  } else if (Platform.isIOS) {
    return _saveIos(bytes, safeFilename, subpath: safeSubpath, policy: policy);
  } else {
    return _saveDesktop(bytes, safeFilename,
        subpath: safeSubpath, policy: policy);
  }
}

// ── Android ──────────────────────────────────────────────────────────────────

Future<NativeSaveResult> _saveAndroid(
  Uint8List bytes,
  String filename, {
  required String subpath,
  required DownloadConflictPolicy policy,
}) async {
  try {
    try {
      final manageStatus = await Permission.manageExternalStorage.status;
      if (!manageStatus.isGranted) {
        await Permission.storage.request();
      }
    } catch (_) {}

    final targetDir = await resolveTargetDirectory(subpath: subpath);
    final file = File(p.join(targetDir.path, filename));
    await _writeWithAtomicRename(file, bytes);
    AppLogger.i('Android: saved to ${file.path}', tag: 'SaveHelper');

    final isPublic = file.path.contains('/Download');
    return NativeSaveResult(
      success: true,
      savedPath: file.path,
      message: isPublic
          ? '✅ Saved to Downloads: TelStorage/$subpath/$filename'
          : '✅ Saved to app storage: TelStorage/$subpath/$filename',
    );
  } catch (e) {
    return NativeSaveResult(success: false, message: '❌ Save failed: $e');
  }
}

// ── iOS ───────────────────────────────────────────────────────────────────────

Future<NativeSaveResult> _saveIos(
  Uint8List bytes,
  String filename, {
  required String subpath,
  required DownloadConflictPolicy policy,
}) async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    final targetDir = Directory(p.join(dir.path, 'TelStorage', subpath));
    final file = File(p.join(targetDir.path, filename));
    await _writeWithAtomicRename(file, bytes);
    AppLogger.i('iOS: saved to ${file.path}', tag: 'SaveHelper');

    return NativeSaveResult(
      success: true,
      savedPath: file.path,
      message: '✅ Saved to Files: TelStorage/$subpath/$filename',
    );
  } catch (e) {
    return NativeSaveResult(success: false, message: '❌ Save failed: $e');
  }
}

// ── Desktop ───────────────────────────────────────────────────────────────────

Future<NativeSaveResult> _saveDesktop(
  Uint8List bytes,
  String filename, {
  required String subpath,
  required DownloadConflictPolicy policy,
}) async {
  try {
    Directory dir;
    try {
      dir = (await getDownloadsDirectory()) ??
          (await getApplicationDocumentsDirectory());
    } catch (_) {
      dir = Directory.systemTemp;
    }

    final targetDir = Directory(p.join(dir.path, 'TelStorage', subpath));
    final file = File(p.join(targetDir.path, filename));
    await _writeWithAtomicRename(file, bytes);
    return NativeSaveResult(
      success: true,
      savedPath: file.path,
      message: '✅ Saved to TelStorage/$subpath',
    );
  } catch (e) {
    return NativeSaveResult(success: false, message: '❌ Save failed: $e');
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

Future<String> _androidDownloadsPath() async {
  try {
    final ext = await getExternalStorageDirectory();
    if (ext != null) {
      final root = ext.path.split('Android').first;
      final dlPath = '${root}Download';
      await Directory(dlPath).create(recursive: true);
      return dlPath;
    }
  } catch (_) {}
  return '/storage/emulated/0/Download';
}

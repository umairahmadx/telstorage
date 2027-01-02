/*
 * File: file_id_sanitizer.dart
 * Description: Shared sanitizer converting opaque file identifiers into safe local cache path segments.
 */

const _windowsReservedNames = {
  'CON',
  'PRN',
  'AUX',
  'NUL',
  'COM1',
  'COM2',
  'COM3',
  'COM4',
  'COM5',
  'COM6',
  'COM7',
  'COM8',
  'COM9',
  'LPT1',
  'LPT2',
  'LPT3',
  'LPT4',
  'LPT5',
  'LPT6',
  'LPT7',
  'LPT8',
  'LPT9',
};

/// Normalizes a file identifier into a safe cache filename base across platforms.
String sanitizeFileIdForStorage(String fileId) {
  var clean = fileId
      .trim()
      .replaceAll('..', '')
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
      .replaceAll(RegExp(r'_+'), '_');

  while (
      clean.startsWith('_') || clean.startsWith('.') || clean.startsWith(' ')) {
    clean = clean.substring(1).trim();
  }
  while (clean.endsWith('_') || clean.endsWith('.') || clean.endsWith(' ')) {
    clean = clean.substring(0, clean.length - 1).trim();
  }

  if (clean.isEmpty) return 'unknown';

  final stem = clean.split('.').first.trim().toUpperCase();
  if (_windowsReservedNames.contains(stem)) {
    clean = 'file_$clean';
  }
  return clean;
}

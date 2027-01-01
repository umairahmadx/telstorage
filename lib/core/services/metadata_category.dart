/*
 * File: metadata_category.dart
 * Description: Shared helper mapping MIME types to AppMetadata category keys.
 */

/// Returns the metadata category key for [mimeType].
String metadataCategoryForMimeType(String mimeType) {
  final mime = mimeType.toLowerCase();
  if (mime.startsWith('image/')) return 'images';
  if (mime.startsWith('video/')) return 'videos';
  if (mime.startsWith('audio/')) return 'audio';
  final isDoc = mime == 'application/pdf' ||
      mime.startsWith('text/') ||
      const [
        'document',
        'word',
        'excel',
        'sheet',
        'presentation',
        'powerpoint',
        'rtf',
        'opendocument',
        'epub',
      ].any(mime.contains);
  if (isDoc) return 'documents';
  final isArchive =
      const ['zip', 'compressed', 'tar', 'rar', '7z'].any(mime.contains);
  return isArchive ? 'archives' : 'others';
}

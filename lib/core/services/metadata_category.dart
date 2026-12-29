/*
 * File: metadata_category.dart
 * Description: Shared helper mapping MIME types to AppMetadata category keys.
 */

/// Returns the metadata category key for [mimeType].
String metadataCategoryForMimeType(String mimeType) {
  if (mimeType.startsWith('image/')) return 'images';
  if (mimeType.startsWith('video/')) return 'videos';
  if (mimeType.startsWith('audio/')) return 'audio';
  final isDoc = mimeType == 'application/pdf' ||
      const ['document', 'text', 'sheet', 'presentation']
          .any(mimeType.contains);
  if (isDoc) return 'documents';
  final isArchive =
      const ['zip', 'compressed', 'tar', 'rar', '7z'].any(mimeType.contains);
  return isArchive ? 'archives' : 'others';
}

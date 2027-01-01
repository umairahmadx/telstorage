/*
 * File: file_category_helper.dart
 * Description: Shared extension sets and download-folder category resolution for TelStorage files.
 */

import 'package:path/path.dart' as p;

import 'app_mime_helper.dart';

/// Video extensions routed to the video download folder and category filter.
const Set<String> videoFileExtensions = {
  'mp4',
  'mkv',
  'mov',
  'avi',
  'webm',
  'flv',
  'wmv',
  'm4v',
  '3gp',
  'ts',
  'mpeg',
  'mpg',
};

/// Archive extensions routed to the zip download folder and category filter.
const Set<String> archiveFileExtensions = {
  'zip',
  'rar',
  '7z',
  'tar',
  'gz',
  'bz2',
  'xz',
  'iso',
  'tgz',
  '001',
};

/// Audio extensions routed to the audio download folder and category filter.
const Set<String> audioFileExtensions = {
  'mp3',
  'wav',
  'flac',
  'm4a',
  'ogg',
  'oga',
  'opus',
  'aac',
  'wma',
  'aiff',
  'alac',
};

/// Concrete MIME types for supported audio extensions.
const Map<String, String> audioMimeTypes = {
  'mp3': 'audio/mpeg',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'm4a': 'audio/mp4',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/ogg',
  'aac': 'audio/mp4',
  'wma': 'audio/x-ms-wma',
  'aiff': 'audio/aiff',
  'alac': 'audio/mp4',
};

/// Concrete MIME types for supported video extensions.
const Map<String, String> videoMimeTypes = {
  'mp4': 'video/mp4',
  'mkv': 'video/x-matroska',
  'mov': 'video/quicktime',
  'avi': 'video/x-msvideo',
  'webm': 'video/webm',
  'flv': 'video/x-flv',
  'wmv': 'video/x-ms-wmv',
  'm4v': 'video/mp4',
  '3gp': 'video/3gpp',
  'ts': 'video/mp2t',
  'mpeg': 'video/mpeg',
  'mpg': 'video/mpeg',
};

/// Resolves a concrete audio/video MIME type from [filename], or null.
String? mediaMimeTypeForFilename(String filename) {
  final ext = p.extension(filename).toLowerCase().replaceFirst('.', '');
  return audioMimeTypes[ext] ?? videoMimeTypes[ext];
}

/// Document extensions routed to the documents download folder and category filter.
const Set<String> documentFileExtensions = {
  'pdf',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'ppt',
  'pptx',
  'txt',
  'csv',
  'epub',
  'rtf',
  'odt',
  'ods',
  'odp',
  'md',
};

/// Determines the TelStorage subfolder category name based on file extension.
String getSubfolderForExtension(String filename) {
  if (AppMimeHelper.isImageExtension(filename)) return 'photo';
  final ext = p.extension(filename).toLowerCase().replaceFirst('.', '');
  if (videoFileExtensions.contains(ext)) return 'video';
  if (archiveFileExtensions.contains(ext)) return 'zip';
  if (audioFileExtensions.contains(ext)) return 'audio';
  if (documentFileExtensions.contains(ext)) return 'documents';
  return 'others';
}

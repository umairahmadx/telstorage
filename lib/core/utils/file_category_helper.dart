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

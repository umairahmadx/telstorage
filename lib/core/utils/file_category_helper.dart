/*
 * File: file_category_helper.dart
 * Description: Component and logic definition for file_category_helper.dart in TelStorage.
 */

import 'package:path/path.dart' as p;

import 'app_mime_helper.dart';

/// Determines the TelStorage subfolder category name based on file extension.
String getSubfolderForExtension(String filename) {
  if (AppMimeHelper.isImageExtension(filename)) return 'photo';
  final ext = p.extension(filename).toLowerCase().replaceFirst('.', '');
  switch (ext) {
    // Videos
    case 'mp4':
    case 'mkv':
    case 'mov':
    case 'avi':
    case 'webm':
    case 'flv':
    case 'm4v':
    case '3gp':
      return 'video';

    // Zips / Archives
    case 'zip':
    case 'rar':
    case '7z':
    case 'tar':
    case 'gz':
    case 'bz2':
    case 'xz':
      return 'zip';

    // Audios / Music
    case 'mp3':
    case 'wav':
    case 'flac':
    case 'm4a':
    case 'ogg':
    case 'oga':
    case 'opus':
    case 'aac':
      return 'audio';

    // Documents
    case 'pdf':
    case 'doc':
    case 'docx':
    case 'xls':
    case 'xlsx':
    case 'ppt':
    case 'pptx':
    case 'txt':
    case 'csv':
    case 'epub':
      return 'documents';

    default:
      return 'others';
  }
}

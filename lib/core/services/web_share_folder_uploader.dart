/*
 * File: web_share_folder_uploader.dart
 * Description: Packages a folder as ZIP (disk streamed on native, in memory on web) and uploads it to storage.to.
 */

import 'dart:io';

import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/download_service_contract.dart';
import 'package:telstorage/core/services/folder_traversal_service.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_zip_export.dart';
import 'package:telstorage/core/services/zip_archive_service.dart';

/// Packages and uploads a folder as a ZIP archive using the platform-appropriate staging path.
Future<Map<String, dynamic>> uploadFolderShare({
  required FolderRecord folder,
  required List<FolderFileItem> items,
  required DownloadServiceContract downloadService,
  required WebShareApiClient apiClient,
  required String transferId,
  required String filename,
  required String visitorToken,
  void Function(double progress, String stage)? onProgress,
}) async {
  if (WebZipExport.isWeb) {
    final bytes = await WebZipExport.buildZipBytes(
      items: items,
      downloadService: downloadService,
      transferId: transferId,
      onProgress: (p, stage) => onProgress?.call(p * 0.40, stage),
    );
    onProgress?.call(0.40, 'Uploading ZIP…');
    return apiClient.uploadToStorageTo(
      bytes: bytes,
      transferId: transferId,
      filename: filename,
      mimeType: 'application/zip',
      visitorToken: visitorToken,
      onProgress: (pct) => onProgress?.call(
        0.40 + pct * 0.55,
        'Uploading… ${(pct * 100).toInt()}%',
      ),
    );
  }

  File? stagedZip;
  try {
    stagedZip = await ZipArchiveService.packageFolderToTempZip(
      folder: folder,
      items: items,
      downloadService: downloadService,
      transferId: transferId,
      onProgress: (p, stage) => onProgress?.call(p * 0.40, stage),
    );
    if (stagedZip == null) throw Exception('ZIP archive creation failed');
    onProgress?.call(0.40, 'Uploading ZIP…');
    return await apiClient.uploadFileToStorageTo(
      file: stagedZip,
      transferId: transferId,
      filename: filename,
      mimeType: 'application/zip',
      visitorToken: visitorToken,
      onProgress: (pct) => onProgress?.call(
        0.40 + pct * 0.55,
        'Uploading… ${(pct * 100).toInt()}%',
      ),
    );
  } finally {
    if (stagedZip != null && stagedZip.parent.existsSync()) {
      try {
        await stagedZip.parent.delete(recursive: true);
      } catch (_) {}
    }
  }
}

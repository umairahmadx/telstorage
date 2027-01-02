/*
 * File: web_share_settings_service.dart
 * Description: Service for managing public share security settings, expiration, vanity slugs, and deletion on storage.to.
 */

import 'package:hive_flutter/hive_flutter.dart';
import '../models/web_share_job.dart';
import 'web_share_api_client.dart';

/// Saves [job] only while its key still exists in [box], so in-flight share
/// progress or settings updates cannot resurrect a deleted share record.
Future<void> saveWebShareJobIfPresent(Box box, WebShareJob job) async {
  if (!box.containsKey(job.fileId)) return;
  await box.put(job.fileId, job.toMap());
}

/// Applies [update] to the latest stored job only while it still exists.
Future<void> updateWebShareJobIfPresent(
  Box box,
  String fileId,
  WebShareJob Function(WebShareJob job) update,
) async {
  final existingMap = box.get(fileId);
  if (existingMap == null) return;
  final latest = WebShareJob.fromMap(Map<dynamic, dynamic>.from(existingMap));
  await box.put(fileId, update(latest).toMap());
}

/// Helper service for managing remote parameters and metadata for storage.to share links.
class WebShareSettingsService {
  final WebShareApiClient _apiClient;
  final Box _box;
  final DateTime Function() _now;

  WebShareSettingsService({
    required WebShareApiClient apiClient,
    required Box box,
    DateTime Function()? now,
  })  : _apiClient = apiClient,
        _box = box,
        _now = now ?? DateTime.now;

  /// Revokes and deletes a public share from storage.to and clears local Hive record.
  Future<void> deleteShare(String fileId) async {
    final existingMap = _box.get(fileId);
    if (existingMap == null) return;
    final job = WebShareJob.fromMap(Map<dynamic, dynamic>.from(existingMap));

    if (job.storageToId != null && job.ownerToken != null) {
      await _apiClient.deleteShareRemote(job.storageToId!, job.ownerToken!);
    }
    await _box.delete(fileId);
  }

  /// Sets or updates password protection on storage.to share link.
  Future<void> setPassword(String fileId, String password) async {
    final existingMap = _box.get(fileId);
    if (existingMap == null) return;
    final job = WebShareJob.fromMap(Map<dynamic, dynamic>.from(existingMap));

    if (job.storageToId == null || job.ownerToken == null) return;

    final success = await _apiClient.setPasswordRemote(
        job.storageToId!, job.ownerToken!, password);
    if (success) {
      await updateWebShareJobIfPresent(
          _box, fileId, (latest) => latest.copyWith(password: password));
    } else {
      throw Exception('Failed password update');
    }
  }

  /// Sets or updates expiration duration in days on storage.to share link.
  Future<void> setExpiry(String fileId, int days) async {
    final existingMap = _box.get(fileId);
    if (existingMap == null) return;
    final job = WebShareJob.fromMap(Map<dynamic, dynamic>.from(existingMap));

    if (job.storageToId == null || job.ownerToken == null) return;

    final success = await _apiClient.setExpiryRemote(
        job.storageToId!, job.ownerToken!, days);
    if (success) {
      final expiresAt = _now().add(Duration(days: days));
      await updateWebShareJobIfPresent(
        _box,
        fileId,
        (latest) => latest.copyWith(expiryDays: days, expiresAt: expiresAt),
      );
    } else {
      throw Exception('Failed expiry update');
    }
  }

  /// Sets maximum download quota limit on storage.to share link.
  Future<void> setMaxDownloads(String fileId, int? maxDownloads) async {
    final existingMap = _box.get(fileId);
    if (existingMap == null) return;
    final job = WebShareJob.fromMap(Map<dynamic, dynamic>.from(existingMap));

    if (job.storageToId == null || job.ownerToken == null) return;

    final success = await _apiClient.setMaxDownloadsRemote(
        job.storageToId!, job.ownerToken!, maxDownloads);
    if (success) {
      await updateWebShareJobIfPresent(
        _box,
        fileId,
        (latest) => latest.copyWith(
          maxDownloads: maxDownloads,
          clearMaxDownloads: maxDownloads == null,
        ),
      );
    } else {
      throw Exception('Failed download cap update');
    }
  }

  /// Assigns custom vanity alias slug to storage.to share link.
  Future<void> setVanitySlug(String fileId, String vanitySlug) async {
    final existingMap = _box.get(fileId);
    if (existingMap == null) return;
    final job = WebShareJob.fromMap(Map<dynamic, dynamic>.from(existingMap));

    if (job.storageToId == null || job.ownerToken == null) return;

    final formattedSlug =
        vanitySlug.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_\-]'), '-');
    final success = await _apiClient.setVanitySlugRemote(
        job.storageToId!, job.ownerToken!, formattedSlug);
    if (success) {
      final updatedUrl = 'https://storage.to/v/$formattedSlug';
      await updateWebShareJobIfPresent(
        _box,
        fileId,
        (latest) =>
            latest.copyWith(shareUrl: updatedUrl, vanitySlug: formattedSlug),
      );
    } else {
      throw Exception('Failed vanity slug update');
    }
  }
}

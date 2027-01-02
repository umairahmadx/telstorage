/*
 * File: web_share_expiry_update_test.dart
 * Description: Regression test ensuring updated share expiry anchors its deadline to the update time instead of stale completion time.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/web_share_api_client.dart';
import 'package:telstorage/core/services/web_share_settings_service.dart';

class _MemoryBox extends Fake implements Box<dynamic> {
  final Map<dynamic, dynamic> data;

  _MemoryBox(this.data);

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => data[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async {
    data[key] = value;
  }
}

class _RecordingApiClient extends Fake implements WebShareApiClient {
  int expiryCalls = 0;
  int? requestedDays;

  @override
  Future<bool> setExpiryRemote(
    String storageToId,
    String ownerToken,
    int days,
  ) async {
    expiryCalls++;
    requestedDays = days;
    return true;
  }
}

void main() {
  test('updated expiry is measured from update time on older completed share',
      () async {
    final now = DateTime(2026, 1, 10, 12);
    final job = WebShareJob(
      fileId: 'share-1',
      name: 'clip.mp4',
      mimeType: 'video/mp4',
      sizeMb: 2.0,
      status: 'completed',
      progress: 1.0,
      shareUrl: 'https://storage.to/v/abc',
      ownerToken: 'owner',
      storageToId: 'remote-1',
      addedAt: now.subtract(const Duration(days: 5)),
      completedAt: now.subtract(const Duration(days: 5)),
      expiryDays: 7,
    );
    final box = _MemoryBox({job.fileId: job.toMap()});
    final api = _RecordingApiClient();
    final service = WebShareSettingsService(
      apiClient: api,
      box: box,
      now: () => now,
    );

    await service.setExpiry(job.fileId, 1);

    final stored = WebShareJob.fromMap(
      Map<dynamic, dynamic>.from(box.data[job.fileId] as Map),
    );
    expect(api.expiryCalls, 1);
    expect(api.requestedDays, 1);
    expect(stored.completedAt, job.completedAt);
    expect(stored.expiresAt, now.add(const Duration(days: 1)));
    expect(stored.isExpiredAt(now), isFalse);
    expect(stored.isExpiredAt(now.add(const Duration(hours: 23))), isFalse);
    expect(stored.isExpiredAt(now.add(const Duration(hours: 25))), isTrue);
  });

  test('legacy records without expiresAt retain completion-based expiry', () {
    final now = DateTime(2026, 1, 10, 12);
    final legacy = WebShareJob(
      fileId: 'share-legacy',
      name: 'old.zip',
      mimeType: 'application/zip',
      sizeMb: 1.0,
      status: 'completed',
      completedAt: now.subtract(const Duration(days: 5)),
      expiryDays: 3,
      addedAt: now.subtract(const Duration(days: 5)),
    );

    expect(legacy.isExpiredAt(now), isTrue);
  });
}

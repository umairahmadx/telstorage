/*
 * File: backup_health_test.dart
 * Description: Unit tests for the per-source backup health aggregate and its
 * relative-time formatting.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/backup_health.dart';

BackupRule albumRule({
  String id = 'camera',
  String? albumFolderId = 'album-folder',
}) =>
    BackupRule(
      id: id,
      albumName: 'Camera',
      enabled: true,
      albumFolderId: albumFolderId,
      lastRunAt: DateTime(2026, 1, 1, 3),
      lastResult: 'completed',
      lastUploadedCount: 2,
      lastSkippedKnown: 3,
      lastSkippedBackfill: 1,
      lastSkippedUnreadable: 2,
      lastFailedUploads: 0,
    );

BackupLedgerEntry ledger(String assetId,
        {String? destFileId, String? folder}) =>
    BackupLedgerEntry(
      assetId: assetId,
      fingerprint: 'fp-$assetId',
      destFileId: destFileId ?? 'cloud-$assetId',
      destFolderId: folder ?? 'album-folder',
      uploadedAt: DateTime(2025, 12, 1),
    );

FileRecord file(String id, double sizeMb) => FileRecord(
      fileId: id,
      name: '$id.jpg',
      folderId: 'album-folder',
      metadataMessageId: 1,
      sizeMb: sizeMb,
      mimeType: 'image/jpeg',
      uploadedAt: DateTime(2025, 12, 1),
      chunkCount: 1,
      sha256Hash: 'h',
    );

void main() {
  group('backupHealthSummary', () {
    test('counts album-scoped ledger rows and sums their cloud sizes', () {
      final health = backupHealthSummary(
        rule: albumRule(),
        ledger: [
          ledger('a1', destFileId: 'cloud-a1'),
          ledger('a2', destFileId: 'cloud-a2'),
          // Belongs to another source folder — excluded.
          ledger('x1', destFileId: 'cloud-x1', folder: 'other-folder'),
        ],
        allFiles: [
          file('cloud-a1', 1.5),
          file('cloud-a2', 2.5),
          file('cloud-x1', 9),
        ],
      );

      expect(health.backedUpFiles, 2);
      expect(health.backedUpSizeMb, closeTo(4.0, 0.001));
    });

    test('directory rules scope rows by source path prefix', () {
      final rule = BackupRule(
        id: 'dir:/sdcard/Docs',
        albumName: 'Docs',
        kind: 'directory',
        sourcePath: '/sdcard/Docs',
        albumFolderId: 'docs-folder',
        lastResult: 'completed',
      );
      final health = backupHealthSummary(
        rule: rule,
        ledger: [
          ledger('/sdcard/Docs/a.pdf', destFileId: 'doc-a'),
          ledger('/sdcard/Docs/sub/b.pdf', destFileId: 'doc-b'),
          // Same-named file in another backed-up tree.
          ledger('/sdcard/Other/a.pdf', destFileId: 'other-a'),
        ],
        allFiles: [file('doc-a', 1), file('doc-b', 2), file('other-a', 5)],
      );

      expect(health.backedUpFiles, 2);
      expect(health.backedUpSizeMb, closeTo(3.0, 0.001));
    });

    test('directory rules match Windows paths and boundary prefixes', () {
      final rule = BackupRule(
        id: 'dir:C:/Users/Me/Docs',
        albumName: 'Docs',
        kind: 'directory',
        sourcePath: r'C:\Users\Me\Docs\',
        albumFolderId: 'docs-folder',
        lastResult: 'completed',
      );
      final health = backupHealthSummary(
        rule: rule,
        ledger: [
          ledger(r'C:\Users\Me\Docs\a.pdf', destFileId: 'doc-a'),
          ledger('C:/Users/Me/Docs/sub/b.pdf', destFileId: 'doc-b'),
          ledger('C:/Users/Me/Docs2/c.pdf', destFileId: 'other-c'),
          ledger('D:/Users/Me/Docs/d.pdf', destFileId: 'other-d'),
        ],
        allFiles: [
          file('doc-a', 1),
          file('doc-b', 2),
          file('other-c', 5),
          file('other-d', 5),
        ],
      );

      expect(health.backedUpFiles, 2);
      expect(health.backedUpSizeMb, closeTo(3.0, 0.001));
    });

    test('an unscoped album rule reports zero rather than guessing', () {
      final health = backupHealthSummary(
        rule: albumRule(albumFolderId: null),
        ledger: [ledger('a1', destFileId: 'cloud-a1')],
        allFiles: [file('cloud-a1', 1)],
      );

      expect(health.backedUpFiles, 0);
      expect(health.backedUpSizeMb, 0);
    });

    test('missing cloud records are counted but not sized', () {
      final health = backupHealthSummary(
        rule: albumRule(),
        ledger: [
          ledger('a1', destFileId: 'cloud-a1'),
          ledger('a2', destFileId: 'cloud-deleted'),
        ],
        allFiles: [file('cloud-a1', 2)],
      );

      expect(health.backedUpFiles, 2);
      expect(health.backedUpSizeMb, closeTo(2.0, 0.001));
    });

    test('carries the persisted run outcome and skip breakdown', () {
      final health = backupHealthSummary(
        rule: albumRule(),
        ledger: const [],
        allFiles: const [],
      );

      expect(health.lastRunAt, DateTime(2026, 1, 1, 3));
      expect(health.lastResult, 'completed');
      expect(health.lastUploadedCount, 2);
      expect(health.skippedKnown, 3);
      expect(health.skippedBackfill, 1);
      expect(health.skippedUnreadable, 2);
      expect(health.skippedTotal, 6);
      expect(health.hasIssues, isFalse);
    });

    test('failed, partial, and error results surface as issues', () {
      final failed = albumRule()..lastResult = 'failed';
      final partial = albumRule()..lastResult = 'partial';
      final error = albumRule()..lastResult = 'error';
      expect(
        backupHealthSummary(rule: failed, ledger: const [], allFiles: const [])
            .hasIssues,
        isTrue,
      );
      expect(
        backupHealthSummary(rule: partial, ledger: const [], allFiles: const [])
            .hasIssues,
        isTrue,
      );
      expect(
        backupHealthSummary(rule: error, ledger: const [], allFiles: const [])
            .hasIssues,
        isTrue,
      );
    });

    test('a never-run rule reports no run', () {
      final rule = BackupRule(id: 'camera', albumName: 'Camera');
      final health = backupHealthSummary(
        rule: rule,
        ledger: const [],
        allFiles: const [],
      );

      expect(health.hasRun, isFalse);
      expect(health.resultLabel, 'Never run');
    });
  });

  group('formatRelativeTime', () {
    final now = DateTime(2026, 1, 1, 12, 0);

    test('formats recent and older gaps', () {
      expect(formatRelativeTime(null, now), 'never');
      expect(
        formatRelativeTime(now.subtract(const Duration(seconds: 20)), now),
        'just now',
      );
      expect(
        formatRelativeTime(now.subtract(const Duration(minutes: 5)), now),
        '5 min ago',
      );
      expect(
        formatRelativeTime(now.subtract(const Duration(hours: 3)), now),
        '3 h ago',
      );
      expect(
        formatRelativeTime(now.subtract(const Duration(days: 4)), now),
        '4 d ago',
      );
    });

    test('future timestamps clamp to just now', () {
      expect(
        formatRelativeTime(now.add(const Duration(minutes: 5)), now),
        'just now',
      );
    });
  });
}

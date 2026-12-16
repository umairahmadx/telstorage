/*
 * File: backup_rule_test.dart
 * Description: Unit tests for BackupRule safe defaults and BackupLedgerEntry key shape.
 */

// ignore_for_file: implementation_imports

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/src/binary/binary_reader_impl.dart';
import 'package:hive/src/binary/binary_writer_impl.dart';
import 'package:hive/src/registry/type_registry_impl.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';

void main() {
  group('BackupRule', () {
    test('has safe v1 defaults', () {
      final rule = BackupRule(id: 'camera', albumName: 'Camera');

      expect(rule.enabled, isFalse);
      expect(rule.includePhotos, isTrue);
      expect(rule.includeVideos, isTrue);
      expect(rule.wifiOnly, isTrue);
      expect(rule.chargingOnly, isFalse);
      expect(rule.windowStartMinutes, 120);
      expect(rule.windowEndMinutes, 300);
      expect(rule.backfillDone, isFalse);
      expect(rule.backupFolderId, isNull);
      expect(rule.albumFolderId, isNull);
      expect(rule.retentionKeepLast, 0);
      expect(rule.lastRunAt, isNull);
    });

    test('run stat counters default to zero (append-only fields)', () {
      final rule = BackupRule(id: 'camera', albumName: 'Camera');

      expect(rule.lastSkippedKnown, 0);
      expect(rule.lastSkippedBackfill, 0);
      expect(rule.lastSkippedCloudAdopted, 0);
      expect(rule.lastSkippedOversized, 0);
      expect(rule.lastSkippedType, 0);
      expect(rule.lastSkippedUnreadable, 0);
      expect(rule.lastFailedUploads, 0);
    });

    BackupRule readLegacyRule(int fieldCount) {
      final writer = BinaryWriterImpl(TypeRegistryImpl.nullImpl);
      writer.writeByte(fieldCount);

      void field(int index, Object? value) {
        writer.writeByte(index);
        writer.write(value);
      }

      field(0, 'camera');
      field(1, 'Camera');
      field(2, true);
      field(3, true);
      field(4, true);
      field(5, true);
      field(6, false);
      field(7, 120);
      field(8, 300);
      field(9, true);
      field(10, null);
      field(11, null);
      field(12, 0);
      field(13, null);
      field(14, null);
      field(15, 0);
      field(16, null);
      if (fieldCount >= 20) {
        field(17, 'album');
        field(18, null);
        field(19, true);
      }

      final reader = BinaryReaderImpl(
        writer.toBytes(),
        TypeRegistryImpl.nullImpl,
      );
      return BackupRuleAdapter().read(reader);
    }

    test('deserializes pre-dashboard legacy rows with zero run counters', () {
      for (final fieldCount in [17, 20]) {
        final rule = readLegacyRule(fieldCount);

        expect(rule.id, 'camera');
        expect(rule.lastSkippedKnown, 0);
        expect(rule.lastSkippedBackfill, 0);
        expect(rule.lastSkippedCloudAdopted, 0);
        expect(rule.lastSkippedOversized, 0);
        expect(rule.lastSkippedType, 0);
        expect(rule.lastSkippedUnreadable, 0);
        expect(rule.lastFailedUploads, 0);
      }
    });

    test('window check handles normal and midnight-spanning windows', () {
      final rule = BackupRule(id: 'camera', albumName: 'Camera');

      expect(rule.isInWindow(DateTime(2026, 1, 1, 3, 0)), isTrue);
      expect(rule.isInWindow(DateTime(2026, 1, 1, 12, 0)), isFalse);

      final overnight = BackupRule(
        id: 'camera',
        albumName: 'Camera',
        windowStartMinutes: 1380,
        windowEndMinutes: 120,
      );
      expect(overnight.isInWindow(DateTime(2026, 1, 1, 23, 30)), isTrue);
      expect(overnight.isInWindow(DateTime(2026, 1, 1, 1, 0)), isTrue);
      expect(overnight.isInWindow(DateTime(2026, 1, 1, 12, 0)), isFalse);
    });
  });

  group('BackupLedgerEntry', () {
    test('builds fingerprint from asset identity without reading files', () {
      final fingerprint = BackupLedgerEntry.fingerprintFor(
        modifiedMs: 1700000000000,
        sizeBytes: 2048,
      );

      expect(fingerprint, isNotEmpty);
      // Edits change the fingerprint (A3)...
      expect(
        BackupLedgerEntry.fingerprintFor(
          modifiedMs: 1700000000001,
          sizeBytes: 2048,
        ),
        isNot(fingerprint),
      );
      // ...but a MediaStore id change does not (B1).
      expect(
        BackupLedgerEntry.fingerprintFor(
          modifiedMs: 1700000000000,
          sizeBytes: 2048,
        ),
        fingerprint,
      );
    });
  });
}

/*
 * File: auto_backup_tree_adoption_test.dart
 * Description: Regression tests ensuring directory backup adoption matches exact tree-relative paths.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';

BackupRule _directoryRule() => BackupRule(
      id: 'docs',
      albumName: 'Docs',
      enabled: true,
      backfillDone: true,
      kind: 'directory',
      sourcePath: '/storage/docs',
    );

BackupAsset _asset({
  required String id,
  required String title,
  String? relativePath,
  int sizeBytes = 100,
}) =>
    BackupAsset(
      assetId: id,
      title: title,
      relativePath: relativePath,
      modifiedMs: 1749000000000,
      sizeBytes: sizeBytes,
      isVideo: false,
    );

void main() {
  test('directory rule does not adopt a nested file from a root-name match',
      () {
    final nested = _asset(
      id: 'nested-id',
      title: 'a.txt',
      relativePath: 'nested/',
    );
    final plan = planRun(
      rule: _directoryRule(),
      assets: [nested],
      ledgerByAssetId: {},
      ledgerByPath: {},
      cloudFilesByName: {
        'a.txt': const CloudFileRef(fileId: 'root-copy', sizeBytes: 100),
      },
    );

    expect(plan.skippedCloudAdopted, 0);
    expect(plan.adoptions, isEmpty);
    expect(plan.uploads, hasLength(1));
    expect(plan.uploads.single.asset.assetId, 'nested-id');
  });

  test('directory rule still adopts a matching root-level file', () {
    final rootFile = _asset(id: 'root-id', title: 'a.txt');
    final plan = planRun(
      rule: _directoryRule(),
      assets: [rootFile],
      ledgerByAssetId: {},
      ledgerByPath: {},
      cloudFilesByName: {
        'a.txt': const CloudFileRef(fileId: 'root-copy', sizeBytes: 100),
      },
    );

    expect(plan.uploads, isEmpty);
    expect(plan.skippedCloudAdopted, 1);
    expect(plan.adoptions.single.destFileId, 'root-copy');
  });
}

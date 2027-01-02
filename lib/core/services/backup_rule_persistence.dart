/*
 * File: backup_rule_persistence.dart
 * Description: Guarded persistence for BackupRule records so in-flight backup
 * runs cannot resurrect a source that was removed from Hive.
 */

import 'package:hive/hive.dart';
import '../models/backup_rule.dart';

/// Saves [rule] only while its key still exists in its backing box.
///
/// [HiveObject.save] re-puts the object even after its record was deleted,
/// which would recreate a backup source removed during an active run.
Future<void> saveBackupRuleIfPresent(BackupRule rule) async {
  final box = rule.box;
  if (box == null || !box.containsKey(rule.id)) return;
  await box.put(rule.id, rule);
}

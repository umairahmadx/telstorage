/*
 * File: backup_sources_view_model_status_test.dart
 * Description: Regression tests for backup source status precedence so stale
 * last-run results never mask blocking eligibility reasons.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/viewmodel/backup_sources_view_model.dart';

BackupRule _rule({
  bool chargingOnly = false,
  int windowStartMinutes = 0,
  int windowEndMinutes = 1440,
  String? lastResult,
  int lastUploadedCount = 0,
}) {
  return BackupRule(
    id: 'rule',
    albumName: 'Camera',
    enabled: true,
    chargingOnly: chargingOnly,
    windowStartMinutes: windowStartMinutes,
    windowEndMinutes: windowEndMinutes,
    lastResult: lastResult,
    lastUploadedCount: lastUploadedCount,
  );
}

BackupStatusProbes _grantAllProbes({bool charging = true}) =>
    BackupStatusProbes(
      permissionChecker: () async => true,
      connectionChecker: () async => true,
      unmeteredChecker: () async => true,
      chargingChecker: () async => charging,
    );

class _ViewModelWithRules extends BackupSourcesViewModel {
  _ViewModelWithRules({
    required this.ruleList,
    super.probes,
  });

  final List<BackupRule> ruleList;

  @override
  List<BackupRule> get sources => ruleList;

  @override
  bool get isRunInProgress => false;
}

void main() {
  group('BackupSourcesViewModel.statusFor', () {
    test('reports charging block before a completed last run', () async {
      final viewModel = BackupSourcesViewModel(
        probes: BackupStatusProbes(
          permissionChecker: () async => true,
          connectionChecker: () async => true,
          unmeteredChecker: () async => true,
          chargingChecker: () async => false,
        ),
      );
      addTearDown(viewModel.dispose);

      final status = await viewModel.statusFor(
        _rule(
          chargingOnly: true,
          lastResult: 'completed',
          lastUploadedCount: 3,
        ),
      );

      expect(status, 'Waiting for charger');
    });

    test('reports outside-window block before a completed last run', () async {
      final viewModel = BackupSourcesViewModel(
        probes: BackupStatusProbes(
          permissionChecker: () async => true,
          connectionChecker: () async => true,
          unmeteredChecker: () async => true,
          chargingChecker: () async => true,
        ),
      );
      addTearDown(viewModel.dispose);

      final status = await viewModel.statusFor(
        _rule(
          windowStartMinutes: 0,
          windowEndMinutes: 0,
          lastResult: 'completed',
          lastUploadedCount: 2,
        ),
      );

      expect(status, 'Pending — will run when eligible');
    });

    test('keeps a failed last run ahead of outside-window block', () async {
      final viewModel = BackupSourcesViewModel(
        probes: BackupStatusProbes(
          permissionChecker: () async => true,
          connectionChecker: () async => true,
          unmeteredChecker: () async => true,
          chargingChecker: () async => true,
        ),
      );
      addTearDown(viewModel.dispose);

      final status = await viewModel.statusFor(
        _rule(
          windowStartMinutes: 0,
          windowEndMinutes: 0,
          lastResult: 'failed',
        ),
      );

      expect(status, 'Last run failed');
    });

    test('keeps permission precedence over missing connectivity', () async {
      final viewModel = BackupSourcesViewModel(
        probes: BackupStatusProbes(
          permissionChecker: () async => false,
          connectionChecker: () async => false,
          unmeteredChecker: () async => false,
          chargingChecker: () async => false,
        ),
      );
      addTearDown(viewModel.dispose);

      final status = await viewModel.statusFor(
        _rule(lastResult: 'completed', lastUploadedCount: 1),
      );

      expect(status, 'Permission needed');
    });

    test('shows completed last run when the source is eligible', () async {
      final viewModel = BackupSourcesViewModel(
        probes: BackupStatusProbes(
          permissionChecker: () async => true,
          connectionChecker: () async => true,
          unmeteredChecker: () async => true,
          chargingChecker: () async => true,
        ),
      );
      addTearDown(viewModel.dispose);

      final status = await viewModel.statusFor(
        _rule(lastResult: 'completed', lastUploadedCount: 3),
      );

      expect(status, 'Last run: 3 item(s) backed up');
    });

    test('surfaces partial last run instead of Ready when eligible', () async {
      final viewModel = BackupSourcesViewModel(
        probes: BackupStatusProbes(
          permissionChecker: () async => true,
          connectionChecker: () async => true,
          unmeteredChecker: () async => true,
          chargingChecker: () async => true,
        ),
      );
      addTearDown(viewModel.dispose);

      final status = await viewModel.statusFor(
        _rule(lastResult: 'partial', lastUploadedCount: 2),
      );

      expect(status, 'Last run: completed with errors');
    });
  });

  group('BackupSourcesViewModel.aggregateStatus', () {
    test('surfaces a partial last run instead of Ready', () async {
      final viewModel = _ViewModelWithRules(
        ruleList: [_rule(lastResult: 'partial', lastUploadedCount: 2)],
        probes: _grantAllProbes(),
      );
      addTearDown(viewModel.dispose);

      expect(
        await viewModel.aggregateStatus(),
        equals('Last run: completed with errors'),
      );
    });
  });
}

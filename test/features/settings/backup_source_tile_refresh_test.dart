/*
 * File: backup_source_tile_refresh_test.dart
 * Description: Regression test ensuring backup source status refreshes when
 * live eligibility probes change (charger, network, or backup window).
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/viewmodel/backup_sources_view_model.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/widgets/backup_source_tile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('BackupSourceTile refreshes status when refreshToken changes',
      (tester) async {
    var charging = false;
    final viewModel = BackupSourcesViewModel(
      probes: BackupStatusProbes(
        permissionChecker: () async => true,
        connectionChecker: () async => true,
        unmeteredChecker: () async => true,
        chargingChecker: () async => charging,
      ),
    );
    addTearDown(viewModel.dispose);

    final rule = BackupRule(
      id: 'camera',
      albumName: 'Camera',
      enabled: true,
      chargingOnly: true,
      windowStartMinutes: 0,
      windowEndMinutes: 1440,
    );

    Widget buildTile(int refreshToken) => MaterialApp(
          theme: ThemeData.dark().copyWith(
            extensions: const [AppTheme.darkColorsExtension],
          ),
          home: Scaffold(
            body: BackupSourceTile(
              rule: rule,
              viewModel: viewModel,
              expanded: false,
              onToggleExpanded: () {},
              onEnabledChanged: (_) {},
              onRemove: () {},
              onMutate: (_) async {},
              refreshToken: refreshToken,
            ),
          ),
        );

    await tester.pumpWidget(buildTile(0));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(find.text('Waiting for charger'), findsOneWidget);

    charging = true;
    await tester.pumpWidget(buildTile(1));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(find.text('Ready'), findsOneWidget);
  });
}

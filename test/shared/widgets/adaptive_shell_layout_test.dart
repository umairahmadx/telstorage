/*
 * File: adaptive_shell_layout_test.dart
 * Description: Widget tests verifying primary screens hide the mobile hamburger menu button on wide desktop viewports.
 */

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/downloads_screen.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/viewmodel/downloads_view_model.dart';
import 'package:telstorage/features/home/presentation/screens/home/home_screen.dart';
import 'package:telstorage/features/home/presentation/screens/home/viewmodel/home_view_model.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/settings_screen.dart';

class _FakeHomeCubit extends Cubit<HomeState> implements HomeCubit {
  _FakeHomeCubit()
      : super(const HomeState(
          userName: 'Umair',
          storageUsedMb: 2048,
          totalFiles: 12,
          totalShares: 2,
          totalDownloads: 5,
        ));

  @override
  Future<void> initialize() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTransferCubit extends Cubit<TransferState> implements TransferCubit {
  _FakeTransferCubit() : super(TransferState(isInitialized: true));

  @override
  Future<void> initialize() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  void setViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('HomeScreen hides hamburger menu button on desktop (1280x800)',
      (tester) async {
    setViewport(tester, const Size(1280, 800));
    final homeCubit = _FakeHomeCubit();
    addTearDown(homeCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: BlocProvider<HomeCubit>.value(
          value: homeCubit,
          child: const HomeScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byIcon(Icons.menu_rounded), findsNothing);
  });

  testWidgets(
      'DownloadsScreen hides hamburger menu button on desktop (1280x800)',
      (tester) async {
    setViewport(tester, const Size(1280, 800));
    final transferCubit = _FakeTransferCubit();
    addTearDown(transferCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: BlocProvider<TransferCubit>.value(
          value: transferCubit,
          child: const DownloadsScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.menu_rounded), findsNothing);
  });

  testWidgets(
      'SettingsScreen hides hamburger menu button on desktop (1280x800)',
      (tester) async {
    setViewport(tester, const Size(1280, 800));
    final homeCubit = _FakeHomeCubit();
    addTearDown(homeCubit.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: BlocProvider<HomeCubit>.value(
          value: homeCubit,
          child: const SettingsScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.menu_rounded), findsNothing);
  });
}

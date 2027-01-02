/*
 * File: downloads_delete_failure_test.dart
 * Description: Regression test ensuring failed share-link deletion in Transfers reports the error instead of a success snackbar.
 */

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/downloads_screen.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/viewmodel/downloads_view_model.dart';

class _FakeTransferCubit extends Cubit<TransferState> implements TransferCubit {
  _FakeTransferCubit(super.initialState);

  int deleteShareCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  FileRecord? getFile(String fileId) => null;

  @override
  Future<bool> deleteShareJob(String fileId) async {
    deleteShareCalls++;
    emit(state.copyWith(errorMessage: 'offline delete failed'));
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('failed share-link deletion shows error instead of success',
      (tester) async {
    final job = WebShareJob(
      fileId: 'share_delete_fail',
      name: 'report.pdf',
      mimeType: 'application/pdf',
      sizeMb: 1.0,
      progress: 1.0,
      status: 'completed',
      shareUrl: 'https://storage.to/v/fail',
      ownerToken: 'owner',
      storageToId: 'remote-id',
      completedAt: DateTime(2026, 1, 1),
      addedAt: DateTime(2026, 1, 1),
    );
    final cubit = _FakeTransferCubit(TransferState(
      isInitialized: true,
      shareJobs: [job],
    ));
    addTearDown(cubit.close);

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark().copyWith(
        extensions: const [AppTheme.darkColorsExtension],
      ),
      home: BlocProvider<TransferCubit>.value(
        value: cubit,
        child: const DownloadsScreen(),
      ),
    ));
    await tester.pump();

    await tester.tap(find.text('Shared Links'));
    await tester.pumpAndSettle();
    expect(find.text('report.pdf'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete Link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete Link'));
    await tester.pumpAndSettle();

    expect(cubit.deleteShareCalls, equals(1));
    expect(find.text('Share link deleted and expired.'), findsNothing);
    expect(find.textContaining('offline delete failed'), findsOneWidget);
  });
}

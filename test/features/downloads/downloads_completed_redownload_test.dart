/*
 * File: downloads_completed_redownload_test.dart
 * Description: Verifies tapping a completed download without a local path restarts the download.
 */

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/models/download_job.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/downloads_screen.dart';
import 'package:telstorage/features/downloads/presentation/screens/downloads/viewmodel/downloads_view_model.dart';

class _FakeTransferCubit extends Cubit<TransferState> implements TransferCubit {
  _FakeTransferCubit(super.initialState, this.file);

  final FileRecord file;
  final List<String> redownloadedFileIds = [];

  @override
  Future<void> initialize() async {}

  @override
  FileRecord? getFile(String fileId) => fileId == file.fileId ? file : null;

  @override
  Future<void> enqueueDownload(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async {
    redownloadedFileIds.add(file.fileId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('tapping completed browser download re-enqueues the file',
      (tester) async {
    final file = FileRecord(
      fileId: 'web_done',
      name: 'clip.mp4',
      metadataMessageId: 1,
      metadataFileId: 'meta',
      sizeMb: 1.0,
      mimeType: 'video/mp4',
      uploadedAt: DateTime(2026, 1, 1),
      chunkCount: 1,
      sha256Hash: 'hash',
    );
    final job = DownloadJob(
      fileId: file.fileId,
      name: file.name,
      mimeType: file.mimeType,
      sizeMb: file.sizeMb,
      progress: 1.0,
      status: 'completed',
      addedAt: DateTime(2026, 1, 1),
      completedAt: DateTime(2026, 1, 1),
    );
    final cubit = _FakeTransferCubit(
      TransferState(isInitialized: true, downloadJobs: [job]),
      file,
    );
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

    await tester.tap(find.text('clip.mp4'));
    await tester.pump();

    expect(cubit.redownloadedFileIds, equals(['web_done']));
    expect(find.text('Starting download again…'), findsOneWidget);
  });
}

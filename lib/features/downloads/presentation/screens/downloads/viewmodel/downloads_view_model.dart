/*
 * File: downloads_view_model.dart
 * Description: Downloads and transfers ViewModel (Cubit) tracking active, completed, and shared file tasks.
 */

import 'dart:async';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive/hive.dart';
import '../../../../../../core/models/download_job.dart';
import '../../../../../../core/models/file_record.dart';
import '../../../../../../core/models/download_conflict_policy.dart';
import '../../../../../../core/models/transfer_task.dart';
import '../../../../../../core/models/web_share_job.dart';
import '../../../../../../core/services/service_locator.dart';
import '../../../../../storage/domain/usecases/generate_web_share_usecase.dart';

// ── States ────────────────────────────────────────────────────────────────────

/// State holding active transfer tasks, download jobs, shares, and upload histories.
class TransferState {
  /// Loading state indicator.
  final bool isLoading;

  /// Flag indicating if data has been fetched from storage queues.
  final bool isInitialized;

  /// List of historical/active download jobs.
  final List<DownloadJob> downloadJobs;

  /// List of uploaded file records.
  final List<FileRecord> uploadJobs;

  /// List of active web share jobs.
  final List<WebShareJob> shareJobs;

  /// Real-time active download and upload transfer tasks.
  final List<TransferTask> activeTasks;

  /// Error message, if an operation failed.
  final String? errorMessage;

  /// Constructs a TransferState instance.
  TransferState({
    this.isLoading = false,
    this.isInitialized = false,
    this.downloadJobs = const [],
    this.uploadJobs = const [],
    this.shareJobs = const [],
    this.activeTasks = const [],
    this.errorMessage,
  });

  /// Returns a copy of TransferState with updated fields.
  TransferState copyWith({
    bool? isLoading,
    bool? isInitialized,
    List<DownloadJob>? downloadJobs,
    List<FileRecord>? uploadJobs,
    List<WebShareJob>? shareJobs,
    List<TransferTask>? activeTasks,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return TransferState(
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
      downloadJobs: downloadJobs ?? this.downloadJobs,
      uploadJobs: uploadJobs ?? this.uploadJobs,
      shareJobs: shareJobs ?? this.shareJobs,
      activeTasks: activeTasks ?? this.activeTasks,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

// ── ViewModel (Cubit) ─────────────────────────────────────────────────────────

/// ViewModel managing file downloads, active transfers, and link shares.
class TransferCubit extends Cubit<TransferState> {
  /// Flag preventing duplicate listener subscriptions.
  bool _isSubscribed = false;

  /// Retained listenables so close() detaches the exact instances subscribed to.
  ValueListenable<Box<DownloadJob>>? _downloadsListenable;
  ValueListenable<Box>? _sharesListenable;
  ValueListenable<Box<FileRecord>>? _filesListenable;

  /// Emits state only while this cubit has not been closed.
  void _safeEmit(TransferState next) {
    if (!isClosed) emit(next);
  }

  /// Constructs TransferCubit with default state.
  TransferCubit() : super(TransferState());

  /// Initializes transfer subscriptions and loads initial records.
  Future<void> initialize() async {
    _safeEmit(state.copyWith(isLoading: true));
    try {
      if (!ServiceLocator.instance.isInitialized) {
        await ServiceLocator.instance.init();
      }

      _refreshAll();
      _initSubscriptions();

      _safeEmit(state.copyWith(isLoading: false, isInitialized: true));
    } catch (e) {
      _safeEmit(state.copyWith(isLoading: false, errorMessage: e.toString()));
    }
  }

  /// Sets up listeners to active transfer queues and databases.
  void _initSubscriptions() {
    if (_isSubscribed) return;
    _isSubscribed = true;
    ServiceLocator.instance.transferQueue.tasksNotifier
        .addListener(_onTasksChanged);
    _downloadsListenable = ServiceLocator.instance.downloadQueue.listenable;
    _sharesListenable = ServiceLocator.instance.webShareQueue.listenable;
    _filesListenable = ServiceLocator.instance.hive.filesListenable;
    _downloadsListenable!.addListener(_onDownloadsChanged);
    _sharesListenable!.addListener(_onSharesChanged);
    _filesListenable!.addListener(_onFilesChanged);
  }

  /// Listener for active transfer progress updates.
  void _onTasksChanged() {
    _safeEmit(state.copyWith(
        activeTasks: ServiceLocator.instance.transferQueue.activeTasks));
  }

  /// Listener for download queue job changes.
  void _onDownloadsChanged() {
    _safeEmit(state.copyWith(
        downloadJobs: ServiceLocator.instance.downloadQueue.allJobs));
  }

  /// Listener for web share queue job changes.
  void _onSharesChanged() {
    _safeEmit(state.copyWith(
        shareJobs: ServiceLocator.instance.webShareQueue.activeCompleteShares));
  }

  /// Listener for local files database updates.
  void _onFilesChanged() {
    _safeEmit(state.copyWith(
        uploadJobs: ServiceLocator.instance.hive.recentFiles(10)));
  }

  /// Refreshes all transfer state properties from their respective services.
  void _refreshAll() {
    _safeEmit(state.copyWith(
      activeTasks: ServiceLocator.instance.transferQueue.activeTasks,
      downloadJobs: ServiceLocator.instance.downloadQueue.allJobs,
      shareJobs: ServiceLocator.instance.webShareQueue.activeCompleteShares,
      uploadJobs: ServiceLocator.instance.hive.recentFiles(10),
    ));
  }

  /// Enqueues download for a specific file.
  Future<void> enqueueDownload(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async {
    final result = await ServiceLocator.instance.downloadFileUseCase(
      file,
      subpath: subpath,
      policy: policy,
    );
    result.fold(
      (_) {},
      (failure) => _safeEmit(state.copyWith(errorMessage: failure.message)),
    );
  }

  /// Enqueues web share link creation.
  Future<void> enqueueShare(FileRecord file,
      {String? password,
      int? expiryDays,
      String? vanitySlug,
      int? maxDownloads}) async {
    final result = await ServiceLocator.instance.generateWebShareUseCase(
      GenerateWebShareParams(
        file: file,
        password: password,
        expiryDays: expiryDays,
        vanitySlug: vanitySlug,
        maxDownloads: maxDownloads,
      ),
    );
    result.fold(
      (_) {},
      (failure) => _safeEmit(state.copyWith(errorMessage: failure.message)),
    );
  }

  /// Retrieves FileRecord by its file ID.
  FileRecord? getFile(String fileId) {
    return ServiceLocator.instance.storageRepository.getFile(fileId);
  }

  /// Retrieves WebShareJob by file ID.
  WebShareJob? getShareJob(String fileId) {
    return ServiceLocator.instance.storageRepository.getWebShareJob(fileId);
  }

  /// Deletes a web share by file ID and reports whether it succeeded.
  Future<bool> deleteShareJob(String fileId) async {
    try {
      await ServiceLocator.instance.webShareQueue.deleteShare(fileId);
      return true;
    } catch (e) {
      _safeEmit(state.copyWith(errorMessage: e.toString()));
      return false;
    }
  }

  /// Deletes downloaded file on device storage and clears queue record.
  Future<bool> deleteDownloadedFile(String fileId) async {
    try {
      await ServiceLocator.instance.downloadQueue.deleteJobAndLocalFile(fileId);
      return true;
    } catch (e) {
      _safeEmit(state.copyWith(errorMessage: e.toString()));
      return false;
    }
  }

  /// Clears all completed download records from local queue.
  Future<bool> clearCompletedDownloads() async {
    try {
      await ServiceLocator.instance.downloadQueue.clearCompleted();
      return true;
    } catch (e) {
      _safeEmit(state.copyWith(errorMessage: e.toString()));
      return false;
    }
  }

  @override
  Future<void> close() {
    if (_isSubscribed) {
      ServiceLocator.instance.transferQueue.tasksNotifier
          .removeListener(_onTasksChanged);
      _downloadsListenable?.removeListener(_onDownloadsChanged);
      _sharesListenable?.removeListener(_onSharesChanged);
      _filesListenable?.removeListener(_onFilesChanged);
      _downloadsListenable = null;
      _sharesListenable = null;
      _filesListenable = null;
      _isSubscribed = false;
    }
    return super.close();
  }
}

/// Type alias aligning TransferCubit with MVVM nomenclature.
typedef DownloadsViewModel = TransferCubit;

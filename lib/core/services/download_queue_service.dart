/*
 * File: download_queue_service.dart
 * Description: Manages concurrent downloads (max 3), queue lifecycle, pause/resume, and Hive state persistence across app restarts.
 */
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../models/download_job.dart';
import '../models/file_record.dart';
import '../utils/app_logger.dart';
import '../utils/connectivity.dart';
import 'download_service.dart';
import 'notification_service.dart';
import 'transfer_concurrency_coordinator.dart';
import 'transfer_queue_service.dart';
import 'service_locator.dart';
import '../models/transfer_task.dart';
import '../utils/local_file_stub.dart'
    if (dart.library.io) '../utils/local_file_native.dart';
import '../utils/native_save_stub.dart'
    if (dart.library.io) '../utils/native_save_helper.dart';

/// Manages concurrent downloads (max 3), queue, and state persistence using Hive.
class DownloadQueueService {
  final DownloadService _downloadService;
  final String _boxName;
  final Future<bool> Function(String path) _deleteLocalFile;
  final Future<bool> Function() _connectionCheck;
  DownloadQueueService(this._downloadService, this._boxName,
      {Future<bool> Function(String path)? deleteLocalFile,
      Future<bool> Function()? connectionCheck})
      : _deleteLocalFile = deleteLocalFile ?? deleteLocalFileIfExists,
        _connectionCheck = connectionCheck ?? Connectivity.hasConnection;
  Box<DownloadJob> get _box => Hive.box<DownloadJob>(_boxName);
  final Map<String, bool> _activeCancellationTokens = {};
  final Map<String, bool> _activePauseTokens = {};
  final Map<String, DownloadConflictPolicy> _inFlightPolicies = {};
  final Set<String> _runningFileIds = {};
  static const _activeStatuses = {'queued', 'downloading', 'paused'};

  /// ValueNotifier / ValueListenable to expose the list of jobs
  ValueListenable<Box<DownloadJob>> get listenable => _box.listenable();
  List<DownloadJob> get allJobs =>
      _box.values.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));
  List<DownloadJob> get activeJobs =>
      _box.values.where((j) => _activeStatuses.contains(j.status)).toList();
  List<DownloadJob> get completedJobs =>
      _box.values.where((j) => j.status == 'completed').toList();

  /// Returns the local path if file has been completed and exists on disk, otherwise null.
  String? getCompletedPath(String fileId) {
    final job = _box.get(fileId);
    if (job == null || !job.isComplete || job.localPath == null) return null;
    return checkLocalFileExists(job.localPath!) ? job.localPath : null;
  }

  /// Check if a file is already downloaded and exists locally.
  bool isFileDownloaded(String fileId) => getCompletedPath(fileId) != null;

  /// Returns transient conflict policy configured for an in-flight fileId.
  DownloadConflictPolicy getConflictPolicy(String fileId) =>
      _inFlightPolicies[fileId] ?? DownloadConflictPolicy.overwrite;

  /// Checks whether a file with the given record already exists in download history or on disk.
  bool _completedJobMatches(DownloadJob job, String? subpath) {
    if (!kIsWeb && job.subpath != subpath) return false;
    final path = job.localPath;
    return kIsWeb || path == null || checkLocalFileExists(path);
  }

  Future<bool> checkFileConflict(FileRecord file, {String? subpath}) async {
    final job = _box.get(file.fileId);
    if (job != null && job.isComplete && _completedJobMatches(job, subpath)) {
      return true;
    }
    return !kIsWeb && await doesTargetFileExist(file.name, subpath: subpath);
  }

  /// Clears all completed download job records.
  Future<void> clearCompleted() async {
    await _box.deleteAll(completedJobs.map((job) => job.fileId));
  }

  /// Check if a download is cancelled
  bool isCancelled(String fileId) => _activeCancellationTokens[fileId] == true;
  bool _isCancelled(String fileId) =>
      isCancelled(fileId) || TransferQueueService.instance.isCancelled(fileId);

  /// Check if a download is paused
  bool isPaused(String fileId) =>
      _activePauseTokens[fileId] == true ||
      TransferQueueService.instance.isPaused(fileId);

  /// Add a new download job or resume an existing failed/cancelled one
  Future<void> enqueueDownload(
    FileRecord file, {
    String? subpath,
    DownloadConflictPolicy policy = DownloadConflictPolicy.overwrite,
  }) async {
    _inFlightPolicies[file.fileId] = policy;
    final existingJob = _box.get(file.fileId);
    if (existingJob != null) {
      if (existingJob.status == 'queued' ||
          existingJob.status == 'downloading') {
        return;
      }
      if (existingJob.isComplete) {
        if (policy == DownloadConflictPolicy.skip &&
            _completedJobMatches(existingJob, subpath)) {
          AppLogger.i('Skipping existing download: ${file.name}',
              tag: 'DownloadQueue');
          return;
        }
      }
      existingJob.status = 'queued';
      existingJob.progress = 0.0;
      existingJob.error = null;
      existingJob.subpath = subpath;
      await existingJob.save();
    } else {
      final job = DownloadJob(
        fileId: file.fileId,
        name: file.name,
        mimeType: file.mimeType,
        sizeMb: file.sizeMb,
        progress: 0.0,
        status: 'queued',
        addedAt: DateTime.now(),
        subpath: subpath,
      );
      await _box.put(file.fileId, job);
    }
    TransferQueueService.instance.addTask(TransferTask(
      id: file.fileId,
      name: file.name,
      type: TransferType.download,
      sizeMb: file.sizeMb,
      addedAt: DateTime.now(),
      status: TransferStatus.pending,
      currentStage: 'Waiting in queue…',
    ));
    if (!_runningFileIds.contains(file.fileId)) {
      _activeCancellationTokens[file.fileId] = false;
    }
    _activePauseTokens[file.fileId] = false;
    _processQueue();
  }

  /// Pause an ongoing or queued download.
  Future<void> pauseDownload(String fileId) async {
    final job = _box.get(fileId);
    if (job == null) return;
    job.status = 'paused';
    await saveDownloadJobIfPresent(_box, job);
    _activePauseTokens[fileId] = true;
    TransferQueueService.instance.updateTask(
      fileId,
      status: TransferStatus.paused,
      currentStage: 'Paused',
    );
    _processQueue();
  }

  /// Resumes a paused or failed download.
  Future<void> resumeDownload(String fileId) async {
    final job = _box.get(fileId);
    if (job == null || job.status == 'completed') return;
    job.status = 'queued';
    job.error = null;
    await saveDownloadJobIfPresent(_box, job);
    _activePauseTokens[fileId] = false;
    _activeCancellationTokens[fileId] = false;
    final running = _runningFileIds.contains(fileId);
    TransferQueueService.instance.updateTask(
      fileId,
      status: running ? TransferStatus.downloading : TransferStatus.pending,
      currentStage: running ? 'Resuming download…' : 'Waiting in queue…',
    );
    _processQueue();
  }

  /// Cancel an ongoing download or remove from queue
  Future<void> cancelDownload(String fileId) async {
    final job = _box.get(fileId);
    if (job == null) return;
    final hasActiveRun = _runningFileIds.contains(fileId);
    if (_activeStatuses.contains(job.status)) {
      job.status = 'cancelled';
      await saveDownloadJobIfPresent(_box, job);
    }
    if (hasActiveRun) {
      _activeCancellationTokens[fileId] = true;
    }
    TransferQueueService.instance
        .updateTask(fileId, status: TransferStatus.cancelled);
    _processQueue();
  }

  /// Delete a job history
  Future<void> removeJob(String fileId) async {
    await cancelDownload(fileId);
    await _box.delete(fileId);
  }

  /// Delete a job and its local file from disk.
  Future<void> deleteJobAndLocalFile(String fileId) async {
    final job = _box.get(fileId);
    (Object, StackTrace)? failure;
    if (job != null && job.localPath != null && !kIsWeb) {
      try {
        if (await _deleteLocalFile(job.localPath!)) {
          AppLogger.i('Deleted local file: ${job.localPath}',
              tag: 'DownloadQueue');
        }
      } catch (e, st) {
        failure = (e, st);
        AppLogger.w('Could not delete local file: $e', tag: 'DownloadQueue');
      }
    }
    try {
      await removeJob(fileId);
    } catch (e, st) {
      failure ??= (e, st);
      AppLogger.e('Could not remove download job from Hive: $e',
          tag: 'DownloadQueue');
    }
    if (failure != null) {
      Error.throwWithStackTrace(failure.$1, failure.$2);
    }
  }

  /// Adds or updates a ZIP export download job in Hive with idempotent upsert semantics.
  Future<void> addOrUpdateZipJob({
    required String fileId,
    required String name,
    required String mimeType,
    required double sizeMb,
    required String status,
    double progress = 0.0,
    String? localPath,
    String? error,
    DateTime? addedAt,
    DateTime? completedAt,
    String? subpath,
  }) async {
    final existing = _box.get(fileId);
    if (existing != null) {
      existing.status = status;
      existing.progress = progress;
      if (localPath != null) existing.localPath = localPath;
      existing.error = (status == 'downloading' || status == 'completed')
          ? null
          : (error ?? existing.error);
      if (completedAt != null) existing.completedAt = completedAt;
      await existing.save();
    } else {
      await _box.put(
          fileId,
          DownloadJob(
            fileId: fileId,
            name: name,
            mimeType: mimeType,
            sizeMb: sizeMb,
            status: status,
            progress: progress,
            localPath: localPath,
            error: error,
            addedAt: addedAt ?? DateTime.now(),
            completedAt: completedAt,
            subpath: subpath,
          ));
    }
  }

  Future<void> clearCompletedHistory() => clearCompleted();

  /// Restarts queued work after an app relaunch using persisted metadata.
  Future<void> resumePendingDownloads() async {
    await cleanStaleTempFiles();
    for (final job in _box.values) {
      if (job.status == 'downloading' || job.status == 'queued') {
        if (job.status == 'downloading') {
          job.status = 'queued';
          await saveDownloadJobIfPresent(_box, job);
        }
        _activeCancellationTokens[job.fileId] = false;
        _activePauseTokens[job.fileId] = false;
      }
    }
    _processQueue();
  }

  /// Manually add a completed download job (used for direct downloads)
  Future<void> addCompletedJob(FileRecord file, String? savedPath) async {
    await _box.put(
        file.fileId,
        DownloadJob(
          fileId: file.fileId,
          name: file.name,
          mimeType: file.mimeType,
          sizeMb: file.sizeMb,
          progress: 1.0,
          status: 'completed',
          localPath: savedPath,
          completedAt: DateTime.now(),
          addedAt: DateTime.now(),
        ));
  }

  /// Hands queued jobs to the global coordinator up to the queue slot ceiling.
  /// Pending jobs wait FIFO in the coordinator instead of stalling.
  void _processQueue() {
    final maxSlots = TransferConcurrencyCoordinator.instance.maxConcurrent;
    if (maxSlots <= 0) return;
    final queuedJobs = _box.values.where((j) => j.status == 'queued').toList()
      ..sort((a, b) => a.addedAt.compareTo(b.addedAt));
    for (final job in queuedJobs) {
      final fileId = job.fileId;
      if (_runningFileIds.contains(fileId)) continue;
      if (_runningFileIds.length >= maxSlots) break;
      _runningFileIds.add(fileId);
      _startDownload(job).catchError((Object e) async {
        AppLogger.w('Download aborted before start: $e', tag: 'DownloadQueue');
        if (job.status == 'downloading') {
          final cancelled = _isCancelled(fileId);
          job.status = cancelled ? 'cancelled' : 'failed';
          job.error = cancelled ? null : 'Download failed: $e';
          await saveDownloadJobIfPresent(_box, job).catchError((_) {});
          TransferQueueService.instance.updateTask(fileId,
              status:
                  cancelled ? TransferStatus.cancelled : TransferStatus.failed,
              error: job.error);
        }
        _finishRun(fileId, job);
      });
    }
  }

  Future<void> _startDownload(DownloadJob job) async {
    final fileId = job.fileId;
    final fileRecord = ServiceLocator.instance.hive.getFile(fileId);
    if (fileRecord == null) {
      job.status = 'failed';
      job.error = 'File metadata not found locally';
      await saveDownloadJobIfPresent(_box, job);
      TransferQueueService.instance.updateTask(
        fileId,
        status: TransferStatus.failed,
        error: job.error,
      );
      _runningFileIds.remove(fileId);
      _processQueue();
      return;
    }
    job.status = 'downloading';
    job.progress = 0.0;
    await saveDownloadJobIfPresent(_box, job);
    TransferQueueService.instance.updateTask(fileId,
        status: TransferStatus.downloading, currentStage: 'Downloading…');
    final connected = await _connectionCheck();
    if (_isCancelled(fileId)) {
      _finishRun(fileId, job);
      return;
    }
    if (!connected) {
      await _markDownloadFailed(job, fileId, 'No internet connection');
      _finishRun(fileId, job);
      return;
    }
    await TransferConcurrencyCoordinator.instance.runGuarded(() async {
      try {
        if (_isCancelled(fileId)) return;
        final policy =
            _inFlightPolicies[fileId] ?? DownloadConflictPolicy.overwrite;
        final saveResult = await _downloadService.downloadFileToDisk(
          fileRecord,
          (progress, status) async {
            if (_isCancelled(fileId) || isPaused(fileId)) return;
            job.progress = progress;
            await saveDownloadJobIfPresent(_box, job);
            TransferQueueService.instance.updateTask(
              fileId,
              progress: progress,
              currentStage: status,
            );
          },
          subpath: job.subpath,
          policy: policy,
        );
        if (_isCancelled(fileId)) {
          await discardCancelledDownloadFile(saveResult, _deleteLocalFile);
          return;
        }
        if (saveResult.success) {
          if (policy == DownloadConflictPolicy.overwrite &&
              job.localPath != null &&
              job.localPath != saveResult.savedPath &&
              !kIsWeb) {
            try {
              await deleteLocalFileIfExists(job.localPath!);
            } catch (_) {}
          }
          job.status = 'completed';
          job.progress = 1.0;
          job.localPath = saveResult.savedPath;
          job.completedAt = DateTime.now();
          await saveDownloadJobIfPresent(_box, job);
          TransferQueueService.instance.updateTask(fileId,
              status: TransferStatus.completed, progress: 1.0);
          await NotificationService.instance.showCompletionNotification(
            title: 'Download Complete',
            body: '${job.name} has been successfully downloaded.',
            payload: 'transfer_download',
            actions: [
              if (saveResult.savedPath != null)
                AndroidNotificationAction(
                    'open_path:${saveResult.savedPath}', 'Open File',
                    showsUserInterface: true),
              const AndroidNotificationAction(
                  'view_downloads', 'View Downloads',
                  showsUserInterface: true),
            ],
          );
        } else {
          await _markDownloadFailed(
            job,
            fileId,
            saveResult.message,
            payload: 'transfer_download',
          );
        }
      } catch (e) {
        if (_isCancelled(fileId)) {
          if (job.status != 'queued') {
            job.status = 'cancelled';
            try {
              await saveDownloadJobIfPresent(_box, job);
            } catch (_) {}
            TransferQueueService.instance
                .updateTask(fileId, status: TransferStatus.cancelled);
          }
        } else if (isPaused(fileId) || e.toString().contains('Paused')) {
          job.status = 'paused';
          try {
            await saveDownloadJobIfPresent(_box, job);
          } catch (_) {}
          TransferQueueService.instance.updateTask(fileId,
              status: TransferStatus.paused, currentStage: 'Paused');
        } else {
          await _markDownloadFailed(
            job,
            fileId,
            e.toString(),
            payload: 'transfer_download',
          );
        }
        AppLogger.e('Download failed for ${job.name}: $e',
            tag: 'DownloadQueue', error: e, stackTrace: StackTrace.current);
      } finally {
        _finishRun(fileId, job);
      }
    });
  }

  void _finishRun(String fileId, DownloadJob job) {
    if (job.status != 'queued') _inFlightPolicies.remove(fileId);
    _runningFileIds.remove(fileId);
    _activeCancellationTokens.remove(fileId);
    _activePauseTokens.remove(fileId);
    _processQueue();
  }

  Future<void> _markDownloadFailed(
    DownloadJob job,
    String fileId,
    String message, {
    String? payload,
  }) async {
    job.status = 'failed';
    job.error = message;
    try {
      await saveDownloadJobIfPresent(_box, job);
    } catch (_) {}
    TransferQueueService.instance.updateTask(
      fileId,
      status: TransferStatus.failed,
      error: message,
    );
    await NotificationService.instance.showCompletionNotification(
      title: 'Download Failed',
      body: 'Failed to download ${job.name}',
      bigText: 'Failed to download ${job.name}\n\nError: $message',
      payload: payload,
    );
  }
}

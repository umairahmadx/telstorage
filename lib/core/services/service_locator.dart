/*
 * File: service_locator.dart
 * Description: Component and logic definition for service_locator.dart in TelStorage.
 */

import 'dart:async';
import '../constants/app_constants.dart';
import '../utils/app_logger.dart';
import 'download_queue_service.dart';
import 'download_service.dart';
import 'notification_service.dart';
import 'error_log_service.dart';
import 'file_manager.dart';
import 'hive_service.dart';
import 'metadata_service.dart';
import 'sync_service.dart';
import 'telegram_service.dart';
import 'upload_service.dart';
import 'web_share_queue_service.dart';
import 'sync_queue_service.dart';
import 'thumbnail_repository.dart';
import 'metadata_sync_coordinator.dart';
import 'navigation_service.dart';
import 'transfer_queue_service.dart';
import 'transfer_concurrency_coordinator.dart';
import 'app_cache_manager.dart';
import 'image_viewer_cache_service.dart';
import 'video_chunk_cache_manager.dart';
import 'video_stream_server.dart';
import 'lru_folder_cache_service.dart';
import 'telegram_rate_limiter.dart';
import 'auto_backup_scheduler.dart';
import 'auto_backup_service.dart';
import 'account_reset_service.dart';
import 'package:telstorage/core/utils/connectivity.dart';
import '../../features/storage/data/repositories/storage_repository.dart';
import 'upload_service_contract.dart';
import 'download_service_contract.dart';
import '../../features/storage/domain/repositories/storage_repository_contract.dart';
import '../../features/storage/domain/usecases/download_file_usecase.dart';
import '../../features/storage/domain/usecases/generate_web_share_usecase.dart';
import 'storage_reconciler.dart';
import '../utils/secure_storage.dart';

/// Single initialization point for all services.
/// Call [ServiceLocator.instance.init()] after login.
/// Call [ServiceLocator.instance.reset()] on logout.
///
/// Eliminates the double-init bug where HomeScreen and BrowserScreen
/// each created fresh service instances on every page visit.
class ServiceLocator {
  ServiceLocator._();
  static final ServiceLocator instance = ServiceLocator._();

  // ── State ────────────────────────────────────────────────────────────────
  bool _initialized = false;
  bool get isInitialized => _initialized;

  // ── Services (null until init() is called) ───────────────────────────────
  late TelegramService _telegram;
  late HiveService _hive;
  late MetadataService _metadata;
  late MetadataSyncCoordinator _metadataSyncCoordinator;
  late SyncService _syncService;
  late UploadService _uploadService;
  late DownloadService _downloadService;
  late DownloadQueueService _downloadQueue;
  late FileManagerService _fileManager;
  late SyncQueueService _syncQueue;
  late StorageRepository _storageRepository;
  late ThumbnailRepository _thumbnailRepository;
  late WebShareQueueService _webShareQueue;
  late DownloadFileUseCase _downloadFileUseCase;
  late GenerateWebShareUseCase _generateWebShareUseCase;
  late AccountResetService _accountResetService;
  late AutoBackupService _autoBackupService;
  late StorageReconciler _storageReconciler;

  // These are always available as they don't depend on user credentials for creation
  final NavigationService _navigation = NavigationService.instance;
  final TransferQueueService _transferQueue = TransferQueueService.instance;
  final AppCacheManager _cacheManager = AppCacheManager.instance;

  TelegramService get telegram => _telegram;
  HiveService get hive => _hive;
  MetadataService get metadata => _metadata;
  MetadataSyncCoordinator get metadataSyncCoordinator =>
      _metadataSyncCoordinator;
  SyncService get syncService => _syncService;
  StorageReconciler get storageReconciler => _storageReconciler;
  AccountResetService get accountResetService => _accountResetService;

  UploadServiceContract get uploadServiceContract => _uploadService;
  DownloadServiceContract get downloadServiceContract => _downloadService;
  StorageRepositoryContract get storageRepositoryContract => _storageRepository;
  UploadService get uploadService => _uploadService;
  DownloadService get downloadService => _downloadService;
  DownloadQueueService get downloadQueue => _downloadQueue;
  FileManagerService get fileManager => _fileManager;
  SyncQueueService get syncQueue => _syncQueue;
  StorageRepository get storageRepository => _storageRepository;

  /// Injects thumbnail repository instance for test isolation.
  void setThumbnailRepositoryForTesting(ThumbnailRepository repo) {
    _thumbnailRepository = repo;
  }

  /// Injects storage repository instance for test isolation.
  void setStorageRepositoryForTesting(StorageRepository repo) {
    _storageRepository = repo;
  }

  /// Injects download queue service instance for test isolation.
  void setDownloadQueueForTesting(DownloadQueueService queue) {
    _downloadQueue = queue;
  }

  /// Injects download service instance for test isolation.
  void setDownloadServiceForTesting(DownloadService service) {
    _downloadService = service;
  }

  /// Injects web share queue service instance for test isolation.
  void setWebShareQueueForTesting(WebShareQueueService service) {
    _webShareQueue = service;
  }

  /// Injects upload service instance for test isolation.
  void setUploadServiceForTesting(UploadService service) {
    _uploadService = service;
  }

  /// Injects sync queue service instance for test isolation.
  void setSyncQueueForTesting(SyncQueueService queue) {
    _syncQueue = queue;
  }

  /// Sets initialization flag for testing isolation.
  void setInitializedForTesting(bool val) {
    _initialized = val;
  }

  /// Injects download-file use case instance for test isolation.
  void setDownloadFileUseCaseForTesting(DownloadFileUseCase useCase) {
    _downloadFileUseCase = useCase;
  }

  /// Injects sync service instance for test isolation.
  void setSyncServiceForTesting(SyncService service) {
    _syncService = service;
  }

  /// Injects hive service instance for test isolation.
  void setHiveForTesting(HiveService hive) {
    _hive = hive;
  }

  /// Injects telegram service instance for test isolation.
  void setTelegramForTesting(TelegramService telegram) {
    _telegram = telegram;
  }

  /// Injects metadata sync coordinator instance for test isolation.
  void setMetadataSyncCoordinatorForTesting(
      MetadataSyncCoordinator coordinator) {
    _metadataSyncCoordinator = coordinator;
  }

  ThumbnailRepository get thumbnailRepository => _thumbnailRepository;
  WebShareQueueService get webShareQueue => _webShareQueue;
  DownloadFileUseCase get downloadFileUseCase => _downloadFileUseCase;
  GenerateWebShareUseCase get generateWebShareUseCase =>
      _generateWebShareUseCase;
  NavigationService get navigation => _navigation;
  TransferQueueService get transferQueue => _transferQueue;
  AppCacheManager get cacheManager => _cacheManager;
  ImageViewerCacheService get imageViewerCache =>
      ImageViewerCacheService.instance;
  VideoStreamServer get videoStreamServer => VideoStreamServer.instance;
  VideoChunkCacheManager get videoChunkCache => VideoChunkCacheManager.instance;
  ErrorLogService get errorLogService => ErrorLogService.instance;
  AutoBackupScheduler get autoBackupScheduler => AutoBackupScheduler.instance;
  AutoBackupService get autoBackupService => _autoBackupService;

  Future<void>? _initFuture;

  // ── Init ─────────────────────────────────────────────────────────────────

  /// Initialize all services with the user's credentials.
  /// Safe to call multiple times — subsequent calls are no-ops if already initialized.
  Future<void> init() {
    _initFuture ??= _doInit();
    return _initFuture!;
  }

  Future<void> _doInit() async {
    AppLogger.i('Initializing ServiceLocator...', tag: 'ServiceLocator');

    // One-time migration: earlier builds stored credentials with the default
    // `unlocked` keychain accessibility, which the iOS background isolate
    // cannot read while the device is locked. Re-save them as `first_unlock`.
    await SecureStorage.migrateToFirstUnlock(const [
      AppConstants.keyBotToken,
      AppConstants.keyChannelId,
      AppConstants.keyEmail,
    ]);

    const storage = SecureStorage.instance;

    final token = await storage.read(key: AppConstants.keyBotToken);
    final channelId = await storage.read(key: AppConstants.keyChannelId);

    if (token == null || channelId == null) {
      _initFuture = null;
      throw Exception(
          'Bot credentials not found in secure storage. Please log in again.');
    }

    try {
      _telegram = TelegramService();
      await _telegram.init(token, channelId);

      _hive = HiveService.instance;

      _metadata = MetadataService(_telegram);
      _metadataSyncCoordinator =
          MetadataSyncCoordinator(_metadata, _metadata.partitionService);
      _storageReconciler = StorageReconciler(_metadata, _telegram, _hive);
      _syncService = SyncService(_metadata, _hive, _storageReconciler);
      _uploadService = UploadService(_telegram, _metadata, _hive);
      _downloadService = DownloadService(_telegram);
      _downloadQueue =
          DownloadQueueService(_downloadService, AppConstants.downloadsBox);
      _fileManager = FileManagerService(
          _metadata, _telegram, _hive, _metadataSyncCoordinator);
      _syncQueue = SyncQueueService(_fileManager);
      _storageRepository = StorageRepository(_hive, _fileManager, _metadata);
      _thumbnailRepository = ThumbnailRepository(_telegram);
      _webShareQueue =
          WebShareQueueService(_downloadService, AppConstants.webSharesBox);
      _downloadFileUseCase = DownloadFileUseCase(_storageRepository);
      _generateWebShareUseCase = GenerateWebShareUseCase(_storageRepository);
      _accountResetService = AccountResetService(
        telegram: _telegram,
        metadata: _metadata,
        hive: _hive,
      );

      // AutoBackupService wired with production hooks.
      _autoBackupService = AutoBackupService(
        hive: _hive,
        fileManager: _fileManager,
        isUnmetered: Connectivity.isUnmetered,
      );
      AutoBackupScheduler.instance.configureService(_autoBackupService);

      await NotificationService.instance.init();
      await NotificationService.instance.requestPermissions();

      _transferQueue.loadFromPersistence(
        downloads: _downloadQueue.activeJobs,
        shares: _webShareQueue.allShares,
      );
      unawaited(_downloadQueue.resumePendingDownloads());
      unawaited(_webShareQueue.resumePendingShares());

      // Process pending actions queue in the background
      _syncQueue.processQueue();

      // Register the periodic due-check. Pending work is consumed from the
      // app's UploadBloc setup after that pipeline is attached.
      unawaited(AutoBackupScheduler.instance.registerPeriodic());

      _initialized = true;
      AppLogger.i('ServiceLocator initialized successfully',
          tag: 'ServiceLocator');
    } catch (e) {
      _initFuture = null;
      rethrow;
    }
  }

  /// Call on logout to clear all service state.
  Future<void> reset() async {
    AppLogger.i('Resetting ServiceLocator', tag: 'ServiceLocator');
    final wasInitialized = _initialized;
    if (wasInitialized) {
      // Stop old-session timers before any async cleanup yields, so a logged-out
      // sync queue or metadata flush can never run against the next account.
      _syncQueue.dispose();
      _metadataSyncCoordinator.dispose();
    }
    LruFolderCacheService.instance.clear();
    TelegramRateLimiter.instance.reset();
    TransferConcurrencyCoordinator.instance.reset();
    TransferQueueService.instance.clearForAccountReset();
    try {
      if (wasInitialized) {
        // Clear backup rules, ledger, and state boxes so a new account never
        // inherits the previous account's backup state.
        await _hive.clearAll();
      }
    } finally {
      try {
        // A12: cancel the periodic auto-backup task and clear the due flag so a
        // new account never inherits the previous account's Backup/ folder ids.
        await AutoBackupScheduler.instance.teardown();
      } finally {
        try {
          await VideoStreamServer.instance.stop();
        } finally {
          if (wasInitialized) {
            _thumbnailRepository.clearForCacheReset();
          }
          _initialized = false;
          _initFuture = null;
        }
      }
    }
  }
}

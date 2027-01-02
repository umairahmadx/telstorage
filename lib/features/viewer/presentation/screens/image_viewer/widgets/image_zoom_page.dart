/*
 * File: image_zoom_page.dart
 * Description: Progressive image zoom page combining zero-latency thumbnail placeholder, background full-res cache loader, and priority scheduling.
 */

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/image_viewer_cache_service.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/core/utils/app_logger.dart';
import 'package:telstorage/core/utils/thumbnail_helper_native.dart'
    if (dart.library.js_interop) 'package:telstorage/core/utils/thumbnail_helper_web.dart';

/// Single page widget inside ImageViewerScreen managing progressive image loading.
class ImageZoomPage extends StatefulWidget {
  /// Associated FileRecord data model.
  final FileRecord file;

  /// Whether this page is the currently active visible page.
  final bool isActive;

  /// Callback when zoom scale changes (handled by PhotoViewGallery).
  final ValueChanged<bool>? onZoomChanged;

  /// Callback to toggle immersive toolbar visibility on single tap.
  final VoidCallback? onToggleImmersive;

  /// Callback when image is double-tapped.
  final ValueChanged<TapDownDetails>? onDoubleTap;

  /// Constructs ImageZoomPage.
  const ImageZoomPage({
    super.key,
    required this.file,
    this.isActive = true,
    this.onZoomChanged,
    this.onToggleImmersive,
    this.onDoubleTap,
  });

  @override
  State<ImageZoomPage> createState() => _ImageZoomPageState();
}

class _ImageZoomPageState extends State<ImageZoomPage> {
  // Progressive image state
  File? _cachedFullFile;
  Uint8List? _cachedFullBytes;
  bool _isDownloading = false;
  bool _hasError = false;

  // Thumbnail fallback data
  Uint8List? _thumbBytes;
  String? _thumbPath;

  // Track double tap position
  TapDownDetails? _doubleTapDetails;

  /// Monotonic token invalidating stale full-resolution loads on file switches.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _initThumbnail();
    if (widget.isActive) {
      _loadFullResolutionImage();
    }
  }

  @override
  void didUpdateWidget(covariant ImageZoomPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.fileId != widget.file.fileId) {
      setState(() {
        _cachedFullFile = null;
        _cachedFullBytes = null;
        _hasError = false;
        _thumbBytes = null;
        _thumbPath = null;
      });
      _initThumbnail();
      _loadFullResolutionImage();
    } else if (widget.isActive && !oldWidget.isActive) {
      // Prioritize active image download if not yet loaded
      if (_cachedFullFile == null && _cachedFullBytes == null) {
        _loadFullResolutionImage();
      }
    }
  }

  void _initThumbnail() {
    if (!ServiceLocator.instance.isInitialized) return;
    final fileId = widget.file.fileId;

    // 1. Instant LRU memory check (0ms)
    final mem = ServiceLocator.instance.thumbnailRepository
        .getMemoryCachedBytes(fileId);
    if (mem != null) {
      _thumbBytes = mem;
      return;
    }

    // 2. Disk thumbnail check
    ThumbnailHelper.cachedThumbnailPath(fileId).then((path) {
      if (!mounted || widget.file.fileId != fileId) return;
      if (path != null) {
        setState(() {
          _thumbPath = path;
        });
      } else if (widget.file.thumbnailFileId != null) {
        // 3. Priority network thumbnail fetch if active
        ServiceLocator.instance.thumbnailRepository
            .getThumbnailData(widget.file, isPriority: widget.isActive)
            .then((data) {
          if (!mounted || widget.file.fileId != fileId || data == null) return;
          setState(() {
            if (data is Uint8List) {
              _thumbBytes = data;
            } else if (data is String) {
              _thumbPath = data;
            }
          });
        });
      }
    });
  }

  /// Whether this record renders through the SVG vector pipeline.
  bool get _isSvgFile =>
      widget.file.name.toLowerCase().endsWith('.svg') ||
      widget.file.mimeType.toLowerCase() == 'image/svg+xml';

  /// Loads the full-resolution image into disk state (native) or memory (web).
  Future<void> _loadFullResolutionImage() async {
    final generation = ++_loadGeneration;
    final target = widget.file;
    final cacheService = ImageViewerCacheService.instance;
    bool isCurrent() => mounted && generation == _loadGeneration;

    if (kIsWeb) {
      if (mounted) {
        setState(() {
          _isDownloading = true;
          _hasError = false;
        });
      }
      final bytes = await cacheService.loadViewableBytes(
        target,
        isPriority: widget.isActive,
      );
      if (!isCurrent()) return;
      setState(() {
        _cachedFullBytes = bytes;
        _isDownloading = false;
        _hasError = bytes == null;
      });
      return;
    }

    // Step 1: Instant local cache check
    final existing = await cacheService.getCachedImageFile(target);
    if (!isCurrent()) return;
    if (existing != null) {
      await _applyCachedFile(existing, generation);
      return;
    }

    // Step 2: Download with priority scheduling
    if (mounted) {
      setState(() {
        _isDownloading = true;
        _hasError = false;
      });
    }

    final downloaded = await cacheService.downloadImageToCache(
      target,
      isPriority: widget.isActive,
    );
    if (!isCurrent()) return;
    if (downloaded != null) {
      await _applyCachedFile(downloaded, generation);
    } else {
      setState(() {
        _isDownloading = false;
        _hasError = true;
      });
    }
  }

  /// Publishes a cached native file, preloading SVG bytes for cross-platform rendering.
  Future<void> _applyCachedFile(File file, int generation) async {
    Uint8List? svgBytes;
    if (_isSvgFile) {
      try {
        svgBytes = await file.readAsBytes();
      } catch (_) {}
    }
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _cachedFullFile = file;
      _cachedFullBytes = svgBytes;
      _isDownloading = false;
      _hasError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColorsExtension>()!;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onToggleImmersive,
      onDoubleTapDown: (details) => _doubleTapDetails = details,
      onDoubleTap: () {
        final details = _doubleTapDetails;
        if (details != null && widget.onDoubleTap != null) {
          widget.onDoubleTap!(details);
        }
      },
      child: Center(
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          children: [
            // 1. Progressive transition between thumbnail and full resolution image
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (currentChild, previousChildren) {
                return Stack(
                  fit: StackFit.expand,
                  alignment: Alignment.center,
                  children: [
                    ...previousChildren,
                    if (currentChild != null) currentChild,
                  ],
                );
              },
              child: (_cachedFullFile == null && _cachedFullBytes == null)
                  ? KeyedSubtree(
                      key: ValueKey('thumb_${widget.file.fileId}'),
                      child: Center(child: _buildThumbnail(colors)),
                    )
                  : KeyedSubtree(
                      key: ValueKey('full_${widget.file.fileId}'),
                      child: Center(child: _buildFullImage(colors)),
                    ),
            ),

            // 2. Download spinner while fetching
            if (_isDownloading)
              Center(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: colors.bgPrimary.withValues(alpha: 0.65),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: colors.accentPrimary,
                      ),
                    ),
                  ),
                ),
              ),

            // 3. Retry prompt if download failed
            if (_hasError &&
                !_isDownloading &&
                _cachedFullFile == null &&
                _cachedFullBytes == null)
              Positioned(
                bottom: 96,
                child: GestureDetector(
                  onTap: _loadFullResolutionImage,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colors.bgPrimary.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: colors.borderSubtle, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.refresh_rounded,
                          size: 18,
                          color: colors.textPrimary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Tap to retry',
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Builds the full-resolution image for the active platform.
  Widget _buildFullImage(AppColorsExtension colors) {
    if (_isSvgFile) {
      final bytes = _cachedFullBytes;
      if (bytes == null) return _buildThumbnail(colors);
      return SvgPicture.memory(
        bytes,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => _buildThumbnail(colors),
        errorBuilder: (context, error, stackTrace) {
          AppLogger.w(
            'Failed to render full SVG: $error',
            tag: 'ImageZoomPage',
          );
          return _buildThumbnail(colors);
        },
      );
    }

    Widget frameBuilder(
      BuildContext context,
      Widget child,
      int? frame,
      bool wasSynchronouslyLoaded,
    ) {
      if (wasSynchronouslyLoaded) return child;
      return AnimatedOpacity(
        opacity: frame != null ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: child,
      );
    }

    if (kIsWeb) {
      final bytes = _cachedFullBytes;
      if (bytes == null) return _buildThumbnail(colors);
      return Image.memory(
        bytes,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        frameBuilder: frameBuilder,
        errorBuilder: (context, error, stackTrace) {
          AppLogger.w(
            'Failed to render full image: $error',
            tag: 'ImageZoomPage',
          );
          return _buildThumbnail(colors);
        },
      );
    }

    final file = _cachedFullFile;
    if (file == null) return _buildThumbnail(colors);
    return Image.file(
      file,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      frameBuilder: frameBuilder,
      errorBuilder: (context, error, stackTrace) {
        AppLogger.w(
          'Failed to render full image: $error',
          tag: 'ImageZoomPage',
        );
        return _buildThumbnail(colors);
      },
    );
  }

  /// Builds lightweight thumbnail placeholder to prevent any black dip while loading.
  Widget _buildThumbnail(AppColorsExtension colors) {
    if (_thumbBytes != null) {
      return Image.memory(_thumbBytes!, fit: BoxFit.contain);
    } else if (!kIsWeb &&
        _thumbPath != null &&
        File(_thumbPath!).existsSync()) {
      return Image.file(File(_thumbPath!), fit: BoxFit.contain);
    } else {
      return SizedBox(
        width: 120,
        height: 120,
        child: Center(
          child: Icon(
            Icons.image_outlined,
            size: 48,
            color: colors.textTertiary,
          ),
        ),
      );
    }
  }
}

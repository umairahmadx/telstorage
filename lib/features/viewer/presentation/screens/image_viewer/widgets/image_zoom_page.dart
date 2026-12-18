/*
 * File: image_zoom_page.dart
 * Description: Progressive image zoom page combining zero-latency thumbnail placeholder, background full-res cache loader, and priority scheduling.
 */

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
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
  bool _isDownloading = false;
  bool _hasError = false;

  // Thumbnail fallback data
  Uint8List? _thumbBytes;
  String? _thumbPath;

  // Track double tap position
  TapDownDetails? _doubleTapDetails;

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
        _hasError = false;
        _thumbBytes = null;
        _thumbPath = null;
      });
      _initThumbnail();
      _loadFullResolutionImage();
    } else if (widget.isActive && !oldWidget.isActive) {
      // Prioritize active image download if not yet loaded
      if (_cachedFullFile == null) {
        _loadFullResolutionImage();
      }
    }
  }

  void _initThumbnail() {
    if (!ServiceLocator.instance.isInitialized) return;

    // 1. Instant LRU memory check (0ms)
    final mem = ServiceLocator.instance.thumbnailRepository
        .getMemoryCachedBytes(widget.file.fileId);
    if (mem != null) {
      _thumbBytes = mem;
      return;
    }

    // 2. Disk thumbnail check
    ThumbnailHelper.cachedThumbnailPath(widget.file.fileId).then((path) {
      if (mounted && path != null) {
        setState(() {
          _thumbPath = path;
        });
      } else if (mounted && widget.file.thumbnailFileId != null) {
        // 3. Priority network thumbnail fetch if active
        ServiceLocator.instance.thumbnailRepository
            .getThumbnailData(widget.file, isPriority: widget.isActive)
            .then((data) {
          if (mounted && data != null) {
            setState(() {
              if (data is Uint8List) {
                _thumbBytes = data;
              } else if (data is String) {
                _thumbPath = data;
              }
            });
          }
        });
      }
    });
  }

  Future<void> _loadFullResolutionImage() async {
    final cacheService = ImageViewerCacheService.instance;

    // Step 1: Instant local cache check
    final existing = await cacheService.getCachedImageFile(widget.file);
    if (existing != null && mounted) {
      setState(() {
        _cachedFullFile = existing;
        _isDownloading = false;
        _hasError = false;
      });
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
      widget.file,
      isPriority: widget.isActive,
    );

    if (mounted) {
      if (downloaded != null) {
        setState(() {
          _cachedFullFile = downloaded;
          _isDownloading = false;
          _hasError = false;
        });
      } else {
        setState(() {
          _isDownloading = false;
          _hasError = true;
        });
      }
    }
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
              child: _cachedFullFile == null
                  ? KeyedSubtree(
                      key: ValueKey('thumb_${widget.file.fileId}'),
                      child: Center(child: _buildThumbnail(colors)),
                    )
                  : KeyedSubtree(
                      key: ValueKey('full_${_cachedFullFile!.path}'),
                      child: Center(
                        child: (widget.file.name
                                    .toLowerCase()
                                    .endsWith('.svg') ||
                                widget.file.mimeType.toLowerCase() ==
                                    'image/svg+xml')
                            ? SvgPicture.file(
                                _cachedFullFile!,
                                fit: BoxFit.contain,
                                placeholderBuilder: (_) =>
                                    _buildThumbnail(colors),
                                errorBuilder: (context, error, stackTrace) {
                                  AppLogger.w(
                                      'Failed to render full SVG: $error',
                                      tag: 'ImageZoomPage');
                                  return _buildThumbnail(colors);
                                },
                              )
                            : Image.file(
                                _cachedFullFile!,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                                frameBuilder: (context, child, frame,
                                    wasSynchronouslyLoaded) {
                                  if (wasSynchronouslyLoaded) return child;
                                  return AnimatedOpacity(
                                    opacity: frame != null ? 1.0 : 0.0,
                                    duration: const Duration(milliseconds: 150),
                                    curve: Curves.easeOut,
                                    child: child,
                                  );
                                },
                                errorBuilder: (context, error, stackTrace) {
                                  AppLogger.w(
                                      'Failed to render full image: $error',
                                      tag: 'ImageZoomPage');
                                  return _buildThumbnail(colors);
                                },
                              ),
                      ),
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
            if (_hasError && !_isDownloading && _cachedFullFile == null)
              Positioned(
                bottom: 96,
                child: GestureDetector(
                  onTap: _loadFullResolutionImage,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: colors.bgPrimary.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: colors.borderSubtle,
                        width: 1,
                      ),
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

  /// Builds lightweight thumbnail placeholder to prevent any black dip while loading.
  Widget _buildThumbnail(AppColorsExtension colors) {
    if (_thumbBytes != null) {
      return Image.memory(
        _thumbBytes!,
        fit: BoxFit.contain,
      );
    } else if (_thumbPath != null && File(_thumbPath!).existsSync()) {
      return Image.file(
        File(_thumbPath!),
        fit: BoxFit.contain,
      );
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

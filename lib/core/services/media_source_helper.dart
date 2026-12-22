/*
 * File: media_source_helper.dart
 * Description: Conditional export selecting loopback streaming on native and in-memory playback on web.
 */

export 'media_source_native.dart'
    if (dart.library.js_interop) 'media_source_web.dart';

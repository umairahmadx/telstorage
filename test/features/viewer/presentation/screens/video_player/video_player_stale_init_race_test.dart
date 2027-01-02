/*
 * File: video_player_stale_init_race_test.dart
 * Description: Regression test ensuring a stale video initialization cannot overwrite or leak a newer active player.
 */

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/services/media_source_helper.dart';
import 'package:telstorage/features/viewer/presentation/screens/video_player/viewmodel/video_player_view_model.dart';

class _FakePlayerStreams extends Fake implements PlayerStream {
  @override
  Stream<Duration> get position => const Stream<Duration>.empty();
  @override
  Stream<Duration> get duration => const Stream<Duration>.empty();
  @override
  Stream<bool> get playing => const Stream<bool>.empty();
  @override
  Stream<bool> get buffering => const Stream<bool>.empty();
  @override
  Stream<Duration> get buffer => const Stream<Duration>.empty();
  @override
  Stream<Tracks> get tracks => const Stream<Tracks>.empty();
  @override
  Stream<Track> get track => const Stream<Track>.empty();
  @override
  Stream<double> get rate => const Stream<double>.empty();
  @override
  Stream<double> get volume => const Stream<double>.empty();
  @override
  Stream<int?> get width => const Stream<int?>.empty();
  @override
  Stream<int?> get height => const Stream<int?>.empty();
  @override
  Stream<PlayerLog> get log => const Stream<PlayerLog>.empty();
  @override
  Stream<String> get error => const Stream<String>.empty();
}

class _BlockingPlatform extends Fake implements PlatformPlayer {
  final Completer<void> _gate;

  _BlockingPlatform(this._gate);

  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    await _gate.future;
  }
}

class _BlockingPlayer extends Fake implements Player {
  final Completer<void> _gate = Completer<void>();
  final _FakePlayerStreams _streams = _FakePlayerStreams();
  final List<double> volumes = [];
  final List<double> rates = [];
  bool disposed = false;

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  PlatformPlayer get platform => _BlockingPlatform(_gate);

  @override
  PlayerStream get stream => _streams;

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  Future<void> setRate(double rate) async => rates.add(rate);

  @override
  Future<void> open(Playable playable, {bool play = true}) async {}

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _FakeVideoController extends Fake implements VideoController {}

Future<void> _flushMicrotasks() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late VideoPlayerViewModel viewModel;

  setUp(() {
    viewModel = VideoPlayerViewModel();
  });

  tearDown(() {
    viewModel.setVideoLifecycleHooksForTesting();
    viewModel.dispose();
  });

  FileRecord record(String id) => FileRecord(
        fileId: id,
        name: '$id.mp4',
        sizeMb: 1.0,
        mimeType: 'video/mp4',
        metadataMessageId: 0,
        uploadedAt: DateTime(2026, 1, 1),
        chunkCount: 1,
        sha256Hash: 'hash_$id',
      );

  test(
      'stale initialization does not overwrite or dispose the newer active player',
      () async {
    final playerA = _BlockingPlayer();
    final playerB = _BlockingPlayer();
    var createdPlayers = 0;
    final source = PlayableMediaSource(
      media: Media('memory://test.mp4'),
      registration: null,
    );

    viewModel.setVideoLifecycleHooksForTesting(
      mediaSourceLoader: (file, {onProgress}) async => source,
      playerFactory: () => createdPlayers++ == 0 ? playerA : playerB,
      videoControllerFactory: (player, configuration) => _FakeVideoController(),
    );

    final initA = viewModel.initialize(record('video_a'));
    await _flushMicrotasks();
    expect(createdPlayers, equals(1));

    final initB = viewModel.initialize(record('video_b'));
    await _flushMicrotasks();
    expect(createdPlayers, equals(2));

    playerB.release();
    await initB;
    expect(viewModel.player, same(playerB));
    expect(viewModel.isInitialized, isTrue);

    playerA.release();
    await initA;

    expect(viewModel.player, same(playerB));
    expect(viewModel.isInitialized, isTrue);
    expect(playerA.disposed, isTrue);
    expect(playerB.disposed, isFalse);
  });

  test('newly created player restores selected volume and playback speed',
      () async {
    final player = _BlockingPlayer();
    final source = PlayableMediaSource(
      media: Media('memory://test.mp4'),
      registration: null,
    );

    viewModel.setVideoLifecycleHooksForTesting(
      mediaSourceLoader: (file, {onProgress}) async => source,
      playerFactory: () => player,
      videoControllerFactory: (player, configuration) => _FakeVideoController(),
    );
    viewModel.setVolume(0.5);
    await viewModel.setPlaybackSpeed(0.75);

    final init = viewModel.initialize(record('video_volume'));
    await _flushMicrotasks();
    player.release();
    await init;

    expect(player.volumes, contains(50.0));
    expect(player.rates, contains(0.75));
  });
}

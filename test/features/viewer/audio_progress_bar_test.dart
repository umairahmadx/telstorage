/*
 * File: audio_progress_bar_test.dart
 * Description: Widget tests verifying audio progress bar scrubbing and cancellation behavior.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/audio_player/widgets/audio_progress_bar.dart';

void main() {
  testWidgets('cancelled horizontal drag resets dragging state without seeking',
      (
    tester,
  ) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: AudioProgressBar(
                position: const Duration(seconds: 10),
                duration: const Duration(seconds: 100),
                mergedBuffered: const [],
                onSeek: seeks.add,
              ),
            ),
          ),
        ),
      ),
    );

    final finder = find.byType(AudioProgressBar);
    final rect = tester.getRect(finder);
    final gesture = await tester.startGesture(
      Offset(rect.left + 20, rect.center.dy),
    );
    await gesture.moveTo(Offset(rect.right - 20, rect.center.dy));
    await tester.pump();
    expect(find.text('01:30'), findsOneWidget);

    await gesture.cancel();
    await tester.pump();

    expect(seeks, isEmpty);
    expect(find.text('00:10'), findsOneWidget);
  });

  testWidgets('holding before a drag does not seek until the drag ends',
      (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: AudioProgressBar(
                position: const Duration(seconds: 10),
                duration: const Duration(seconds: 100),
                mergedBuffered: const [],
                onSeek: seeks.add,
              ),
            ),
          ),
        ),
      ),
    );

    final rect = tester.getRect(find.byType(AudioProgressBar));
    final gesture = await tester.startGesture(
      Offset(rect.left + 40, rect.center.dy),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(seeks, isEmpty);

    await gesture.moveTo(Offset(rect.right - 40, rect.center.dy));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(seeks, equals([const Duration(seconds: 80)]));
  });

  testWidgets('tapping the bar seeks to the tapped position', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: AudioProgressBar(
                position: const Duration(seconds: 10),
                duration: const Duration(seconds: 100),
                mergedBuffered: const [],
                onSeek: seeks.add,
              ),
            ),
          ),
        ),
      ),
    );

    final rect = tester.getRect(find.byType(AudioProgressBar));
    await tester.tapAt(Offset(rect.left + 100, rect.center.dy));
    await tester.pump();

    expect(seeks, equals([const Duration(seconds: 50)]));
  });
}

/*
 * File: video_online_subtitle_dialog_test.dart
 * Description: Widget tests for VideoOnlineSubtitleDialog search behavior.
 */

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/services/subtitle_service.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/viewer/presentation/screens/video_player/widgets/video_online_subtitle_dialog.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
    'ignores stale subtitle search results after language change',
    (tester) async {
      final english = Completer<List<SubtitleSearchResult>>();
      final spanish = Completer<List<SubtitleSearchResult>>();
      final searchedLanguages = <String?>[];

      Future<List<SubtitleSearchResult>> fakeSearch({
        required String query,
        String? language,
        String? apiKey,
      }) {
        searchedLanguages.add(language);
        return language == 'es' ? spanish.future : english.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: VideoOnlineSubtitleDialog(
            videoTitle: 'Example Movie',
            onSubtitleDownloaded: (_) {},
            searchSubtitlesOverride: fakeSearch,
          ),
        ),
      );
      await tester.pump();

      final dropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );
      dropdown.onChanged!('es');
      await tester.pump();

      spanish.complete([
        const SubtitleSearchResult(
          id: 'es-1',
          title: 'Spanish subtitle',
          language: 'es',
          downloadUrl: 'https://example.test/es.srt',
          downloadCount: 3,
        ),
      ]);
      await tester.pump();
      expect(find.text('Spanish subtitle'), findsOneWidget);

      english.complete([
        const SubtitleSearchResult(
          id: 'en-1',
          title: 'English subtitle',
          language: 'en',
          downloadUrl: 'https://example.test/en.srt',
          downloadCount: 5,
        ),
      ]);
      await tester.pump();

      expect(find.text('Spanish subtitle'), findsOneWidget);
      expect(find.text('English subtitle'), findsNothing);
      expect(searchedLanguages, ['en', 'es']);
    },
  );
}

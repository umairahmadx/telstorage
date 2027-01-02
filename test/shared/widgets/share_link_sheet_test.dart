/*
 * File: share_link_sheet_test.dart
 * Description: Widget tests verifying 3-state ShareLinkSheet (Config, In-Progress, Active Hub), Max Downloads quota selector, and embedded ShareQrCard integration.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/web_share_job.dart';
import 'package:telstorage/core/services/service_locator.dart';
import 'package:telstorage/core/services/web_share_queue_service.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/shared/widgets/dialogs/share_qr_card.dart';
import 'package:telstorage/shared/widgets/share_link_sheet.dart';
import 'package:telstorage/shared/widgets/thumbnail_widget.dart';

class _FakeWebShareQueue extends Fake implements WebShareQueueService {
  WebShareJob? job;
  bool failDelete = false;

  @override
  WebShareJob? getActiveShare(String fileId) => job;

  @override
  Future<void> deleteShare(String fileId) async {
    if (failDelete) throw Exception('disk full');
  }
}

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  final testFile = FileRecord(
    fileId: 'file_test_001',
    metadataMessageId: 100,
    metadataFileId: 'meta_001',
    name: 'vacation_photo.jpg',
    sizeMb: 4.2,
    mimeType: 'image/jpeg',
    uploadedAt: DateTime.now(),
    chunkCount: 1,
    sha256Hash: 'dummy_hash',
  );

  group('ShareLinkSheet Dynamic State & QR Tests', () {
    testWidgets(
        'TC-01: Displays "Generate Secure Link" and option selectors when no active share exists',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: null,
              onGenerateLink: (_, __, ___, ____) {},
            ),
          ),
        ),
      );

      // Verify ThumbnailWidget is rendered
      expect(find.byType(ThumbnailWidget), findsOneWidget);
      expect(find.text('vacation_photo.jpg'), findsOneWidget);

      // Verify Generate button is present
      expect(find.text('Generate Secure Link'), findsOneWidget);
      expect(find.text('Copy Link'), findsNothing);

      // Verify option selectors: Expiry, Download Limit, Vanity Link
      expect(find.text('Expires'), findsOneWidget);
      expect(find.text('Download Limit'), findsOneWidget);
      expect(find.text('Custom Vanity Link (Optional)'), findsOneWidget);

      // Verify QR card is not rendered in config state
      expect(find.byType(ShareQrCard), findsNothing);
    });

    testWidgets(
        'TC-02: Displays "Copy Link", embedded ShareQrCard, and actions when active share exists',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: 'https://storage.to/v/my-custom-photo',
              onGenerateLink: (_, __, ___, ____) {},
            ),
          ),
        ),
      );

      // Verify ThumbnailWidget is rendered
      expect(find.byType(ThumbnailWidget), findsOneWidget);

      // Verify Copy Link and Share buttons are present
      expect(find.text('Copy Link'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Delete Link (Expire Now)'), findsOneWidget);
      expect(find.text('Generate Secure Link'), findsNothing);

      // Verify active link card displays URL
      expect(find.text('https://storage.to/v/my-custom-photo'), findsOneWidget);

      // Verify embedded ShareQrCard is rendered with Save and Share buttons
      expect(find.byType(ShareQrCard), findsOneWidget);
      expect(find.text('Save QR'), findsOneWidget);
      expect(find.text('Share QR'), findsOneWidget);
    });

    testWidgets(
        'TC-03: Tapping Generate Secure Link transitions to in-sheet progress without popping',
        (tester) async {
      bool generated = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: null,
              onGenerateLink: (pwd, expiry, slug, maxDownloads) {
                generated = true;
              },
            ),
          ),
        ),
      );

      expect(find.text('Generate Secure Link'), findsOneWidget);

      // Scroll into view and tap Generate button
      await tester.ensureVisible(find.text('Generate Secure Link'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Generate Secure Link'));
      await tester.pump();

      // Verify callback was invoked
      expect(generated, isTrue);

      // Verify in-sheet progress is shown
      expect(find.text('Cancel Share'), findsOneWidget);
      expect(find.text('Generate Secure Link'), findsNothing);
    });

    testWidgets(
        'TC-04: polls in-progress share progress and surfaces upload failure',
        (tester) async {
      final job = WebShareJob(
        fileId: testFile.fileId,
        name: testFile.name,
        mimeType: testFile.mimeType,
        sizeMb: testFile.sizeMb,
        progress: 0.2,
        status: 'uploading',
        addedAt: DateTime.now(),
      );
      final queue = _FakeWebShareQueue()..job = job;
      ServiceLocator.instance.setWebShareQueueForTesting(queue);
      ServiceLocator.instance.setInitializedForTesting(true);
      addTearDown(
        () => ServiceLocator.instance.setInitializedForTesting(false),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: null,
              onGenerateLink: (_, __, ___, ____) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('20% complete'), findsOneWidget);
      expect(find.text('Cancel Share'), findsOneWidget);

      queue.job = job.copyWith(progress: 0.6, status: 'uploading');
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.textContaining('60% complete'), findsOneWidget);

      queue.job = job.copyWith(status: 'failed', error: 'upload exploded');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();

      expect(find.text('upload exploded'), findsOneWidget);
      expect(find.text('Cancel Share'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets(
        'TC-05: cancel failure exits progress state and surfaces the error',
        (tester) async {
      final job = WebShareJob(
        fileId: testFile.fileId,
        name: testFile.name,
        mimeType: testFile.mimeType,
        sizeMb: testFile.sizeMb,
        progress: 0.3,
        status: 'uploading',
        addedAt: DateTime.now(),
      );
      final queue = _FakeWebShareQueue()
        ..job = job
        ..failDelete = true;
      ServiceLocator.instance.setWebShareQueueForTesting(queue);
      ServiceLocator.instance.setInitializedForTesting(true);
      addTearDown(
        () => ServiceLocator.instance.setInitializedForTesting(false),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: null,
              onGenerateLink: (_, __, ___, ____) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Cancel Share'), findsOneWidget);

      await tester.tap(find.text('Cancel Share'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Cancel Share'), findsNothing);
      expect(find.text('Generate Secure Link'), findsOneWidget);
      expect(find.textContaining('disk full'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets(
        'TC-07: progress exits and surfaces an error when no share job appears',
        (tester) async {
      final queue = _FakeWebShareQueue();
      ServiceLocator.instance.setWebShareQueueForTesting(queue);
      ServiceLocator.instance.setInitializedForTesting(true);
      addTearDown(
        () => ServiceLocator.instance.setInitializedForTesting(false),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: null,
              onGenerateLink: (_, __, ___, ____) {},
            ),
          ),
        ),
      );

      await tester.ensureVisible(find.text('Generate Secure Link'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Generate Secure Link'));
      await tester.pump();
      expect(find.text('Cancel Share'), findsOneWidget);

      await tester.pump(const Duration(seconds: 11));
      await tester.pump();

      expect(find.text('Cancel Share'), findsNothing);
      expect(find.text('Generate Secure Link'), findsOneWidget);
      expect(find.textContaining('Share could not be started'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets(
        'TC-06: selecting Unlimited downloads clears the max download quota',
        (tester) async {
      int? capturedMaxDownloads = 99;
      final theme = ThemeData.dark().copyWith(
        extensions: const [AppTheme.darkColorsExtension],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: null,
              onGenerateLink: (pwd, expiry, slug, maxDownloads) {
                capturedMaxDownloads = maxDownloads;
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Unlimited downloads'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('5 downloads'));
      await tester.pumpAndSettle();
      expect(find.text('5 downloads'), findsOneWidget);

      await tester.tap(find.text('5 downloads'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unlimited downloads'));
      await tester.pumpAndSettle();
      expect(find.text('Unlimited downloads'), findsOneWidget);

      await tester.ensureVisible(find.text('Generate Secure Link'));
      await tester.tap(find.text('Generate Secure Link'));
      await tester.pump();
      expect(capturedMaxDownloads, isNull);
    });

    testWidgets(
        'TC-08: hydrates active share metadata even when shareUrl is provided',
        (tester) async {
      final job = WebShareJob(
        fileId: testFile.fileId,
        name: testFile.name,
        mimeType: testFile.mimeType,
        sizeMb: testFile.sizeMb,
        progress: 1.0,
        status: 'completed',
        shareUrl: 'https://storage.to/v/existing-link',
        maxDownloads: 5,
        completedAt: DateTime.now(),
        addedAt: DateTime.now(),
      );
      final queue = _FakeWebShareQueue()..job = job;
      ServiceLocator.instance.setWebShareQueueForTesting(queue);
      ServiceLocator.instance.setInitializedForTesting(true);
      addTearDown(
        () => ServiceLocator.instance.setInitializedForTesting(false),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ShareLinkSheet(
              file: testFile,
              shareUrl: job.shareUrl,
              onGenerateLink: (_, __, ___, ____) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Active for 7 days'), findsNothing);
      expect(find.textContaining('Active for'), findsNothing);
      expect(find.text('Max: 5 downloads'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}

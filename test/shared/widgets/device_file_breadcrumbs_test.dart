/*
 * File: device_file_breadcrumbs_test.dart
 * Description: Regression tests ensuring device file breadcrumbs split and rebuild native Windows and Unix paths correctly.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/shared/widgets/device_file_picker/device_file_breadcrumbs.dart';

void main() {
  testWidgets('Windows breadcrumbs split backslashes and emit Windows paths',
      (tester) async {
    String? navigated;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeviceFileBreadcrumbs(
            currentPath: r'C:\Users\Umair\Pictures\Trip',
            rootPath: r'C:\Users\Umair',
            onNavigate: (path) => navigated = path,
          ),
        ),
      ),
    );

    expect(find.text('Storage'), findsOneWidget);
    expect(find.text('Pictures'), findsOneWidget);
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text(r'\Pictures\Trip'), findsNothing);

    await tester.tap(find.text('Pictures'));
    await tester.pump();

    expect(navigated, equals(r'C:\Users\Umair\Pictures'));
  });

  testWidgets('Unix breadcrumbs keep slash paths and trailing-root handling',
      (tester) async {
    String? navigated;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeviceFileBreadcrumbs(
            currentPath: '/storage/emulated/0/DCIM/Camera',
            rootPath: '/storage/emulated/0/',
            onNavigate: (path) => navigated = path,
          ),
        ),
      ),
    );

    expect(find.text('DCIM'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);

    await tester.tap(find.text('DCIM'));
    await tester.pump();

    expect(navigated, equals('/storage/emulated/0/DCIM'));
  });
}

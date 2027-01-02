/*
 * File: device_media_picker_error_view.dart
 * Description: Error-state rendering extension for the device media picker sheet.
 */

part of 'device_media_picker_sheet.dart';

extension _DeviceMediaPickerErrorView on _DeviceMediaPickerSheetState {
  Widget _buildMediaError(AppColorsExtension? colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: TextStyle(color: colors?.textSecondary ?? Colors.white54),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _retry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

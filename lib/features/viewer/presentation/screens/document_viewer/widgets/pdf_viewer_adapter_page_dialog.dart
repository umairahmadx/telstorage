/*
 * File: pdf_viewer_adapter_page_dialog.dart
 * Description: Go-to-page dialog action for the PDF viewer adapter.
 */

part of 'pdf_viewer_adapter.dart';

/// Go-to-page dialog action for [PdfViewerAdapterState].
extension PdfViewerAdapterPageDialog on PdfViewerAdapterState {
  /// Opens the "go to page" dialog.
  Future<void> showGoToPage() async {
    final total = _controller.pageCount;
    final current = _controller.pageNumber ?? 1;
    final textController = TextEditingController(text: '$current');

    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Go to page'),
        content: TextField(
          controller: textController,
          autofocus: true,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.go,
          decoration: InputDecoration(
            hintText: '1 – $total',
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(ctx).pop(int.tryParse(value)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(ctx).pop(int.tryParse(textController.text)),
            child: const Text('Go'),
          ),
        ],
      ),
    );

    if (result == null) return;
    final page = result.clamp(1, total).toInt();
    if (page != _controller.pageNumber) {
      _controller.goToPage(pageNumber: page);
      _scheduleSavePosition();
    }
  }
}

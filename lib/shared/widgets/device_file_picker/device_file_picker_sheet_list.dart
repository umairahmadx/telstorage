/*
 * File: device_file_picker_sheet_list.dart
 * Description: Entity list rendering extension for DeviceFilePickerSheet.
 */

part of 'device_file_picker_sheet.dart';

extension _DeviceFilePickerSheetListBuilder on _DeviceFilePickerSheetState {
  Widget _buildEntityList(
      List<FileSystemEntity> entities, AppColorsExtension? colors) {
    if (_isLoading) {
      return Center(
        child: CircularProgressIndicator(color: colors?.brandPrimary),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _errorMessage!,
            style: TextStyle(color: colors?.error ?? Colors.red),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    if (entities.isEmpty) {
      return Center(
        child: Text(
          'No files found',
          style: TextStyle(color: colors?.textTertiary ?? Colors.white38),
        ),
      );
    }

    return ListView.builder(
      itemCount: entities.length,
      itemBuilder: (ctx, index) {
        final entity = entities[index];
        final isDir = entity is Directory;
        final name = p.basename(entity.path);

        if (isDir) {
          return ListTile(
            leading: Icon(
              AppIcons.folder,
              color: colors?.fileFolder ?? colors?.accentPrimary,
              size: 26,
            ),
            title: Text(
              name,
              style: TextStyle(
                color: colors?.textPrimary ?? Colors.white,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Icon(
              AppIcons.chevronRight,
              color: colors?.textTertiary ?? Colors.white24,
              size: 18,
            ),
            onTap: () => _navigateTo(entity),
          );
        }

        final isSelected = _selectedFilePaths.contains(entity.path);
        int fileSize = 0;
        try {
          if (entity is File) fileSize = entity.lengthSync();
        } catch (_) {}

        return ListTile(
          leading: DeviceFileThumbnail(
            filePath: entity.path,
            fileName: name,
            icon: _iconForFile(name),
            iconColor: isSelected
                ? (colors?.brandPrimary ?? AppColors.primary)
                : (colors?.textSecondary ?? Colors.white70),
            onOpen: () =>
                FileOpenerHelper.openFile(context, filePath: entity.path),
          ),
          title: Text(
            name,
            style: TextStyle(
              color: isSelected
                  ? (colors?.brandPrimary ?? AppColors.primary)
                  : (colors?.textPrimary ?? Colors.white),
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w400,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            _formatSize(fileSize),
            style: TextStyle(
              color: colors?.textTertiary ?? Colors.white38,
              fontSize: 12,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(
                  Icons.open_in_new_rounded,
                  size: 18,
                  color: colors?.textTertiary ?? Colors.white38,
                ),
                tooltip: 'Open in system default app',
                onPressed: () =>
                    FileOpenerHelper.openFile(context, filePath: entity.path),
              ),
              Checkbox(
                value: isSelected,
                activeColor: colors?.brandPrimary ?? AppColors.primary,
                checkColor: AppColors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4)),
                onChanged: (_) => _toggleFileSelection(entity.path),
              ),
            ],
          ),
          onTap: () => _toggleFileSelection(entity.path),
        );
      },
    );
  }
}

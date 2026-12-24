import 'package:flutter/material.dart';

import '../../models/remote_file.dart';
import '../../state/eclipse_controller.dart';
import '../../theme/eclipse_theme.dart';

class FilesView extends StatefulWidget {
  const FilesView({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  State<FilesView> createState() => _FilesViewState();
}

class _FilesViewState extends State<FilesView> {
  final TextEditingController _uploadPathController = TextEditingController();

  @override
  void dispose() {
    _uploadPathController.dispose();
    super.dispose();
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _promptUpload() async {
    _uploadPathController.clear();
    final localPath = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Upload Local File to Android'),
        content: TextField(
          key: const Key('upload_local_path_field'),
          controller: _uploadPathController,
          decoration: const InputDecoration(
            hintText: '/path/to/local/file.pdf',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('confirm_upload_btn'),
            onPressed: () =>
                Navigator.of(ctx).pop(_uploadPathController.text.trim()),
            child: const Text('Upload'),
          ),
        ],
      ),
    );
    if (localPath != null && localPath.isNotEmpty) {
      await widget.controller.uploadFile(localPath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.controller.remoteFiles;
    final transfers = widget.controller.transfers;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                key: const Key('files_up_btn'),
                tooltip: 'Parent directory',
                icon: const Icon(Icons.arrow_upward),
                onPressed: widget.controller.navigateUpDirectory,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: EclipseTheme.bgSurface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: EclipseTheme.borderSubtle),
                  ),
                  child: Text(
                    widget.controller.currentRemotePath,
                    key: const Key('current_remote_path'),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                key: const Key('upload_file_btn'),
                onPressed: _promptUpload,
                icon: const Icon(Icons.upload_file, size: 18),
                label: const Text('Upload'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 3,
                  child: Card(
                    child: files.isEmpty
                        ? const Center(
                            child: Text(
                              'Directory is empty or device not connected.',
                              style: TextStyle(color: EclipseTheme.textSecondary),
                            ),
                          )
                        : ListView.separated(
                            itemCount: files.length,
                            separatorBuilder: (_, _) => const Divider(),
                            itemBuilder: (_, i) {
                              final entry = files[i];
                              return ListTile(
                                leading: Icon(
                                  entry.isDirectory
                                      ? Icons.folder
                                      : Icons.insert_drive_file_outlined,
                                  color: entry.isDirectory
                                      ? EclipseTheme.warning
                                      : EclipseTheme.accent,
                                ),
                                title: Text(entry.name),
                                subtitle: Text(
                                  entry.isDirectory
                                      ? 'Directory'
                                      : _formatBytes(entry.sizeBytes),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: EclipseTheme.textSecondary,
                                  ),
                                ),
                                trailing: entry.isDirectory
                                    ? const Icon(Icons.chevron_right)
                                    : IconButton(
                                        key: Key('download_${entry.name}'),
                                        tooltip: 'Download P2P',
                                        icon: const Icon(Icons.download),
                                        onPressed: () =>
                                            widget.controller.downloadFile(
                                          entry,
                                          '/tmp',
                                        ),
                                      ),
                                onTap: entry.isDirectory
                                    ? () => widget.controller
                                        .navigateDirectory(entry.path)
                                    : null,
                              );
                            },
                          ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 2,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'P2P Transfers',
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 10),
                          const Divider(),
                          Expanded(
                            child: transfers.isEmpty
                                ? const Center(
                                    child: Text(
                                      'No active transfers.',
                                      style: TextStyle(
                                          color: EclipseTheme.textSecondary),
                                    ),
                                  )
                                : ListView.builder(
                                    itemCount: transfers.length,
                                    itemBuilder: (_, i) =>
                                        _TransferTile(task: transfers[i]),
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
        ],
      ),
    );
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.task});

  final FileTransferTask task;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                task.isUpload ? Icons.upload : Icons.download,
                size: 16,
                color: EclipseTheme.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  task.fileName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              Text(
                task.status.name,
                style: const TextStyle(
                  fontSize: 11,
                  color: EclipseTheme.accentMint,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: task.progress),
        ],
      ),
    );
  }
}

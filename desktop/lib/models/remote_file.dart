enum TransferStatus {
  queued,
  inProgress,
  completed,
  failed,
  cancelled,
}

class RemoteFileEntry {
  const RemoteFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.sizeBytes,
    required this.modifiedAt,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final int sizeBytes;
  final DateTime modifiedAt;
}

class FileTransferTask {
  const FileTransferTask({
    required this.id,
    required this.fileName,
    required this.remotePath,
    required this.localPath,
    required this.isUpload,
    required this.totalBytes,
    required this.transferredBytes,
    required this.status,
    this.errorMessage,
  });

  final String id;
  final String fileName;
  final String remotePath;
  final String localPath;
  final bool isUpload;
  final int totalBytes;
  final int transferredBytes;
  final TransferStatus status;
  final String? errorMessage;

  double get progress =>
      totalBytes > 0 ? (transferredBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  FileTransferTask copyWith({
    int? transferredBytes,
    TransferStatus? status,
    String? errorMessage,
  }) {
    return FileTransferTask(
      id: id,
      fileName: fileName,
      remotePath: remotePath,
      localPath: localPath,
      isUpload: isUpload,
      totalBytes: totalBytes,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      status: status ?? this.status,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

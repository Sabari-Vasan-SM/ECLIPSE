import 'dart:typed_data';

class AndroidAppInfo {
  const AndroidAppInfo({
    required this.packageName,
    required this.label,
    required this.category,
    this.iconPng,
  });

  final String packageName;
  final String label;
  final String category;
  final Uint8List? iconPng;
}

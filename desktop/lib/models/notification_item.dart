class NotificationAction {
  const NotificationAction({
    required this.actionId,
    required this.label,
    this.requiresReply = false,
  });

  final String actionId;
  final String label;
  final bool requiresReply;
}

class AndroidNotification {
  const AndroidNotification({
    required this.id,
    required this.appName,
    required this.packageName,
    required this.title,
    required this.body,
    required this.timestamp,
    this.actions = const [],
  });

  final String id;
  final String appName;
  final String packageName;
  final String title;
  final String body;
  final DateTime timestamp;
  final List<NotificationAction> actions;
}

class ClipboardEntry {
  const ClipboardEntry({
    required this.text,
    required this.fromDevice,
    required this.timestamp,
  });

  final String text;
  final bool fromDevice;
  final DateTime timestamp;
}

import 'package:flutter/material.dart';

import '../../state/eclipse_controller.dart';
import '../../theme/eclipse_theme.dart';

class ClipboardNotificationsView extends StatefulWidget {
  const ClipboardNotificationsView({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  State<ClipboardNotificationsView> createState() =>
      _ClipboardNotificationsViewState();
}

class _ClipboardNotificationsViewState
    extends State<ClipboardNotificationsView> {
  final TextEditingController _clipController = TextEditingController();

  @override
  void dispose() {
    _clipController.dispose();
    super.dispose();
  }

  Future<void> _sendClipboard() async {
    final text = _clipController.text;
    if (text.trim().isEmpty) return;
    await widget.controller.sendClipboardText(text);
    _clipController.clear();
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.controller.settings;
    final history = widget.controller.clipboardHistory;
    final notifications = widget.controller.notifications;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Clipboard Sync',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                        ),
                        Switch(
                          key: const Key('clipboard_sync_switch'),
                          value: settings.bidirectionalClipboard,
                          onChanged: (v) => widget.controller.updateSettings(
                            settings.copyWith(bidirectionalClipboard: v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('clipboard_input_field'),
                            controller: _clipController,
                            decoration: const InputDecoration(
                              hintText: 'Send text to Android clipboard...',
                            ),
                            onSubmitted: (_) => _sendClipboard(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          key: const Key('clipboard_send_btn'),
                          onPressed: _sendClipboard,
                          child: const Text('Send'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Divider(),
                    Expanded(
                      child: history.isEmpty
                          ? const Center(
                              child: Text(
                                'Clipboard history is empty.',
                                style:
                                    TextStyle(color: EclipseTheme.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              itemCount: history.length,
                              separatorBuilder: (_, _) => const Divider(),
                              itemBuilder: (_, i) {
                                final item = history[i];
                                return ListTile(
                                  leading: Icon(
                                    item.fromDevice
                                        ? Icons.phone_android
                                        : Icons.computer,
                                    size: 18,
                                    color: EclipseTheme.accent,
                                  ),
                                  title: Text(
                                    item.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    item.fromDevice
                                        ? 'From Android'
                                        : 'From Desktop',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: EclipseTheme.textSecondary,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Android Notifications',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    const Divider(),
                    Expanded(
                      child: notifications.isEmpty
                          ? const Center(
                              child: Text(
                                'No active notifications.',
                                style:
                                    TextStyle(color: EclipseTheme.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              itemCount: notifications.length,
                              separatorBuilder: (_, _) => const Divider(),
                              itemBuilder: (_, i) {
                                final n = notifications[i];
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            n.appName,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: EclipseTheme.accent,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const Spacer(),
                                          IconButton(
                                            key: Key('dismiss_notif_${n.id}'),
                                            icon: const Icon(Icons.close,
                                                size: 16),
                                            onPressed: () => widget.controller
                                                .dismissNotification(n.id),
                                          ),
                                        ],
                                      ),
                                      Text(
                                        n.title,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        n.body,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: EclipseTheme.textSecondary,
                                        ),
                                      ),
                                      if (n.actions.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 8,
                                          children: n.actions
                                              .map(
                                                (a) => OutlinedButton(
                                                  onPressed: () => widget
                                                      .controller
                                                      .invokeNotificationAction(
                                                    n.id,
                                                    a.actionId,
                                                  ),
                                                  child: Text(a.label),
                                                ),
                                              )
                                              .toList(),
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

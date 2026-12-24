import 'package:flutter/material.dart';

import '../../models/android_app.dart';
import '../../state/eclipse_controller.dart';
import '../../theme/eclipse_theme.dart';

class LauncherView extends StatefulWidget {
  const LauncherView({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  State<LauncherView> createState() => _LauncherViewState();
}

class _LauncherViewState extends State<LauncherView> {
  String _query = '';
  bool _gridMode = true;

  @override
  Widget build(BuildContext context) {
    final apps = widget.controller.installedApps.where((app) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return app.label.toLowerCase().contains(q) ||
          app.packageName.toLowerCase().contains(q);
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Android Applications',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                key: const Key('toggle_app_layout_btn'),
                tooltip: _gridMode ? 'List view' : 'Grid view',
                icon: Icon(_gridMode ? Icons.view_list : Icons.grid_view),
                onPressed: () => setState(() => _gridMode = !_gridMode),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: widget.controller.refreshApps,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('app_search_field'),
            decoration: const InputDecoration(
              hintText: 'Search installed apps or package names...',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: apps.isEmpty
                ? const Center(
                    child: Text(
                      'No matching applications found.',
                      style: TextStyle(color: EclipseTheme.textSecondary),
                    ),
                  )
                : _gridMode
                    ? GridView.builder(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 200,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 1.1,
                        ),
                        itemCount: apps.length,
                        itemBuilder: (_, i) => _AppGridCard(
                          app: apps[i],
                          onLaunch: () =>
                              widget.controller.launchApp(apps[i].packageName),
                        ),
                      )
                    : ListView.separated(
                        itemCount: apps.length,
                        separatorBuilder: (_, _) => const Divider(),
                        itemBuilder: (_, i) {
                          final app = apps[i];
                          return ListTile(
                            leading: const CircleAvatar(
                              backgroundColor: EclipseTheme.bgElevated,
                              child: Icon(Icons.apps, color: EclipseTheme.accent),
                            ),
                            title: Text(app.label),
                            subtitle: Text(
                              '${app.packageName} • ${app.category}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: EclipseTheme.textSecondary,
                              ),
                            ),
                            trailing: ElevatedButton(
                              onPressed: () =>
                                  widget.controller.launchApp(app.packageName),
                              child: const Text('Launch'),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _AppGridCard extends StatelessWidget {
  const _AppGridCard({
    required this.app,
    required this.onLaunch,
  });

  final AndroidAppInfo app;
  final VoidCallback onLaunch;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        key: Key('launch_app_${app.packageName}'),
        borderRadius: BorderRadius.circular(12),
        onTap: onLaunch,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CircleAvatar(
                radius: 20,
                backgroundColor: EclipseTheme.bgElevated,
                child: Icon(Icons.android, color: EclipseTheme.accentMint),
              ),
              const SizedBox(height: 8),
              Text(
                app.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                app.category,
                style: const TextStyle(
                  fontSize: 11,
                  color: EclipseTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

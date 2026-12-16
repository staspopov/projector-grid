import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../providers/workspace_provider.dart';
import '../providers/project_provider.dart';
import '../providers/app_settings_provider.dart';
import 'preferences_dialog.dart';
import 'manage_groups_dialog.dart';
import 'scheduled_tasks_dialog.dart';
import 'keyboard_shortcuts_dialog.dart';
import 'about_dialog.dart';
import 'add_projector_dialog.dart';
import '../../../../core/services/docs_service.dart';

class TopMenuBar extends ConsumerWidget {
  const TopMenuBar({super.key});

  static Widget _menuItem(
    BuildContext context, {
    required String label,
    String? shortcutLabel,
    required VoidCallback? onPressed,
  }) {
    return MenuItemButton(
      onPressed: onPressed,
      child: shortcutLabel == null
          ? Text(label)
          : SizedBox(
              width: 220,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(label),
                  Text(
                    shortcutLabel,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurface
                          .withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  static Widget _viewRadioItem(
    BuildContext context, {
    required String label,
    required bool checked,
    required VoidCallback onPressed,
    String? shortcutLabel,
  }) {
    return MenuItemButton(
      leadingIcon: SizedBox(
        width: 16,
        child: checked ? const Icon(Icons.check, size: 14) : null,
      ),
      onPressed: onPressed,
      child: shortcutLabel == null
          ? Text(label)
          : SizedBox(
              width: 220,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(label),
                  Text(
                    shortcutLabel,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurface
                          .withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  static Future<bool> changeProject(
    BuildContext context,
    WidgetRef ref, {
    bool create = false,
    String? path,
  }) async {
    // Native menus can still fire over a device dialog on macOS.
    bool available() =>
        context.mounted && ModalRoute.of(context)?.isCurrent != false;
    if (!available()) return false;
    return ref
        .read(projectStateProvider.notifier)
        .changeProject(
          create: create,
          path: path,
          confirm: () => _askUnsaved(context, ref),
          canInstall: available,
        );
  }

  // ── Unsaved changes guard ──────────────────────────────────────────────────
  static Future<bool> confirmExit(BuildContext context, WidgetRef ref) => ref
      .read(projectStateProvider.notifier)
      .confirmExit(() => _askUnsaved(context, ref));

  static Future<UnsavedChoice?> _askUnsaved(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final projectState = ref.read(projectStateProvider);
    if (!projectState.isDirty) return UnsavedChoice.discard;

    return showDialog<UnsavedChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Unsaved Changes'),
        content: const Text(
          'You have unsaved changes. Would you like to save before continuing?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, UnsavedChoice.cancel),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, UnsavedChoice.discard),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, UnsavedChoice.save),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recentProjects = ref.watch(
      projectStateProvider.select((s) => s.recentProjects),
    );
    final notifier = ref.read(projectStateProvider.notifier);
    // Watch workspace to rebuild when undo/redo availability changes.
    ref.watch(workspaceProvider);
    final wsNotifier = ref.read(workspaceProvider.notifier);
    final showLogs = ref.watch(appSettingsProvider.select((s) => s.showLogs));
    final isMonitoringView = ref.watch(
      appSettingsProvider.select((s) => s.isMonitoringView),
    );
    final settingsNotifier = ref.read(appSettingsProvider.notifier);

    return Row(
      children: [
        MenuBar(
          style: const MenuStyle(
            elevation: WidgetStatePropertyAll(0),
            backgroundColor: WidgetStatePropertyAll(Colors.transparent),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.zero),
            ),
          ),
          children: [
            // ── File ──────────────────────────────────────────────────────
            SubmenuButton(
              menuChildren: [
                _menuItem(
                  context,
                  label: 'New Project',
                  shortcutLabel: 'Ctrl+N',
                  onPressed: () async {
                    await TopMenuBar.changeProject(context, ref, create: true);
                  },
                ),
                _menuItem(
                  context,
                  label: 'Open Project',
                  shortcutLabel: 'Ctrl+O',
                  onPressed: () async {
                    await TopMenuBar.changeProject(context, ref);
                  },
                ),

                // Open Recent
                SubmenuButton(
                  menuChildren: recentProjects.isEmpty
                      ? [
                          const MenuItemButton(
                            onPressed: null,
                            child: Text('(No recent projects)'),
                          ),
                        ]
                      : [
                          ...recentProjects.map(
                            (path) => MenuItemButton(
                              onPressed: () async {
                                await TopMenuBar.changeProject(
                                  context,
                                  ref,
                                  path: path,
                                );
                              },
                              child: Text(
                                projectFileName(path),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const Divider(),
                          MenuItemButton(
                            onPressed: () => notifier.clearRecentProjects(),
                            child: const Text('Clear Recent Projects'),
                          ),
                        ],
                  child: const Text('Open Recent'),
                ),

                const Divider(),

                _menuItem(
                  context,
                  label: 'Save',
                  shortcutLabel: 'Ctrl+S',
                  onPressed: () => notifier.saveProject(),
                ),
                _menuItem(
                  context,
                  label: 'Save As…',
                  shortcutLabel: 'Ctrl+Shift+S',
                  onPressed: () => notifier.saveProjectAs(),
                ),

                const Divider(),

                _menuItem(
                  context,
                  label: 'Exit',
                  shortcutLabel: 'Ctrl+Q',
                  onPressed: () async {
                    if (!await confirmExit(context, ref)) return;
                    windowManager.destroy();
                  },
                ),
              ],
              child: const Text('File'),
            ),

            // ── Edit ──────────────────────────────────────────────────────
            SubmenuButton(
              menuChildren: [
                _menuItem(
                  context,
                  label: 'Undo',
                  shortcutLabel: 'Ctrl+Z',
                  onPressed: wsNotifier.canUndo
                      ? () => wsNotifier.undo()
                      : null,
                ),
                _menuItem(
                  context,
                  label: 'Redo',
                  shortcutLabel: 'Ctrl+Y',
                  onPressed: wsNotifier.canRedo
                      ? () => wsNotifier.redo()
                      : null,
                ),
              ],
              child: const Text('Edit'),
            ),

            // ── Tools ─────────────────────────────────────────────────────
            SubmenuButton(
              menuChildren: [
                _menuItem(
                  context,
                  label: 'Add Projectors',
                  onPressed: () {
                    final existingIps = ref
                        .read(workspaceProvider)
                        .map((n) => n.ipAddress)
                        .toList();
                    showDialog(
                      context: context,
                      builder: (context) => AddProjectorDialog(
                        existingIps: existingIps,
                        onAddProjectors: (projectors) {
                          ref
                              .read(workspaceProvider.notifier)
                              .addProjectors(projectors);
                        },
                      ),
                    );
                  },
                ),
                _menuItem(
                  context,
                  label: 'Manage Groups',
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const ManageGroupsDialog(),
                  ),
                ),
                _menuItem(
                  context,
                  label: 'Scheduled Tasks',
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const ScheduledTasksDialog(),
                  ),
                ),
                const Divider(),
                _menuItem(
                  context,
                  label: 'Refresh',
                  shortcutLabel: 'F5',
                  onPressed: () =>
                      ref.read(workspaceProvider.notifier).refreshAll(),
                ),
                const Divider(),
                _menuItem(
                  context,
                  label: 'Preferences',
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const PreferencesDialog(),
                  ),
                ),
              ],
              child: const Text('Tools'),
            ),

            // ── View ──────────────────────────────────────────────────────
            SubmenuButton(
              menuChildren: [
                _viewRadioItem(
                  context,
                  label: 'Controls',
                  checked: !isMonitoringView,
                  onPressed: () => settingsNotifier.setMonitoringView(false),
                  shortcutLabel: 'Ctrl+1',
                ),
                _viewRadioItem(
                  context,
                  label: 'Monitoring',
                  checked: isMonitoringView,
                  onPressed: () => settingsNotifier.setMonitoringView(true),
                  shortcutLabel: 'Ctrl+2',
                ),
                const Divider(),
                MenuItemButton(
                  leadingIcon: SizedBox(
                    width: 16,
                    child: showLogs ? const Icon(Icons.check, size: 14) : null,
                  ),
                  onPressed: () => settingsNotifier.setShowLogs(!showLogs),
                  child: const Text('Show Logs'),
                ),
              ],
              child: const Text('View'),
            ),

            // ── Help ──────────────────────────────────────────────────────
            SubmenuButton(
              menuChildren: [
                _menuItem(
                  context,
                  label: 'Keyboard Shortcuts',
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const KeyboardShortcutsDialog(),
                  ),
                ),
                _menuItem(
                  context,
                  label: 'OSC Reference',
                  onPressed: () => DocsService.openOscReference(),
                ),
                const Divider(),
                _menuItem(
                  context,
                  label: 'About',
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const AppAboutDialog(),
                  ),
                ),
              ],
              child: const Text('Help'),
            ),
          ],
        ),
      ],
    );
  }
}

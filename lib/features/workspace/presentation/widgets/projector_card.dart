import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/projector_node.dart';
import '../../domain/projector_group.dart';
import '../providers/selection_provider.dart';

class ProjectorCard extends ConsumerStatefulWidget {
  final ProjectorNode node;
  final ProjectorGroup? group;
  final bool isDragging;
  final double zoom;
  final VoidCallback onTap;
  final GestureDragDownCallback onPanDown;
  final GestureDragUpdateCallback onPanUpdate;
  final GestureDragEndCallback onPanEnd;
  final GestureDragCancelCallback? onPanCancel;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onColorCorrection;
  final VoidCallback onBrightnessControl;
  final VoidCallback onGeometryCorrection;
  final VoidCallback? onSelectGroup;
  final List<Widget> Function() buildGroupMenuItems;

  const ProjectorCard({
    super.key,
    required this.node,
    this.group,
    required this.isDragging,
    required this.zoom,
    required this.onTap,
    required this.onPanDown,
    required this.onPanUpdate,
    required this.onPanEnd,
    this.onPanCancel,
    required this.onEdit,
    required this.onDelete,
    required this.onColorCorrection,
    required this.onBrightnessControl,
    required this.onGeometryCorrection,
    required this.onSelectGroup,
    required this.buildGroupMenuItems,
  });

  @override
  ConsumerState<ProjectorCard> createState() => _ProjectorCardState();
}

class _ProjectorCardState extends ConsumerState<ProjectorCard> {
  static final _videoFormat = RegExp(
    r'^(\d+)\s*[x×]\s*(\d+)\s+(\d+(?:[.,]\d+)?)\s*Hz$',
    caseSensitive: false,
  );
  final _menuController = MenuController();
  bool _isHovered = false;
  double? _lastZoom;

  void _closeAndRun(VoidCallback action) {
    _menuController.close();
    action();
  }

  Widget _lampDots(ProjectorNode node) {
    if (node.isPanasonicLaser) {
      return const Text('LASER', style: TextStyle(fontSize: 10));
    }
    if (node.brand == ProjectorBrand.christie) {
      final model = node.effectiveModel.toLowerCase();
      return Text(
        model.contains('boxer')
            ? 'LAMPS'
            : (model.contains('griffyn') || model.contains('rgb'))
            ? 'LASER'
            : '—',
        style: const TextStyle(fontSize: 10),
      );
    }
    final active = node.activeLamps;
    return SizedBox(
      height: 14,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(4, (index) {
          final isOn = active >= 0 && index < active;
          return Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: isOn ? Colors.amber : Colors.grey.shade600,
              shape: BoxShape.circle,
            ),
          );
        }),
      ),
    );
  }

  Widget _temperature(ProjectorNode node) {
    final online =
        node.connectionStatus == ConnectionStatus.connected ||
        node.connectionStatus == ConnectionStatus.unprotected;
    final fault = RegExp(
      r'temperatur|thermal|температур|перегрев|^\s*(?:warning|error):\s*temp\b',
      caseSensitive: false,
    );
    final alarms = online
        ? node.errors
              .split(RegExp(r'[;\n]'))
              .map((item) => item.trim())
              .where(fault.hasMatch)
              .toList()
        : <String>[];
    final critical = alarms.any((item) => item.toLowerCase().contains('error'));
    final warning = alarms.any(
      (item) => item.toLowerCase().contains('warning'),
    );
    final palette = Theme.of(context).colorScheme;
    final color = critical
        ? palette.error
        : warning
        ? (palette.brightness == Brightness.dark
              ? Colors.amberAccent
              : Colors.orange.shade900)
        : palette.onSurfaceVariant;
    String? value(String raw) => online
        ? RegExp(
            r'[-+]?\d+(?:[.,]\d+)?\s*°?\s*[CF]\b',
            caseSensitive: false,
          ).firstMatch(raw)?.group(0)?.replaceAll(RegExp(r'\s+'), '')
        : null;
    final intake = value(node.intakeTemp);
    final exhaust = value(node.exhaustTemp);
    final reading = intake ?? exhaust;
    if (reading == null && alarms.isEmpty) return const SizedBox.shrink();
    return Tooltip(
      message: [
        if (intake != null) 'Intake: $intake',
        if (exhaust != null) 'Exhaust: $exhaust',
        ...alarms,
      ].join('\n'),
      child: Text(
        reading ?? (critical ? 'TEMP ERR' : 'TEMP WARN'),
        textAlign: TextAlign.right,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          color: color,
          fontWeight: critical || warning ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }

  Widget _signal(ProjectorNode node, ColorScheme colors) {
    final online =
        node.connectionStatus == ConnectionStatus.connected ||
        node.connectionStatus == ConnectionStatus.unprotected;
    final raw = node.signal.trim();
    final label = !online || raw.isEmpty || raw == '-'
        ? 'SIGNAL UNKNOWN'
        : node.powerStatus == PowerStatus.standby
        ? '—'
        : raw;
    final format = _videoFormat.firstMatch(label);
    final display = format == null
        ? label
        : '${format[1]}×${format[2]} · ${format[3]} Hz';
    final lost = label == 'NO SIGNAL' || label.startsWith('PARTIAL SIGNAL');
    return Tooltip(
      message: node.input == '-' ? display : '${node.input} · $display',
      child: Text(
        display,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: lost ? colors.error : colors.onSurfaceVariant,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final group = widget.group;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isSelected = ref.watch(
      selectionProvider.select((ids) => ids.contains(node.id)),
    );

    // Status colors
    final powerColor = switch (node.powerStatus) {
      PowerStatus.on => Colors.green,
      PowerStatus.standby => Colors.red,
      PowerStatus.warmingUp || PowerStatus.coolingDown => Colors.amber,
      PowerStatus.unknown => Colors.grey,
    };
    final shutterColor = node.shutterStatus == ShutterStatus.open
        ? Colors.green
        : Colors.red;
    final connectionColor = switch (node.connectionStatus) {
      ConnectionStatus.connected => Colors.green,
      ConnectionStatus.unprotected => Colors.green,
      ConnectionStatus.unauthorized => Colors.amber,
      ConnectionStatus.offline => Colors.red,
      ConnectionStatus.reconnecting => Colors.amber,
    };

    // Zoom changes rescale left/top just like a real position change would,
    // but should snap instantly rather than ease like an actual drag-snap
    // correction — otherwise every card visibly "jumps" on every zoom step.
    final zoomChanged = widget.zoom != _lastZoom;
    _lastZoom = widget.zoom;

    return AnimatedPositioned(
      duration: (widget.isDragging || zoomChanged)
          ? Duration.zero
          : const Duration(milliseconds: 130),
      curve: Curves.easeOut,
      left: node.x * widget.zoom,
      top: node.y * widget.zoom,
      child: Transform.scale(
        scale: widget.zoom,
        alignment: Alignment.topLeft,
        child: MenuAnchor(
          controller: _menuController,
          consumeOutsideTap: true,
          menuChildren: [
            MenuItemButton(
              onPressed: () => _closeAndRun(widget.onEdit),
              leadingIcon: const Icon(Icons.edit_outlined),
              child: const Text('Edit'),
            ),
            MenuItemButton(
              onPressed: () => _closeAndRun(widget.onBrightnessControl),
              leadingIcon: const Icon(Icons.brightness_6),
              child: const Text('Brightness Control'),
            ),
            MenuItemButton(
              onPressed: () => _closeAndRun(widget.onColorCorrection),
              leadingIcon: const Icon(Icons.tune),
              child: const Text('Color Correction'),
            ),
            MenuItemButton(
              onPressed: () => _closeAndRun(widget.onGeometryCorrection),
              leadingIcon: const Icon(Icons.grid_4x4_outlined),
              child: const Text('Geometry Correction'),
            ),
            MenuItemButton(
              onPressed: () => _closeAndRun(() {
                final url = 'http://${node.ipAddress}';
                if (Platform.isWindows) {
                  Process.run('cmd', ['/c', 'start', url]);
                } else if (Platform.isMacOS) {
                  Process.run('open', [url]);
                } else if (Platform.isLinux) {
                  Process.run('xdg-open', [url]);
                }
              }),
              leadingIcon: const Icon(Icons.open_in_browser),
              child: const Text('Open in Browser'),
            ),
            const Divider(height: 1),
            MenuItemButton(
              onPressed: widget.onSelectGroup != null
                  ? () => _closeAndRun(widget.onSelectGroup!)
                  : null,
              leadingIcon: const Icon(Icons.select_all),
              child: const Text('Select in Group'),
            ),
            SubmenuButton(
              menuChildren: widget.buildGroupMenuItems(),
              leadingIcon: const Icon(Icons.workspaces_outlined),
              child: const Text('Assign to Group'),
            ),
            const Divider(height: 1),
            MenuItemButton(
              onPressed: () => _closeAndRun(widget.onDelete),
              leadingIcon: Builder(
                builder: (context) => Icon(
                  Icons.delete_outline,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
              child: Builder(
                builder: (context) => Text(
                  'Delete',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          ],
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _isHovered = true),
            onExit: (_) => setState(() => _isHovered = false),
            child: GestureDetector(
              onTap: widget.onTap,
              onPanDown: widget.onPanDown,
              onPanUpdate: widget.onPanUpdate,
              onPanEnd: widget.onPanEnd,
              onPanCancel: widget.onPanCancel,
              onSecondaryTapUp: (details) {
                _menuController.open(
                  position: details.localPosition * widget.zoom,
                );
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: projectorCardWidth,
                    height: projectorCardHeight,
                    padding: EdgeInsets.all(isSelected ? 0 : 1),
                    decoration: BoxDecoration(
                      color: colorScheme.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isSelected
                            ? colorScheme.primary
                            : (_isHovered
                                  ? colorScheme.primary.withValues(alpha: 0.85)
                                  : colorScheme.outline),
                        width: isSelected ? 2 : 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.1),
                          blurRadius: 4,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Top Bar with optional group color stripe overlaid
                        Stack(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHighest,
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(7),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.power_settings_new,
                                    size: 14,
                                    color: powerColor,
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.visibility,
                                    size: 14,
                                    color: shutterColor,
                                  ),
                                  const SizedBox(width: 4),
                                  if (node.errors != 'NO ERRORS' &&
                                      node.errors != '-' &&
                                      !node.errors.startsWith('N/A') &&
                                      !node.errors.startsWith('UNAVAILABLE'))
                                    const Icon(
                                      Icons.warning_amber_rounded,
                                      size: 14,
                                      color: Colors.orange,
                                    ),
                                  const Spacer(),
                                  if (node.connectionStatus ==
                                      ConnectionStatus.unauthorized)
                                    const Icon(
                                      Icons.lock_outline,
                                      size: 12,
                                      color: Colors.amber,
                                    ),
                                  if (node.connectionStatus ==
                                      ConnectionStatus.unprotected)
                                    const Icon(
                                      Icons.lock_open,
                                      size: 12,
                                      color: Colors.blue,
                                    ),
                                  const SizedBox(width: 4),
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: connectionColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Group color stripe overlay
                            if (group != null)
                              Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: Container(
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: Color(group.color),
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(7),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              children: [
                                _lampDots(node),
                                const SizedBox(width: 4),
                                Expanded(child: _temperature(node)),
                              ],
                            ),
                          ),
                        ),
                        // Content area
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8.0,
                            vertical: 4.0,
                          ),
                          child: Tooltip(
                            message: node.effectiveModel,
                            child: Text(
                              node.name,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(
                            left: 8.0,
                            right: 8.0,
                            bottom: 3.0,
                          ),
                          child: Text(
                            node.ipAddress,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.textTheme.bodySmall?.color
                                  ?.withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 7),
                          child: _signal(node, colorScheme),
                        ),
                      ],
                    ),
                  ),
                  // Group label
                  if (group != null)
                    SizedBox(
                      width: projectorCardWidth,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          group.name,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Color(group.color),
                            fontSize: 9,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

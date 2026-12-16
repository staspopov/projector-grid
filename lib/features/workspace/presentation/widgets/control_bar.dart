import 'confirm_projector_command.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../../core/services/app_config_dir.dart';
import '../../domain/custom_command.dart';
import '../providers/custom_commands_provider.dart';
import '../providers/workspace_provider.dart';
import '../providers/selection_provider.dart';
import 'custom_command_dialog.dart';
import 'custom_tooltip.dart';
import 'christie_control_panel.dart';
import 'panasonic_input_selector.dart';
import 'projector_control_style.dart';
import 'projector_pattern_grid.dart';
import 'panasonic_readback.dart';
import 'projector_lens_step.dart';
import '../../../../core/services/panasonic_controls.dart';
import '../../domain/projector_node.dart';

class ControlBar extends ConsumerStatefulWidget {
  const ControlBar({super.key});

  @override
  ConsumerState<ControlBar> createState() => _ControlBarState();
}

class _ControlBarState extends ConsumerState<ControlBar> {
  // ── Constants ────────────────────────────────────────────────────────────
  static const double _barWidth = 320;
  static const double _spacingXs = 4;
  static const double _spacingSm = 8;
  static const double _spacingMd = 16;
  static const double _spacingLg = 24;

  // ── State ─────────────────────────────────────────────────────────────────
  bool _isSending = false;
  final List<String?> _favorites = List.filled(4, null);

  // ── Data ──────────────────────────────────────────────────────────────────
  static const Map<String, String> _testPatternIcons = {
    'OTS:01': 'assets/icons/test_patterns/tp_white.svg',
    'OTS:02': 'assets/icons/test_patterns/tp_black.svg',
    'OTS:22': 'assets/icons/test_patterns/tp_red.svg',
    'OTS:23': 'assets/icons/test_patterns/tp_green.svg',
    'OTS:24': 'assets/icons/test_patterns/tp_blue.svg',
    'OTS:28': 'assets/icons/test_patterns/tp_cyan.svg',
    'OTS:29': 'assets/icons/test_patterns/tp_magenta.svg',
    'OTS:30': 'assets/icons/test_patterns/tp_yellow.svg',
    'OTS:05': 'assets/icons/test_patterns/tp_window.svg',
    'OTS:06': 'assets/icons/test_patterns/tp_reversed_window.svg',
    'OTS:08': 'assets/icons/test_patterns/tp_colorbar_vert.svg',
    'OTS:51': 'assets/icons/test_patterns/tp_colorbar_horiz.svg',
    'OTS:78': 'assets/icons/test_patterns/tp_focus.svg',
    'OTS:59': 'assets/icons/test_patterns/tp_aspect_frame.svg',
    'OTS:07': 'assets/icons/test_patterns/tp_crosshatch.svg',
    'OTS:70': 'assets/icons/test_patterns/tp_crosshatch_red.svg',
    'OTS:71': 'assets/icons/test_patterns/tp_crosshatch_green.svg',
    'OTS:72': 'assets/icons/test_patterns/tp_crosshatch_blue.svg',
    'OTS:73': 'assets/icons/test_patterns/tp_crosshatch_cyan.svg',
    'OTS:74': 'assets/icons/test_patterns/tp_crosshatch_magenta.svg',
    'OTS:75': 'assets/icons/test_patterns/tp_crosshatch_yellow.svg',
    'OTS:87': 'assets/icons/test_patterns/tp_circle.svg',
  };

  static const Map<String, String> _testPatternOptions = {
    'OTS:00': 'Off',
    'OTS:11': 'Convergence',
    'OTS:32': 'Focus 0%',
    'OTS:33': 'Focus 50%',
    'OTS:34': 'Focus 100%',
    'OTS:A1': 'User Pattern 1',
    'OTS:A2': 'User Pattern 2',
    'OTS:A3': 'User Pattern 3',
    'OTS:A4': 'User Pattern 4',
    'OTS:01': 'White',
    'OTS:02': 'Black',
    'OTS:22': 'Red',
    'OTS:23': 'Green',
    'OTS:24': 'Blue',
    'OTS:28': 'Cyan',
    'OTS:29': 'Magenta',
    'OTS:30': 'Yellow',
    'OTS:05': 'Window',
    'OTS:06': 'Reversed Window',
    'OTS:08': 'Color Bar Vert',
    'OTS:51': 'Color Bar Horiz',
    'OTS:78': 'Focus',
    // 'OTS:32': 'Focus (Level 0%)',
    // 'OTS:33': 'Focus (Level 50%)',
    // 'OTS:34': 'Focus (Level 100%)',
    'OTS:59': 'Aspect Frame',
    'OTS:07': 'Cross Hatch',
    'OTS:70': 'Cross Hatch Red',
    'OTS:71': 'Cross Hatch Green',
    'OTS:72': 'Cross Hatch Blue',
    'OTS:73': 'Cross Hatch Cyan',
    'OTS:74': 'Cross Hatch Magenta',
    'OTS:75': 'Cross Hatch Yellow',
    'OTS:87': 'Circle',
  };

  static const Map<String, String> _pictureModeOptions = {
    'VPM:DYN': 'Dynamic',
    'VPM:NAT': 'Natural',
    'VPM:STD': 'Standard',
    'VPM:CIN': 'Cinema',
    'VPM:GRA': 'Graphic',
    'VPM:DIC': 'DICOM Sim.',
    'VPM:USR': 'User',
  };

  static const Map<String, String> _startupLogoOptions = {
    'MLO:0': 'Off',
    'MLO:1': 'User Logo',
    'MLO:2': 'Default Logo',
  };

  static const Map<String, String> _projectionMethodOptions = {
    'OIL:0': 'Front / Desk',
    'OIL:1': 'Rear / Desk',
    'OIL:2': 'Front / Ceiling',
    'OIL:3': 'Rear / Ceiling',
    'OIL:4': 'Front / Auto',
    'OIL:5': 'Rear / Auto',
  };

  static const Map<String, String> _shutterFadeInOptions = {
    'VXX:SEFS1=0.0': '0.0s (OFF)',
    'VXX:SEFS1=0.5': '0.5s',
    'VXX:SEFS1=1.0': '1.0s',
    'VXX:SEFS1=1.5': '1.5s',
    'VXX:SEFS1=2.0': '2.0s',
    'VXX:SEFS1=2.5': '2.5s',
    'VXX:SEFS1=3.0': '3.0s',
    'VXX:SEFS1=3.5': '3.5s',
    'VXX:SEFS1=4.0': '4.0s',
    'VXX:SEFS1=5.0': '5.0s',
    'VXX:SEFS1=7.0': '7.0s',
    'VXX:SEFS1=10.0': '10.0s',
  };

  static const Map<String, String> _shutterFadeOutOptions = {
    'VXX:SEFS2=0.0': '0.0s (OFF)',
    'VXX:SEFS2=0.5': '0.5s',
    'VXX:SEFS2=1.0': '1.0s',
    'VXX:SEFS2=1.5': '1.5s',
    'VXX:SEFS2=2.0': '2.0s',
    'VXX:SEFS2=2.5': '2.5s',
    'VXX:SEFS2=3.0': '3.0s',
    'VXX:SEFS2=3.5': '3.5s',
    'VXX:SEFS2=4.0': '4.0s',
    'VXX:SEFS2=5.0': '5.0s',
    'VXX:SEFS2=7.0': '7.0s',
    'VXX:SEFS2=10.0': '10.0s',
  };

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _loadFavorites();
  }

  // ── Favorites persistence ─────────────────────────────────────────────────

  static String get _favoritesFilePath =>
      appConfigFilePath('test_pattern_favorites.json');

  void _loadFavorites() {
    try {
      final file = File(_favoritesFilePath);
      if (!file.existsSync()) return;
      final list = jsonDecode(file.readAsStringSync()) as List<dynamic>;
      for (int i = 0; i < 4 && i < list.length; i++) {
        final val = list[i];
        if (val is String && _testPatternOptions.containsKey(val)) {
          _favorites[i] = val;
        }
      }
    } catch (_) {}
  }

  void _saveFavorites() {
    try {
      final file = File(_favoritesFilePath);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(_favorites));
    } catch (_) {}
  }

  Future<void> _favoriteMenu(String command, TapDownDetails details) async {
    final pinned = _favorites.contains(command);
    final slot = pinned
        ? _favorites.indexOf(command)
        : _favorites.indexOf(null);
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final point = overlay.globalToLocal(details.globalPosition);
    final selected = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromSize(point & Size.zero, overlay.size),
      items: [
        PopupMenuItem(
          value: true,
          enabled: slot >= 0,
          child: Text(
            pinned
                ? 'Remove favourite'
                : slot >= 0
                ? 'Add to favourites'
                : 'Favourites are full',
          ),
        ),
      ],
    );
    if (!mounted || selected != true || slot < 0) return;
    setState(() => _favorites[slot] = pinned ? null : command);
    _saveFavorites();
  }

  Future<bool> _moveLens(List<ProjectorNode> nodes, String cmd) async {
    if (_isSending) return false;
    _isSending = true;
    try {
      return await ref
          .read(workspaceProvider.notifier)
          .movePanasonicLens(nodes, cmd);
    } finally {
      _isSending = false;
    }
  }

  Future<void> _igniteFourLamps() async {
    final controller = TextEditingController();
    final servicePassword = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start four-lamp mode'),
        content: TextField(
          controller: controller,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Service password',
            helperText: 'Used only for this operation and not saved',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Start'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (servicePassword == null || !mounted) return;
    await ref
        .read(workspaceProvider.notifier)
        .igniteSelected(servicePassword: servicePassword);
  }

  // ── Widget helpers ────────────────────────────────────────────────────────

  Widget _buildGroupHeader(String title, IconData icon) =>
      ProjectorControlSection(title, icon);

  Widget _buildCommandPair(
    String label1,
    String cmd1,
    String label2,
    String cmd2, {
    required bool enabled,
    required IconData icon1,
    required IconData icon2,
    bool active1 = false,
    bool active2 = false,
  }) => Row(
    children: [
      Expanded(
        child: ProjectorControlButton(
          label1,
          icon1,
          enabled ? () => sendSelectedCommand(context, ref, cmd1) : null,
          active: active1,
        ),
      ),
      const SizedBox(width: _spacingSm),
      Expanded(
        child: ProjectorControlButton(
          label2,
          icon2,
          enabled ? () => sendSelectedCommand(context, ref, cmd2) : null,
          active: active2,
        ),
      ),
    ],
  );

  Widget _lens(List<ProjectorNode> nodes, bool enabled) {
    final selectionKey = Object.hashAll(
      nodes.map(
        (node) => Object.hash(
          node.id,
          node.ipAddress,
          node.port,
          node.login,
          node.password,
          node.powerStatus,
          node.connectionStatus,
        ),
      ),
    );
    const coarseFirst = ['fast', 'normal', 'slow'];
    const fineFirst = ['slow', 'normal', 'fast'];

    Widget arrow(
      String direction,
      String speed,
      int axis,
      int sign,
      String label,
    ) {
      final step = switch (speed) {
        'fast' => 2,
        'normal' => 1,
        _ => 0,
      };
      final command = 'VXX:LNSI$axis=+00${step}0$sign';
      return ProjectorLensStep(
        key: ValueKey((selectionKey, command)),
        direction: direction,
        speed: speed,
        label:
            '$label ${switch (speed) {
              'slow' => 'fine',
              'fast' => 'coarse',
              _ => 'normal',
            }}',
        enabled: enabled,
        onStep: () => _moveLens(nodes, command),
      );
    }

    Widget adjustment(int axis, String label) => Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final speed in coarseFirst)
          arrow('left', speed, axis, 1, '$label decrease'),
        const SizedBox(width: 24),
        for (final speed in fineFirst)
          arrow('right', speed, axis, 0, '$label increase'),
      ],
    );

    final lensTypes = {
      for (final node in nodes)
        node.id: panasonicLensTypes(node.effectiveModel),
    };
    return ListView(
      padding: const EdgeInsets.all(_spacingMd),
      children: [
        ProjectorControlSection(
          'Lens shift',
          Icons.open_with,
          trailing: nodes.length > 1 ? 'All selected' : null,
        ),
        const Text(
          'Fine / normal / coarse · hold to repeat',
          style: TextStyle(fontSize: 11),
        ),
        const SizedBox(height: 12),
        Center(
          child: Column(
            children: [
              for (final speed in coarseFirst) arrow('up', speed, 3, 0, 'Up'),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final speed in coarseFirst)
                    arrow('left', speed, 2, 1, 'Left'),
                  const SizedBox(width: 24),
                  for (final speed in fineFirst)
                    arrow('right', speed, 2, 0, 'Right'),
                ],
              ),
              for (final speed in fineFirst) arrow('down', speed, 3, 1, 'Down'),
            ],
          ),
        ),
        const ProjectorControlSection('Focus', Icons.center_focus_strong),
        adjustment(4, 'Focus'),
        const ProjectorControlSection('Zoom', Icons.zoom_in),
        adjustment(5, 'Zoom'),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: ProjectorControlButton(
                'Home',
                Icons.filter_center_focus,
                enabled
                    ? () =>
                          sendSelectedCommand(context, ref, 'VXX:LNSI1=+00001')
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ProjectorControlButton(
                'Calibration',
                Icons.tune,
                enabled
                    ? () =>
                          sendSelectedCommand(context, ref, 'VXX:LNSI0=+00001')
                    : null,
              ),
            ),
          ],
        ),
        if (lensTypes.values.every((options) => options.isNotEmpty)) ...[
          const SizedBox(height: 18),
          _PanasonicSettingRow(
            key: ValueKey(selectionKey),
            title: 'Set Lens Type',
            options: lensTypes,
            enabled: enabled,
            send: (commands) async {
              final api = ref.read(workspaceProvider.notifier);
              await Future.wait(
                commands.values.toSet().map(
                  (command) => api.sendCommandToConfirmedNodes(
                    nodes
                        .where((node) => commands[node.id] == command)
                        .toList(),
                    command,
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _patterns(
    List<ProjectorNode> nodes,
    bool enabled,
  ) => PanasonicReadback(
    nodes: nodes,
    queries: const ['QTS'],
    interval: const Duration(seconds: 5),
    builder: (readings, busy, refresh, send) {
      const optional = {'11', '32', '33', '34', 'A1', 'A2', 'A3', 'A4'};
      final fallback = _testPatternOptions.keys
          .map((command) => command.substring(4))
          .where((code) => !optional.contains(code))
          .toSet();
      final available = _testPatternOptions.keys.where((command) {
        final code = command.substring(4);
        return nodes.every(
          (node) =>
              (documentedPanasonicPatterns(node.effectiveModel) ?? fallback)
                  .contains(code),
        );
      }).toSet();
      final order = [
        'OTS:00',
        ..._favorites.whereType<String>().where(available.contains),
        ...available,
      ].toSet();
      String? reported(ProjectorNode node) {
        final value = readings[node.id]?['QTS'];
        return value?.toUpperCase().padLeft(2, '0');
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: ProjectorControlSection('Test Patterns', Icons.grid_on),
              ),
              IconButton(
                onPressed: busy ? null : refresh,
                tooltip: 'Refresh test pattern',
                icon: const Icon(Icons.refresh, size: 18),
              ),
            ],
          ),
          ProjectorPatternGrid(
            patterns: [
              for (final command in order)
                (
                  label: _testPatternOptions[command]!,
                  preview: _patternPreview(command),
                  active: nodes.every(
                    (node) => reported(node) == command.substring(4),
                  ),
                  onPressed: !enabled || busy
                      ? null
                      : () {
                          send({for (final node in nodes) node.id: command});
                        },
                  onSecondaryTapDown: command == 'OTS:00'
                      ? null
                      : (details) => _favoriteMenu(command, details),
                ),
            ],
          ),
        ],
      );
    },
  );

  Widget _patternPreview(String command) {
    final asset = _testPatternIcons[command];
    if (asset != null) return SvgPicture.asset(asset, width: 24, height: 20);
    return Icon(command == 'OTS:00' ? Icons.block : Icons.pattern, size: 20);
  }

  Widget _settingsReadback(List<ProjectorNode> nodes) {
    const settings = [
      ('Picture Mode', 'QPM', _pictureModeOptions),
      ('Startup Logo', 'QLO', _startupLogoOptions),
      ('Projection Method', 'QSP', _projectionMethodOptions),
      ('Fade In', 'QVX:SEFS1', _shutterFadeInOptions),
      ('Fade Out', 'QVX:SEFS2', _shutterFadeOutOptions),
    ];
    return PanasonicReadback(
      nodes: nodes,
      queries: ['QBC', for (final (_, query, _) in settings) query],
      interval: const Duration(seconds: 15),
      builder: (readings, busy, refresh, send) {
        final targetKey = nodes.map((node) => node.id).join('|');
        final backCommands = {
          for (final node in nodes)
            node.id: {
              for (final option in panasonicBackColors(
                node.effectiveModel,
              ).entries)
                'OBC:${option.key}': option.value,
            },
        };
        return Column(
          children: [
            Row(
              children: [
                const Expanded(
                  child: ProjectorControlSection(
                    'Settings',
                    Icons.settings_outlined,
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh settings',
                  onPressed: busy ? null : refresh,
                  icon: const Icon(Icons.refresh, size: 18),
                ),
              ],
            ),
            _PanasonicSettingRow(
              key: ValueKey(('QBC', targetKey)),
              title: 'Back Color',
              current: {
                for (final node in nodes)
                  node.id: _reportedCommand('OBC:', readings[node.id]?['QBC']),
              },
              options: backCommands,
              enabled: !busy,
              send: send,
            ),
            for (final (label, query, options) in settings)
              _PanasonicSettingRow(
                key: ValueKey((query, targetKey)),
                title: label,
                current: {
                  for (final node in nodes)
                    node.id: _reportedCommand(
                      query.startsWith('QVX:')
                          ? 'VXX:'
                          : '${options.keys.first.split(':').first}:',
                      readings[node.id]?[query],
                    ),
                },
                options: {for (final node in nodes) node.id: options},
                enabled: !busy,
                send: send,
              ),
          ],
        );
      },
    );
  }

  String? _reportedCommand(String prefix, String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return raw.startsWith(prefix) ? raw : '$prefix$raw';
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectionProvider);
    final nodes = ref
        .watch(workspaceProvider)
        .where((n) => selected.contains(n.id))
        .toList();
    if (nodes.isEmpty) return const SizedBox.shrink();
    if (nodes.any((n) => n.brand == ProjectorBrand.christie)) {
      return ChristieControlBar(nodes: nodes);
    }
    bool online(ProjectorNode node) =>
        node.connectionStatus == ConnectionStatus.connected ||
        node.connectionStatus == ConnectionStatus.unprotected;
    final hasSelection = nodes.any(online);
    final node = nodes.singleOrNull;

    return Container(
      width: _barWidth,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          left: BorderSide(
            color: Theme.of(context).dividerColor.withValues(alpha: 0.2),
          ),
        ),
      ),
      child: DefaultTabController(
        length: 4,
        child: Column(
          children: [
            ProjectorControlHeader(brand: 'Panasonic', count: nodes.length),
            if (node != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 7,
                      color: online(node) ? Colors.green : Colors.grey,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${node.name}\n${node.ipAddress}',
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              height: 38,
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const TabBar(
                labelPadding: EdgeInsets.zero,
                tabs: [
                  Tab(text: 'General'),
                  Tab(text: 'Lens'),
                  Tab(text: 'Settings'),
                  Tab(text: 'Custom'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  // ── General Tab ──────────────────────────────────────────
                  ListView(
                    padding: const EdgeInsets.all(_spacingMd),
                    children: [
                      // Power
                      _buildGroupHeader('Power', Icons.power_settings_new),
                      _buildCommandPair(
                        'On',
                        'PON',
                        'Standby',
                        'POF',
                        icon1: Icons.power_settings_new,
                        icon2: Icons.power_off_outlined,
                        active1: nodes.every(
                          (n) => online(n) && n.powerStatus == PowerStatus.on,
                        ),
                        active2: nodes.every(
                          (n) =>
                              online(n) && n.powerStatus == PowerStatus.standby,
                        ),
                        enabled: hasSelection,
                      ),
                      const SizedBox(height: _spacingSm),
                      if (nodes.every((node) => !node.isPanasonicLaser))
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: hasSelection ? _igniteFourLamps : null,
                            icon: const Icon(Icons.lightbulb_outline),
                            label: const Text('Start 4 lamps / finish reset'),
                          ),
                        ),
                      const SizedBox(height: _spacingMd),

                      // Shutter
                      _buildGroupHeader('Shutter', Icons.visibility_outlined),
                      _buildCommandPair(
                        'Open',
                        'OSH:0',
                        'Close',
                        'OSH:1',
                        icon1: Icons.visibility_outlined,
                        icon2: Icons.visibility_off_outlined,
                        active1: nodes.every(
                          (n) =>
                              online(n) &&
                              n.shutterStatus == ShutterStatus.open,
                        ),
                        active2: nodes.every(
                          (n) =>
                              online(n) &&
                              n.shutterStatus == ShutterStatus.closed,
                        ),
                        enabled: hasSelection,
                      ),
                      const SizedBox(height: _spacingMd),

                      // OSD
                      _buildGroupHeader('OSD', Icons.subtitles_outlined),
                      _buildCommandPair(
                        'On',
                        'OOS:1',
                        'Off',
                        'OOS:0',
                        icon1: Icons.subtitles_outlined,
                        icon2: Icons.subtitles_off_outlined,

                        enabled: hasSelection,
                      ),
                      const SizedBox(height: _spacingMd),

                      PanasonicInputSelector(nodes: nodes),
                      const SizedBox(height: _spacingMd),

                      _patterns(nodes, hasSelection),
                      const SizedBox(height: _spacingLg),
                    ],
                  ),

                  _lens(nodes, hasSelection),

                  // ── System Tab ───────────────────────────────────────────
                  ListView(
                    padding: const EdgeInsets.all(_spacingMd),
                    children: [
                      _settingsReadback(nodes),
                      const SizedBox(height: _spacingMd),
                      // Quad Pixel Drive
                      if (nodes.every((node) => !node.isRz21k)) ...[
                        _buildGroupHeader('Quad Pixel Drive', Icons.grid_4x4),
                        _buildCommandPair(
                          'On',
                          'VXX:QPDI1=+00001',
                          'Off',
                          'VXX:QPDI1=+00000',
                          icon1: Icons.check,
                          icon2: Icons.close,

                          enabled: hasSelection,
                        ),
                      ],
                      const SizedBox(height: _spacingLg),
                    ],
                  ),

                  // ── Custom Tab ───────────────────────────────────────────
                  _CustomCommandsTab(hasSelection: hasSelection),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Custom Commands Tab ───────────────────────────────────────────────────────

class _CustomCommandsTab extends ConsumerWidget {
  final bool hasSelection;

  const _CustomCommandsTab({required this.hasSelection});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final commands = ref.watch(customCommandsProvider);
    final notifier = ref.read(customCommandsProvider.notifier);

    return Column(
      children: [
        if (commands.isEmpty)
          Expanded(
            child: Center(
              child: Text(
                'No custom commands yet',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.only(bottom: 8),
              buildDefaultDragHandles: false,
              itemCount: commands.length,
              onReorder: notifier.reorder,
              itemBuilder: (context, index) {
                final cmd = commands[index];
                return _CustomCommandTile(
                  key: ValueKey(cmd.id),
                  index: index,
                  command: cmd,
                  hasSelection: hasSelection,
                  onRun: () => sendSelectedCommand(context, ref, cmd.command),
                  onEdit: () => showDialog(
                    context: context,
                    builder: (_) => CustomCommandDialog(existing: cmd),
                  ),
                  onDelete: () => showDialog(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('Delete Command'),
                      content: Text(
                        'Are you sure you want to delete "${cmd.name}"?',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () {
                            notifier.remove(cmd.id);
                            Navigator.of(context).pop();
                          },
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Command'),
              onPressed: () => showDialog(
                context: context,
                builder: (_) => const CustomCommandDialog(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CustomCommandTile extends StatelessWidget {
  final int index;
  final CustomCommand command;
  final bool hasSelection;
  final VoidCallback onRun;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _CustomCommandTile({
    super.key,
    required this.index,
    required this.command,
    required this.hasSelection,
    required this.onRun,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          // Drag handle — functional via ReorderableDragStartListener
          ReorderableDragStartListener(
            index: index,
            child: Icon(
              Icons.drag_handle,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant
                  .withValues(alpha: 0.5),
            ),
          ),
          const SizedBox(width: 8),
          // Name + command
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  command.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  command.command,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          // Actions
          SizedBox(
            height: 28,
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                textStyle: const TextStyle(fontSize: 12),
              ),
              onPressed: hasSelection ? onRun : null,
              child: const Text('Run'),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            iconSize: 16,
            onPressed: onEdit,
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            iconSize: 16,
            onPressed: onDelete,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class _PanasonicSettingRow extends StatefulWidget {
  const _PanasonicSettingRow({
    super.key,
    required this.title,
    this.current,
    required this.options,
    required this.enabled,
    required this.send,
  });

  final String title;
  final Map<String, String?>? current;
  final Map<String, Map<String, String>> options;
  final bool enabled;
  final Future<void> Function(Map<String, String>) send;

  @override
  State<_PanasonicSettingRow> createState() => _PanasonicSettingRowState();
}

class _PanasonicSettingRowState extends State<_PanasonicSettingRow> {
  String? _draft;
  bool _sending = false;

  @override
  Widget build(BuildContext context) {
    final choices = widget.options.values.first.values.toSet();
    for (final options in widget.options.values.skip(1)) {
      choices.retainAll(options.values);
    }
    final reported = widget.current?.entries.map((entry) {
      final code = entry.value;
      if (code == null) return null;
      return widget.options[entry.key]?[code] ?? 'Code ${code.split(':').last}';
    }).toSet();
    final pending = choices.contains(_draft) ? _draft : null;
    final value = reported == null
        ? 'Select lens type'
        : reported.contains(null)
        ? 'Unavailable'
        : reported.length == 1
        ? reported.single!
        : 'Mixed';
    final enabled = widget.enabled && !_sending;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  isDense: true,
                  isExpanded: true,
                  hint: Text(value),
                  value: pending ?? (choices.contains(value) ? value : null),
                  items: [
                    for (final label in choices)
                      DropdownMenuItem(value: label, child: Text(label)),
                  ],
                  onChanged: enabled
                      ? (label) => setState(() => _draft = label)
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed:
                    !widget.enabled || pending == null || pending == value
                    ? null
                    : () async {
                        final commands = {
                          for (final item in widget.options.entries)
                            item.key: item.value.entries
                                .firstWhere((option) => option.value == pending)
                                .key,
                        };
                        setState(() => _sending = true);
                        try {
                          await widget.send(commands);
                        } finally {
                          if (mounted) {
                            setState(() {
                              _sending = false;
                              _draft = null;
                            });
                          }
                        }
                      },
                child: const Text('Set'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

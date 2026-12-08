import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/project_provider.dart';
import '../widgets/shared_monitoring.dart';
import '../widgets/top_menu_bar.dart';

class ProjectsScreen extends ConsumerStatefulWidget {
  const ProjectsScreen({
    super.key,
    required this.onOpen,
    required this.canResume,
  });
  final VoidCallback onOpen;
  final bool canResume;

  @override
  ConsumerState<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends ConsumerState<ProjectsScreen> {
  RawDatagramSocket? _socket;
  Timer? _expiry;
  final _hosts = <String, (String, String, int, DateTime)>{};
  bool _discoveryUnavailable = false;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _listen();
    _expiry = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_hosts.values.any(_expired))
        setState(() => _hosts.removeWhere((_, host) => _expired(host)));
    });
  }

  bool _expired((String, String, int, DateTime) host) =>
      DateTime.now().difference(host.$4) > const Duration(seconds: 7);

  Future<void> _listen() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
      );
      if (!mounted) {
        socket.close();
        return;
      }
      _socket = socket;
      var joined = false;
      for (final interface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      )) {
        if (!mounted) return;
        try {
          socket.joinMulticast(discoveryGroup, interface);
          joined = true;
        } catch (_) {}
      }
      if (!joined) socket.joinMulticast(discoveryGroup);
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read || !mounted) return;
          Datagram? packet;
          while ((packet = socket.receive()) != null) {
            final datagram = packet!;
            if (datagram.data.length > 1500) continue;
            try {
              final data = jsonDecode(utf8.decode(datagram.data));
              if (data is! Map || data['protocol'] != 'ProjectorGrid/1')
                continue;
              final title = data['project'],
                  machine = data['host'],
                  count = data['count'];
              if (title is! String ||
                  machine is! String ||
                  count is! int ||
                  count < 0)
                continue;
              setState(
                () => _hosts[datagram.address.address] = (
                  title,
                  machine,
                  count,
                  DateTime.now(),
                ),
              );
            } catch (_) {}
          }
        },
        onError: (Object _) {
          if (mounted) setState(() => _discoveryUnavailable = true);
        },
      );
    } catch (_) {
      if (mounted) setState(() => _discoveryUnavailable = true);
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _socket?.close();
    super.dispose();
  }

  Future<void> _open(Future<bool> Function() action) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      if (await TopMenuBar.confirmUnsavedChanges(context, ref) && mounted) {
        final opened = await action();
        if (mounted && opened) widget.onOpen();
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectStateProvider);
    final controller = ref.read(projectStateProvider.notifier);
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1050),
        child: ListView(
          padding: const EdgeInsets.all(32),
          children: [
            Row(
              children: [
                const Icon(Icons.grid_view_rounded, size: 32),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Projects',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
                if (widget.canResume)
                  TextButton.icon(
                    onPressed: _opening ? null : widget.onOpen,
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Back to project'),
                  ),
              ],
            ),
            const SizedBox(height: 26),
            LayoutBuilder(
              builder: (context, constraints) {
                final local = _panel('Recent Projects', Icons.folder_outlined, [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _opening
                            ? null
                            : () => _open(() async {
                                controller.newProject();
                                return true;
                              }),
                        child: const Text('New Project'),
                      ),
                      OutlinedButton(
                        onPressed: _opening
                            ? null
                            : () => _open(controller.pickAndOpenProject),
                        child: const Text('Open File…'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (projects.recentProjects.isEmpty)
                    const Text('No recent projects yet.'),
                  for (final path in projects.recentProjects)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(projectDisplayName(path)),
                      subtitle: Text(
                        path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: _opening
                          ? null
                          : () => _open(() async {
                              await controller.openProject(path);
                              return mounted &&
                                  ref
                                          .read(projectStateProvider)
                                          .currentFilePath ==
                                      path;
                            }),
                    ),
                ]);
                final lan = _panel('Available on LAN', Icons.lan_outlined, [
                  OutlinedButton(
                    onPressed: () => joinSharedProject(context, ref),
                    child: const Text('Connect by IP…'),
                  ),
                  const SizedBox(height: 12),
                  if (_hosts.isEmpty)
                    Text(
                      _discoveryUnavailable
                          ? 'Discovery unavailable. Connect by IP.'
                          : 'No hosted projects found yet.',
                    ),
                  for (final entry in _hosts.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(entry.value.$1),
                      subtitle: Text(
                        '${entry.value.$2} · ${entry.key} · ${entry.value.$3} projectors',
                      ),
                      trailing: TextButton(
                        onPressed: () =>
                            joinSharedProject(context, ref, host: entry.key),
                        child: const Text('Join'),
                      ),
                    ),
                ]);
                return constraints.maxWidth < 650
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [local, const SizedBox(height: 16), lan],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: local),
                          const SizedBox(width: 16),
                          Expanded(child: lan),
                        ],
                      );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _panel(String title, IconData icon, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    ),
  );
}

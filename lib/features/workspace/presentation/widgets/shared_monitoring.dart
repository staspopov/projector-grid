import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import '../../../../core/services/datagram_socket.dart';
import '../../domain/projector_node.dart';
import '../providers/workspace_provider.dart';
import '../providers/project_provider.dart';
import 'monitoring_table.dart';
import 'mobile_monitoring_page.dart';

String projectDisplayName(String? path) =>
    path
        ?.split(RegExp(r'[/\\]'))
        .last
        .replaceFirst(RegExp(r'\.pgrid$', caseSensitive: false), '') ??
    'Untitled Project';

const discoveryPort = 48173;
final discoveryGroup = InternetAddress('239.255.81.72');

Future<void> joinSharedProject(
  BuildContext context,
  WidgetRef ref, {
  String? host,
}) async {
  if (ref.read(workspaceProvider).isNotEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Open an empty project before joining to avoid polling projectors from this computer.',
        ),
      ),
    );
    return;
  }
  final connection =
      host ??
      await showDialog<String>(
        context: context,
        builder: (_) => _JoinDialog(host: host),
      );
  if (!context.mounted || connection == null) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _RemoteMonitoring(host: connection),
    ),
  );
}

class SharedMonitoring extends ConsumerStatefulWidget {
  const SharedMonitoring({super.key});
  @override
  ConsumerState<SharedMonitoring> createState() => _SharedMonitoringState();
}

class _SharedMonitoringState extends ConsumerState<SharedMonitoring> {
  static const port = 48172;
  HttpServer? _server;
  bool _starting = false;

  RawDatagramSocket? _advertiser;
  Timer? _announcements;

  void _stopAdvertising() {
    _announcements?.cancel();
    _advertiser?.close();
  }

  Future<void> _advertise(HttpServer server) async {
    try {
      final socket = await bindDatagram(InternetAddress.anyIPv4, 0);
      if (!mounted || _server != server) {
        socket.close();
        return;
      }
      _advertiser = socket;
      socket.multicastHops = 1;
      void announce() {
        final payload = utf8.encode(
          jsonEncode({
            'protocol': 'ProjectorGrid/1',
            'project': projectDisplayName(
              ref.read(projectStateProvider).currentFilePath,
            ),
            'host': Platform.localHostname,
            'count': ref.read(workspaceProvider).length,
          }),
        );
        try {
          socket.send(payload, discoveryGroup, discoveryPort);
        } on SocketException {}
      }

      _announcements = Timer.periodic(
        const Duration(seconds: 2),
        (_) => announce(),
      );
      announce();
    } on SocketException {
      // Direct connection by IP remains available.
    }
  }

  @override
  void dispose() {
    _stopAdvertising();
    _server?.close(force: true);
    super.dispose();
  }

  Future<void> _toggleHost() async {
    if (_server != null) {
      _stopAdvertising();
      final server = _server!;
      setState(() {
        _server = null;
      });
      await server.close(force: true);
      return;
    }
    setState(() => _starting = true);
    try {
      final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      if (!mounted) {
        await server.close(force: true);
        return;
      }
      server.listen((request) async {
        try {
          if (request.method == 'GET' && request.uri.path == '/') {
            request.response.headers.contentType = ContentType.html;
            request.response.headers.set('cache-control', 'no-store');
            request.response.headers.set(
              'content-security-policy',
              "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'",
            );
            request.response.write(mobileMonitoringPage);
          } else if (request.method != 'GET' ||
              request.uri.path != '/monitoring') {
            request.response.statusCode = HttpStatus.notFound;
          } else {
            final nodes = ref.read(workspaceProvider);
            request.response.headers.contentType = ContentType.json;
            request.response.headers.set('cache-control', 'no-store');
            request.response.write(jsonEncode(nodes.map(_encode).toList()));
          }
        } finally {
          await request.response.close();
        }
      });
      setState(() {
        _server = server;
      });
      unawaited(_advertise(server));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not start shared monitoring. Check port 48172.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _openShare() async {
    if (_server == null) await _toggleHost();
    if (!mounted || _server == null) return;
    final stop = await showDialog<bool>(
      context: context,
      builder: (_) => const _PhoneLinkDialog(port: port),
    );
    if (mounted && stop == true && _server != null) await _toggleHost();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: _starting ? null : _openShare,
    tooltip: _server == null ? 'Share Project' : 'Sharing on LAN',
    isSelected: _server != null,
    icon: const Icon(Icons.qr_code),
    selectedIcon: Icon(Icons.qr_code, color: Theme.of(context).colorScheme.primary),
  );
}

class _PhoneLinkDialog extends StatefulWidget {
  const _PhoneLinkDialog({required this.port});
  final int port;

  @override
  State<_PhoneLinkDialog> createState() => _PhoneLinkDialogState();
}

class _PhoneLinkDialogState extends State<_PhoneLinkDialog> {
  late final _addresses = NetworkInterface.list(type: InternetAddressType.IPv4)
      .then(
        (interfaces) => interfaces
            .expand((i) => i.addresses)
            .map((a) => a.address)
            .toSet()
            .toList(),
      );
  String? _selected;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Share Project'),
    content: SingleChildScrollView(
      child: FutureBuilder<List<String>>(
        future: _addresses,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final addresses = snapshot.data ?? const <String>[];
          if (addresses.isEmpty)
            return const Text('No local IPv4 address found.');
          final ip = _selected ?? addresses.first;
          final url = 'http://$ip:${widget.port}/';
          final qr = QrImage(
            QrCode.fromData(
              data: url,
              errorCorrectLevel: QrErrorCorrectLevel.M,
            ),
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (addresses.length > 1)
                DropdownButton<String>(
                  value: ip,
                  items: [
                    for (final address in addresses)
                      DropdownMenuItem(value: address, child: Text(address)),
                  ],
                  onChanged: (value) => setState(() => _selected = value),
                ),
              Semantics(
                label: 'QR code for mobile monitoring',
                child: CustomPaint(
                  size: const Size.square(220),
                  painter: _PhoneQrPainter(qr),
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(url),
              TextButton.icon(
                onPressed: () => Clipboard.setData(ClipboardData(text: url)),
                icon: const Icon(Icons.copy),
                label: const Text('Copy link'),
              ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Stop Sharing'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}

class _PhoneQrPainter extends CustomPainter {
  const _PhoneQrPainter(this.qr);
  final QrImage qr;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final unit = (size.width / (qr.moduleCount + 8)).floorToDouble();
    final offset = (size.width - unit * qr.moduleCount) / 2;
    final ink = Paint()..color = Colors.black;
    for (var y = 0; y < qr.moduleCount; y++) {
      for (var x = 0; x < qr.moduleCount; x++) {
        if (qr.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(offset + x * unit, offset + y * unit, unit, unit),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PhoneQrPainter oldDelegate) => oldDelegate.qr != qr;
}

class _JoinDialog extends StatefulWidget {
  const _JoinDialog({this.host});
  final String? host;
  @override
  State<_JoinDialog> createState() => _JoinDialogState();
}

class _JoinDialogState extends State<_JoinDialog> {
  late final _host = TextEditingController(text: widget.host);

  final _form = GlobalKey<FormState>();
  @override
  void dispose() {
    _host.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Join Project'),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _host,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Host IPv4 address'),
            validator: (value) =>
                InternetAddress.tryParse(value?.trim() ?? '')?.type ==
                    InternetAddressType.IPv4
                ? null
                : 'Enter a valid IPv4 address',
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate())
            Navigator.pop(context, _host.text.trim());
        },
        child: const Text('Join'),
      ),
    ],
  );
}

class _RemoteMonitoring extends StatefulWidget {
  const _RemoteMonitoring({required this.host});
  final String host;
  @override
  State<_RemoteMonitoring> createState() => _RemoteMonitoringState();
}

class _RemoteMonitoringState extends State<_RemoteMonitoring> {
  final _client = HttpClient()..findProxy = (_) => 'DIRECT';
  List<ProjectorNode> _nodes = const [];
  String _status = 'Connecting…';
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _client.close(force: true);
    super.dispose();
  }

  Future<void> _refresh() async {
    var status = 'Connected';
    try {
      final request = await _client
          .getUrl(
            Uri(
              scheme: 'http',
              host: widget.host,
              port: _SharedMonitoringState.port,
              path: '/monitoring',
            ),
          )
          .timeout(const Duration(seconds: 3));
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      if (response.statusCode != HttpStatus.ok) {
        status = 'Host unavailable';
        request.abort();
      } else {
        final body = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 3));
        _nodes = (jsonDecode(body) as List)
            .map((item) => _decode(item as Map))
            .toList();
      }
    } catch (_) {
      status = 'Connection lost. Retrying…';
    }
    if (!mounted) return;
    setState(() => _status = status);
    _timer = Timer(const Duration(seconds: 1), _refresh);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Shared Monitoring · ${widget.host} · $_status'),
    ),
    body: MonitoringTable(
      nodes: _status == 'Connected' ? _nodes : const [],
      openWebLinks: false,
    ),
  );
}

Map<String, Object> _encode(ProjectorNode node) => {
  'id': node.id,
  'name': node.name,
  'ipAddress': node.ipAddress,
  'port': node.port,
  'brand': node.brand.name,
  'powerStatus': node.powerStatus.name,
  'shutterStatus': node.shutterStatus.name,
  'connectionStatus': node.connectionStatus.name,
  'serialNumber': node.serialNumber,
  'runtime': node.runtime,
  'intakeTemp': node.intakeTemp,
  'exhaustTemp': node.exhaustTemp,
  'acVoltage': node.acVoltage,
  'errors': node.errors,
  'input': node.input,
  'signal': node.signal,
  'activeLamps': node.activeLamps,
};

ProjectorNode _decode(Map data) => ProjectorNode(
  x: 0,
  y: 0,
  login: '',
  password: '',
  id: data['id'] as String,
  name: data['name'] as String,
  ipAddress: data['ipAddress'] as String,
  port: data['port'] as int,
  brand: ProjectorBrand.values.byName(data['brand'] as String),
  powerStatus: PowerStatus.values.byName(data['powerStatus'] as String),
  shutterStatus: ShutterStatus.values.byName(data['shutterStatus'] as String),
  connectionStatus: ConnectionStatus.values.byName(
    data['connectionStatus'] as String,
  ),
  serialNumber: data['serialNumber'] as String,
  runtime: data['runtime'] as String,
  intakeTemp: data['intakeTemp'] as String,
  exhaustTemp: data['exhaustTemp'] as String,
  acVoltage: data['acVoltage'] as String,
  errors: data['errors'] as String,
  input: data['input'] as String,
  signal: data['signal'] as String,
  activeLamps: data['activeLamps'] as int,
);

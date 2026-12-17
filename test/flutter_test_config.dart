import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/app_config_dir.dart';
import 'package:projector_grid/core/services/datagram_socket.dart';

final _io = _TestIO();

// Flutter loads this once per test file, in its own isolate. Install before
// registering tests so even clients created during registration are covered.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  IOOverrides.global = _io;
  HttpOverrides.global = _LocalHttp(_io);
  tearDown(verifyNoNetworkAccess);
  tearDownAll(() async {
    await _io.config?.delete(recursive: true);
    expect(_io.denied, isEmpty, reason: 'Unexpected late network access');
  });
  await testMain();
}

// Drivers can translate socket failures into an ordinary offline status.
// Check the recorded attempts independently of the caller's error handling.
void verifyNoNetworkAccess() {
  final attempts = _io.denied.toList();
  _io.denied.clear();
  expect(attempts, isEmpty, reason: 'Unexpected network access');
}

// Only the OSC smoke test opts into one ephemeral IPv4 loopback listener.
// Capture the actual bound port without releasing and reserving it again.
final _receiverKey = Object();

Future<int> startLoopbackReceiver(Future<void> Function() start) async {
  final receiver = Completer<int>();
  await runZoned(start, zoneValues: {_receiverKey: receiver});
  if (!receiver.isCompleted) throw StateError('No loopback receiver');
  return receiver.future;
}

final class _TestIO extends DatagramOverrides {
  final denied = <String>[];
  final _profile = appConfigFilePath('');
  Directory? config;

  @override
  File createFile(String path) {
    if (!path.startsWith(_profile)) return super.createFile(path);
    final dir = config ??= Directory.systemTemp.createTempSync('grid-test-');
    final name = path.substring(_profile.length);
    return super.createFile('${dir.path}${Platform.pathSeparator}$name');
  }

  InternetAddress _loopback(dynamic host, int port) {
    // Parse literals only. Never resolve a hostname to decide if it is local.
    final address = host is InternetAddress
        ? host
        : InternetAddress.tryParse(host as String);
    if (address != null && address.isLoopback) return address;
    denied.add('$host:$port');
    throw SocketException('Only loopback is allowed in tests: $host:$port');
  }

  @override
  Future<Socket> socketConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => super.socketConnect(
    _loopback(host, port),
    port,
    sourceAddress: sourceAddress,
    sourcePort: sourcePort,
    timeout: timeout,
  );

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    host,
    int port, {
    sourceAddress,
    int sourcePort = 0,
  }) => super.socketStartConnect(
    _loopback(host, port),
    port,
    sourceAddress: sourceAddress,
    sourcePort: sourcePort,
  );

  @override
  Future<ServerSocket> serverSocketBind(
    address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) => super.serverSocketBind(
    _loopback(address, port),
    port,
    backlog: backlog,
    v6Only: v6Only,
    shared: shared,
  );

  @override
  Future<RawDatagramSocket> bindDatagram(
    InternetAddress address,
    int port,
  ) async {
    final receiver = Zone.current[_receiverKey] as Completer<int>?;
    if (receiver != null &&
        !receiver.isCompleted &&
        address == InternetAddress.loopbackIPv4 &&
        port == 0) {
      final socket = await RawDatagramSocket.bind(address, 0);
      receiver.complete(socket.port);
      return socket;
    }
    // Model an offline host without binding a socket or joining multicast.
    throw const SocketException('UDP unavailable in tests');
  }
}

class _LocalHttp extends HttpOverrides {
  _LocalHttp(this.io);
  final _TestIO io;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) {
      if (proxyHost != null) {
        io.denied.add('proxy $proxyHost:$proxyPort');
        throw const SocketException('HTTP proxies are disabled in tests');
      }
      return io.socketStartConnect(uri.host, uri.port);
    };
    return client;
  }
}

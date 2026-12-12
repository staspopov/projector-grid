import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_telemetry.dart';
import 'package:projector_grid/features/workspace/presentation/providers/event_log_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';

import 'support/christie_http.dart';

Map<String, Object?> video(int idx, bool present, {bool active = true}) => {
  'idx': idx,
  'name': 'HDMI$idx',
  'active': active,
  'imageType': present ? 0 : 3,
  'res': '2048x1080',
  'vFreq': '50.00Hz',
  'subImages': [
    {'present': present},
  ],
};

void main() {
  test('selected input wins over stale active flag and other live inputs', () {
    final state = ChristieTelemetryState();
    state.apply({
      'method': 'control:notify',
      'params': {'code': 'SIN', 'value': 2},
    });
    state.apply({
      'method': 'video:notifyInputInfo',
      'params': [video(1, true), video(2, false, active: false)],
    });
    expect(state.snapshot().input, 'HDMI2');
    expect(state.snapshot().signal, 'NO SIGNAL');
    state.apply({
      'method': 'control:notify',
      'params': {'code': 'SIN', 'value': 3},
    });
    expect(state.snapshot().signal, 'SIGNAL UNKNOWN');
  });

  test('all required sub-images must be present; unavailable is not loss', () {
    final state = ChristieTelemetryState();
    state.apply({
      'method': 'video:notifyInputInfo',
      'params': [
        {
          ...video(1, true),
          'subImages': [
            {'present': true},
            {'present': false},
          ],
        },
      ],
    });
    expect(state.snapshot().signal, 'PARTIAL SIGNAL (1/2)');
    state.apply({
      'method': 'video:notifyInputInfo',
      'params': [
        {...video(1, true), 'imageType': 2},
      ],
    });
    expect(state.snapshot().signal, '2048x1080 50.00Hz');
    expect(
      state.snapshot(connectionStatus: ConnectionStatus.reconnecting).signal,
      'SIGNAL UNKNOWN',
    );
    state.invalidateVideo();
    expect(state.snapshot().signal, 'SIGNAL UNKNOWN');
  });

  test('workspace receives brief loss/recovery without polling and repairs missed notifications', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final container = ProviderContainer();
    final subscription = container.listen(workspaceProvider, (_, _) {});
    addTearDown(() async {
      subscription.close();
      container.dispose();
      await server.close(force: true);
    });
    var present = true;
    var power = 1;
    var shutter = 0;
    var rejectVideo = false;
    var first = true;
    final notifications = <Map>[];
    server.serveChristie((request) async {
      final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      Object? result = true;
      Map? error;
      switch (data['method']) {
        case 'session:connect':
          result = '/cgi-bin/c4jweb?SessionId=signal';
        case 'status:getGroups':
          result = [];
        case 'control:get':
          final code = (data['params'] as Map)['code'];
          result = {
            'code': code,
            'value': switch (code) {
              'PWR' => power,
              'SHU' => shutter,
              _ => 1,
            },
          };
        case 'video:getInputInfo':
          if (rejectVideo) {
            error = {'code': 101};
          } else {
            result = [video(1, present)];
          }
        case 'session:getNotifications':
          if (first) {
            first = false;
            result = [
              {
                'method': 'control:notify',
                'params': {'code': 'PWR', 'value': 1},
              },
              {
                'method': 'control:notify',
                'params': {'code': 'SIN', 'value': 1},
              },
              {
                'method': 'video:notifyInputInfo',
                'params': [video(1, present)],
              },
              {
                'method': 'status:notifyItems',
                'params': [
                  {'group': 'SYST', 'idx': 29, 'value': '2.6-4.1:1'},
                ],
              },
            ];
          } else {
            result = List<Map>.of(notifications);
            notifications.clear();
          }
      }
      request.response.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': data['id'],
          if (error != null) 'error': error else 'result': result,
        }),
      );
      await request.response.close();
    });
    final workspace = container.read(workspaceProvider.notifier);
    workspace.setNodes([
      ProjectorNode(
        id: 'signal',
        name: 'Christie',
        ipAddress: '127.0.0.1',
        port: server.port,
        x: 0,
        y: 0,
        brand: ProjectorBrand.christie,
        connectionStatus: ConnectionStatus.connected,
      ),
    ]);
    await workspace.refreshAll();
    Future<void> until(bool Function() check) async {
      final deadline = DateTime.now().add(const Duration(seconds: 7));
      while (!check()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Timed out waiting for signal update');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    String signal() => container.read(workspaceProvider).single.signal;
    await until(() => signal() == '2048x1080 50.00Hz');
    await until(
      () =>
          container.read(workspaceProvider).single.lensThrowRatio ==
          '2.6–4.1:1',
    );
    notifications.addAll([
      {
        'method': 'video:notifyInputInfo',
        'params': [video(1, false)],
      },
      {
        'method': 'video:notifyInputInfo',
        'params': [video(1, true)],
      },
    ]);
    await until(
      () =>
          container
              .read(eventLogProvider)
              .where((e) => e.message.startsWith('Signal '))
              .length ==
          2,
    );
    expect(
      container
          .read(eventLogProvider)
          .where((e) => e.message.startsWith('Signal '))
          .map((e) => e.message)
          .toList(),
      [
        'Signal restored: HDMI1 — 2048x1080 50.00Hz',
        'Signal lost: HDMI1 — NO SIGNAL',
      ],
    );
    // No notification: the independent 2-second read must detect the loss.
    present = false;
    await until(() => signal() == 'NO SIGNAL');
    rejectVideo = true;
    await until(() => signal() == 'SIGNAL UNKNOWN');
    final count = container
        .read(eventLogProvider)
        .where((e) => e.message.startsWith('Signal '))
        .length;
    expect(count, 3); // A read failure is not another physical signal loss.
    final before = container.read(workspaceProvider).single;
    expect(before.powerStatus, PowerStatus.on);
    expect(before.shutterStatus, ShutterStatus.open);
    power = 0;
    shutter = 1;
    await workspace.refreshAll();
    expect(
      container.read(workspaceProvider).single.powerStatus,
      PowerStatus.standby,
    );
    expect(
      container.read(workspaceProvider).single.shutterStatus,
      ShutterStatus.closed,
    );
    power = 1;
    shutter = 0;
    await until(
      () =>
          container.read(workspaceProvider).single.powerStatus ==
          PowerStatus.on,
    );
    expect(
      container.read(workspaceProvider).single.shutterStatus,
      ShutterStatus.open,
    );
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/projector_probe_result.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/domain/projector_command.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_driver.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_telemetry.dart';

import 'support/christie_http.dart';
import 'support/christie_subscription.dart';

void main() {
  test('Christie retirement closes an in-flight connection and rejects queued writes', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final driver = ChristieDriver();
    final first = Completer<void>();
    final methods = <String>[];
    addTearDown(() => server.close(force: true));
    addTearDown(driver.dispose);
    server.serveChristie((request) async {
      final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      methods.add(data['method'] as String);
      if (!first.isCompleted) first.complete();
      // Leave session:connect pending until the client is disposed.
    });
    final node = ProjectorNode(
      id: 'test',
      name: 'test',
      ipAddress: '127.0.0.1',
      x: 0,
      y: 0,
      brand: ProjectorBrand.christie,
      port: server.port,
    );
    final opening = driver.probe(node);
    await first.future.timeout(const Duration(seconds: 5));
    final queued = driver.sendCommand(node, ProjectorCommand.shutterOpen);
    driver.dispose();
    expect(
      await opening.timeout(const Duration(seconds: 3)),
      ProbeResult.offline,
    );
    expect(await queued, isFalse);
    expect(methods, ['session:connect']);
  });

  test(
    'C4J receives fixed-length UTF-8 JSON instead of chunked bodies',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final driver = ChristieDriver();
      final violations = <String>[];
      var loggedIn = false;
      addTearDown(() async {
        driver.dispose();
        await server.close(force: true);
      });
      server.serveChristie((request) async {
        final bytes = await request.fold<List<int>>(
          [],
          (all, part) => all..addAll(part),
        );
        if (request.contentLength != bytes.length ||
            request.headers.chunkedTransferEncoding) {
          violations.add('Invalid body framing');
          request.response.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': null,
              'error': {'code': 3, 'message': 'JSON protocol error'},
            }),
          );
          await request.response.close();
          return;
        }
        final data = jsonDecode(utf8.decode(bytes)) as Map;
        Object? result = true;
        switch (data['method']) {
          case 'session:connect':
            expect(data['params']['user'], 'пользователь');
            expect(data['params']['pass'], 'пароль');
            loggedIn = true;
            result = '/cgi-bin/c4jweb?SessionId=utf8';
          case 'status:getGroups':
            result = [];
          case 'session:getNotifications':
            result = [
              {
                'method': 'control:notify',
                'params': {'code': 'PWR', 'value': 0},
              },
            ];
          case 'control:get':
            result = {'code': 'SHU', 'value': 1};
        }
        request.response.write(
          jsonEncode({'jsonrpc': '2.0', 'id': data['id'], 'result': result}),
        );
        await request.response.close();
      });
      final node = ProjectorNode(
        id: 'utf8',
        name: 'Christie',
        ipAddress: '127.0.0.1',
        port: server.port,
        brand: ProjectorBrand.christie,
        login: 'пользователь',
        password: 'пароль',
        x: 0,
        y: 0,
      );
      expect(await driver.probe(node), ProbeResult.online);
      expect((await driver.poll(node))?.powerStatus, PowerStatus.standby);
      expect(
        await driver.sendCommand(node, ProjectorCommand.shutterClose),
        true,
      );
      expect(loggedIn, true);
      expect(violations, isEmpty);
    },
  );

  test(
    'shutter commands are ordered, verified and report RPC rejection',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final driver = ChristieDriver();
      addTearDown(() async {
        driver.dispose();
        await server.close(force: true);
      });
      var shutter = 0;
      var reject = false;
      var queries = 0;
      final subscription = ChristieSubscription();
      final writes = <int>[];
      server.listen((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        if (subscription.hold(data['method'])) return;
        Object? result = true;
        Map? error;
        switch (data['method']) {
          case 'session:connect':
            result = '/cgi-bin/c4jweb?SessionId=test';
          case 'status:getGroups':
            result = [];
          case 'session:getNotifications':
          case 'video:getInputInfo':
            result = [];
          case 'control:set':
            expect(data['params']['code'], 'SHU');
            if (reject) {
              error = {'code': 7};
            } else {
              shutter = data['params']['value'] as int;
              writes.add(shutter);
              result = {'code': 'SHU', 'value': shutter};
            }
          case 'control:get':
            if (data['params']['code'] == 'SHU') {
              queries++;
              result = {'code': 'SHU', 'value': shutter};
            } else {
              result = {'code': 'SIN', 'value': 1};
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
      final node = ProjectorNode(
        id: 'shutter',
        name: 'Christie',
        ipAddress: '127.0.0.1',
        brand: ProjectorBrand.christie,
        port: server.port,
        x: 0,
        y: 0,
      );
      expect(
        await Future.wait([
          driver.sendCommand(node, ProjectorCommand.shutterClose),
          driver.sendLegacyCommand(node, 'OSH:0'),
        ]),
        [true, true],
      );
      expect(writes, [1, 0]);
      expect(queries, 2);
      reject = true;
      expect(
        await driver.sendCommand(node, ProjectorCommand.shutterClose),
        false,
      );
      expect(await driver.sendCommand(node, ProjectorCommand.powerOff), false);
      expect(await driver.sendLegacyCommand(node, 'IIS:HD1'), false);
      expect(writes, [1, 0]);
      reject = false;
      expect(
        await driver.sendCommand(node, ProjectorCommand.shutterClose),
        true,
      );
      expect(writes, [1, 0, 1]);
      expect(queries, 3);
      await subscription.ready;
      driver.dispose();
      expect(
        await driver.sendCommand(node, ProjectorCommand.shutterOpen),
        false,
      );
    },
  );

  test('Russian telemetry captured from Griffyn 4K35-RGB', () {
    final state = ChristieTelemetryState();
    final notifications = jsonDecode(
      File('test/fixtures/christie/griffyn_4k35_rgb_ru.json')
          .readAsStringSync(),
    ) as List;
    for (final notification in notifications) {
      state.apply(notification as Map);
    }
    final snapshot = state.snapshot();
    expect(snapshot.powerStatus, PowerStatus.on);
    expect(snapshot.shutterStatus, ShutterStatus.open);
    expect(snapshot.runtime, '668:51 (ч:м)');
    expect(snapshot.modelName, 'Griffyn 4K35-RGB');
    expect(snapshot.intakeTemp, '19 °C');
    expect(snapshot.acVoltage, '227.00V');
    expect(snapshot.exhaustTemp, '-');
    expect(snapshot.input, 'One-Port HDMI0');
    expect(snapshot.signal, 'NO SIGNAL');
    expect(snapshot.errors, 'NO ERRORS');
  });

  test('Russian telemetry and lens warnings captured from M 4K25 RGB', () {
    final state = ChristieTelemetryState();
    final notifications = jsonDecode(
      File('test/fixtures/christie/m_4k25_rgb_ru.json').readAsStringSync(),
    ) as List;
    for (final notification in notifications) {
      state.apply(notification as Map);
    }
    final snapshot = state.snapshot();
    expect(snapshot.powerStatus, PowerStatus.on);
    expect(snapshot.shutterStatus, ShutterStatus.closed);
    expect(snapshot.runtime, '1583:28 (ч:м)');
    expect(snapshot.modelName, 'Christie M 4K25 RGB');
    expect(snapshot.intakeTemp, '12 °C');
    expect(snapshot.acVoltage, '229.00V');
    expect(snapshot.exhaustTemp, '-');
    expect(snapshot.signal, 'NO SIGNAL');
    expect(
      snapshot.errors,
      contains('WARNING: Двигатель объектива, зумирование'),
    );
    expect(snapshot.errors, contains('WARNING: Идентификатор объектива'));
    expect(snapshot.errors, isNot(contains('ERROR:')));
  });

  test(
    'confirmed cooling survives API loss and session expiry reconnects',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final driver = ChristieDriver();
      addTearDown(() async {
        driver.dispose();
        await server.close(force: true);
      });
      var logins = 0;
      var reads = 0;
      server.serveChristie((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        Object? result = true;
        Map? error;
        if (data['method'] == 'session:connect') {
          logins++;
          result = '/cgi-bin/c4jweb?SessionId=$logins';
        } else if (data['method'] == 'status:getGroups') {
          result = [];
        } else if (data['method'] == 'session:getNotifications') {
          reads++;
          if (logins == 1 && reads > 1) {
            error = {'code': 116};
          } else {
            result = [
              {
                'method': 'control:notify',
                'params': {'code': 'PWR', 'value': logins == 1 ? 10 : 0},
              },
            ];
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
      final node = ProjectorNode(
        id: 'transition',
        name: 'Christie',
        ipAddress: '127.0.0.1',
        port: server.port,
        x: 0,
        y: 0,
      );
      expect(await driver.probe(node), ProbeResult.online);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        (await driver.poll(node))?.connectionStatus,
        ConnectionStatus.reconnecting,
      );
      expect((await driver.poll(node))?.powerStatus, PowerStatus.coolingDown);
      await driver.signalUpdates
          .firstWhere(
            (update) =>
                update.telemetry.connectionStatus ==
                    ConnectionStatus.connected &&
                update.telemetry.powerStatus == PowerStatus.standby,
          )
          .timeout(const Duration(seconds: 8));
      expect((await driver.poll(node))?.powerStatus, PowerStatus.standby);
      expect(logins, 2);
    },
  );

  test('power, input snapshots, status deltas and alarm recovery', () {
    final state = ChristieTelemetryState();
    void send(String method, Object params) =>
        state.apply({'method': method, 'params': params});
    expect(state.snapshot().powerStatus, PowerStatus.unknown);
    for (final entry in {
      0: PowerStatus.standby,
      1: PowerStatus.on,
      10: PowerStatus.coolingDown,
      11: PowerStatus.warmingUp,
    }.entries) {
      send('control:notify', {'code': 'PWR', 'value': entry.key});
      expect(state.snapshot().powerStatus, entry.value);
    }
    send('control:notify', {
      'code': 'SIN',
      'value': 1,
      'list': [
        {'idx': 1, 'text': 'HDMI1'},
        {'idx': 2, 'text': 'DP'},
      ],
    });
    send('control:notify', {'code': 'SIN', 'value': 2});
    expect(state.snapshot().input, 'DP');
    send('video:notifyInputInfo', [
      {
        'name': 'HDMI1',
        'active': false,
        'imageType': 0,
        'subImages': [
          {'present': true},
        ],
      },
      {
        'name': 'DP',
        'active': true,
        'imageType': 3,
        'subImages': [
          {'present': false},
        ],
      },
    ]);
    expect(state.snapshot().signal, 'NO SIGNAL');
    send('status:notifyItems', [
      {
        'group': 'SYST',
        'idx': 1,
        'desc': 'Projector Hours',
        'value': '695:50 (h:m)',
      },
      {
        'group': 'SYST',
        'idx': 2,
        'desc': 'Power Supply 1 Inlet Voltage',
        'value': '235V',
      },
      {'group': 'SYST', 'idx': 29, 'value': '2.6-4.1:1'},
    ]);
    expect(state.snapshot().lensThrowRatio, '2.6–4.1:1');
    send('status:notify', [
      {'group': 'SYST', 'idx': 2, 'value': '234V'},
      {'group': 'SYST', 'idx': 29, 'value': 'Обнаружено'},
    ]);
    expect(state.snapshot().lensThrowRatio, isNull);
    expect(
      state.snapshot(connectionStatus: ConnectionStatus.offline).lensThrowRatio,
      isNull,
    );
    expect(state.snapshot().runtime, '695:50 (h:m)');
    expect(state.snapshot().acVoltage, '234V');
    send('status:notifyItems', [
      {
        'group': 'SYST',
        'idx': 1,
        'desc': 'Projector Hours',
        'value': '696:00 (h:m)',
      },
    ]);
    expect(state.snapshot().acVoltage, '-');
    send('status:notifyAlarms', [
      {
        'group': 'TEMP',
        'idx': 1,
        'status': 1,
        'desc': 'Intake',
        'value': '50C',
      },
    ]);
    expect(state.snapshot().errors, 'WARNING: Temperature · Intake');
    send('status:notifyAlarms', []);
    expect(state.snapshot().errors, 'NO ERRORS');
  });

  test(
    'HTTP session endpoint, queue timeout and fresh notifications',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final driver = ChristieDriver();
      addTearDown(() async {
        driver.dispose();
        await server.close(force: true);
      });
      final methods = <String>[];
      var configurationSubscribed = false;
      var reads = 0;
      var alarmActive = false;
      server.serveChristie((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final method = data['method'] as String;
        methods.add(method);
        if (method == 'status:addListener' &&
            data['params']['notifyMethod'] == 'CONF') {
          configurationSubscribed = true;
        }
        Object? result;
        Map? error;
        if (method == 'session:connect') {
          expect(request.uri.path, '/cgi-bin/c4jweb/');
          result = '/cgi-bin/c4jweb?SessionId=test';
        } else {
          expect(request.uri.queryParameters['SessionId'], 'test');
          if (method == 'session:getNotifications') {
            reads++;
            if (reads == 1) {
              error = {'code': 110};
            } else {
              result = [
                if (!alarmActive)
                  {
                    'method': 'control:notify',
                    'params': {'code': 'PWR', 'value': 1},
                  }
                else
                  {
                    'method': 'status:notifyAlarms',
                    'params': [
                      {
                        'group': 'TEMP',
                        'idx': 1,
                        'status': 1,
                        'desc': 'Intake',
                      },
                    ],
                  },
                if (configurationSubscribed)
                  {
                    'method': 'status:notifyItems',
                    'params': [
                      {'group': 'CONF', 'idx': 0, 'value': 'Griffyn 4K35-RGB'},
                    ],
                  },
              ];
            }
          } else if (method == 'status:getGroups') {
            result = [
              {'group': 'TEMP'},
              {'group': 'CONF'},
            ];
          } else {
            result = true;
          }
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': data['id'],
            if (error != null) 'error': error else 'result': result,
          }),
        );
        await request.response.close();
      });
      final node = ProjectorNode(
        id: 'test',
        name: 'Christie',
        brand: ProjectorBrand.christie,
        ipAddress: '127.0.0.1',
        port: server.port,
        login: 'test',
        password: 'test',
        x: 0,
        y: 0,
      );
      expect(await driver.probe(node), ProbeResult.online);
      for (
        var attempt = 0;
        attempt < 30 &&
            (await driver.poll(node))?.powerStatus != PowerStatus.on;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect((await driver.poll(node))?.powerStatus, PowerStatus.on);
      expect((await driver.poll(node))?.modelName, 'Griffyn 4K35-RGB');
      final alarm = driver.signalUpdates
          .firstWhere(
            (update) => update.telemetry.errors.startsWith('WARNING:'),
          )
          .timeout(const Duration(seconds: 1));
      alarmActive = true;
      expect((await alarm).telemetry.errors, 'WARNING: Temperature · Intake');
      expect(methods.where((m) => m == 'session:connect').length, 1);
      expect(methods, isNot(contains('control:set')));
    },
  );

  test('bad login is unauthorized, not a hardware fault', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final driver = ChristieDriver();
    addTearDown(() async {
      driver.dispose();
      await server.close(force: true);
    });
    server.listen((request) async {
      final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      request.response.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': data['id'],
          'error': {'code': 116},
        }),
      );
      await request.response.close();
    });
    final node = ProjectorNode(
      id: 'bad',
      name: 'Christie',
      ipAddress: '127.0.0.1',
      port: server.port,
      x: 0,
      y: 0,
    );
    expect(await driver.probe(node), ProbeResult.unauthorized);
    expect(await driver.poll(node), isNull);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/domain/projector_command.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_driver.dart';

import 'support/christie_http.dart';

const christie = ProjectorNode(
  id: 'c',
  name: 'Griffyn',
  ipAddress: '127.0.0.1',
  brand: ProjectorBrand.christie,
  x: 0,
  y: 0,
);
void main() {
  test('power uses Christie API; acceptance does not fabricate ON; writes are not retried', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final driver = ChristieDriver();
    final writes = <Map>[];
    var enabled = true;
    var reject = false;
    addTearDown(() async {
      driver.dispose();
      await server.close(force: true);
    });
    server.serveChristie((request) async {
      final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      Object? result = true;
      Map? error;
      final params = data['params'];
      switch (data['method']) {
        case 'session:connect':
          result = '/cgi-bin/c4jweb?SessionId=test';
        case 'status:getGroups':
          result = [];
        case 'session:getNotifications':
          result = [
            {
              'method': 'control:notify',
              'params': {'code': 'PWR', 'value': 0},
            },
          ];
        case 'control:getAttributes':
          result = {
            'type': params['code'] == 'LCB+HOME' ? 500 : 400,
            'access': 2,
          };
        case 'control:getProperties':
          result = {
            'enabled': enabled,
            'list': [
              {'idx': 0},
              {'idx': 1},
              {'idx': 11, 'enabled': false},
            ],
          };
        case 'control:set':
          writes.add(Map.from(params));
          if (reject) error = {'code': 7};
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
    final node = christie.copyWith(port: server.port);
    expect(await driver.sendCommand(node, ProjectorCommand.powerOn), true);
    expect(writes.single, {'code': 'PWR', 'value': 1});
    expect((await driver.poll(node))!.powerStatus, PowerStatus.standby);
    enabled = false;
    expect(await driver.sendCommand(node, ProjectorCommand.powerOff), false);
    expect(writes.length, 1);
    enabled = true;
    expect(await driver.setControl(node, 'PWR', 11), false);
    expect(writes.length, 1);
    expect(await driver.setControl(node, 'LCB+HOME', null), true);
    expect(writes.last, {'code': 'LCB+HOME'});
    reject = true;
    expect(await driver.sendCommand(node, ProjectorCommand.powerOff), false);
    expect(writes.length, 3);
    expect(await driver.sendLegacyCommand(node, 'VXX:LNSI0=+00001'), false);
  });
}

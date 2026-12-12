import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_driver.dart';

import 'support/christie_http.dart';

const node = ProjectorNode(
  id: 'light',
  name: 'Christie',
  ipAddress: '127.0.0.1',
  brand: ProjectorBrand.christie,
  x: 0,
  y: 0,
);
void main() {
  test(
    'RGB driver checks current mode and verifies laser writes without retry',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final driver = ChristieDriver();
      addTearDown(() async {
        driver.dispose();
        await server.close(force: true);
      });
      var mode = 3;
      var red = 600;
      var ignoreWrite = false;
      final writes = <String>[];
      server.serveChristie((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final code = data['params'] is Map ? data['params']['code'] : null;
        Object? result = true;
        switch (data['method']) {
          case 'session:connect':
            result = '/cgi-bin/c4jweb?SessionId=light';
          case 'session:getNotifications':
            result = [];
          case 'status:getGroups':
            result = [];
          case 'control:getAttributes':
            result = {'access': 2, 'type': code == 'LAS+MODE' ? 400 : 203};
          case 'control:getProperties':
            result = {
              'enabled': true,
              'min': 0,
              'max': 1000,
              'value': code == 'LAS+MODE' ? mode : red,
              'list': [
                {'idx': 1},
                {'idx': 3},
              ],
            };
          case 'control:set':
            writes.add(code as String);
            if (!ignoreWrite) {
              if (code == 'LAS+MODE') {
                mode = data['params']['value'];
              } else {
                red = data['params']['value'];
              }
            }
        }
        request.response.write(
          jsonEncode({'jsonrpc': '2.0', 'id': data['id'], 'result': result}),
        );
        await request.response.close();
      });
      final target = node.copyWith(ipAddress: '127.0.0.1', port: server.port);
      expect(await driver.setControl(target, 'LAS+REDP', 650), false);
      expect(writes, isEmpty);
      expect(await driver.setControl(target, 'LAS+MODE', 1), true);
      expect(await driver.setControl(target, 'LAS+REDP', 650), true);
      expect(red, 650);
      expect(await driver.setControl(target, 'LAS+REDP', 1001), false);
      ignoreWrite = true;
      expect(await driver.setControl(target, 'LAS+REDP', 700), false);
      expect(writes, ['LAS+MODE', 'LAS+REDP', 'LAS+REDP']);
      mode = 3; // Another operator re-enabled LiteLOC after the panel loaded.
      expect(await driver.setControl(target, 'LAS+REDP', 700), false);
      expect(writes.length, 3);
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/domain/christie_network.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_driver.dart';

void main() {
  for (final outcome in ChristieSettingsResult.values) {
    test(
      'Card follows new IP for $outcome without changing identity',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final container = ProviderContainer();
        final subscription = container.listen(workspaceProvider, (_, _) {});
        addTearDown(() async {
          subscription.close();
          container.dispose();
          await server.close(force: true);
        });
        var writes = 0;
        server.listen((request) async {
          final data =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          Object? result = true;
          switch (data['method']) {
            case 'session:connect':
              result = '/cgi-bin/c4jweb?SessionId=card';
            case 'session:getNotifications':
              result = [];
            case 'status:getGroups':
              result = [];
            case 'menu:get':
              result = {
                'items': [
                  {'code': 'MMC+NETA', 'access': 2, 'enabled': true},
                ],
              };
            case 'network:setAddress':
              writes++;
              if (outcome == ChristieSettingsResult.unknown) {
                request.response.write('connection lost after applying IP');
                await request.response.close();
                return;
              }
              result = outcome == ChristieSettingsResult.accepted;
          }
          request.response.write(
            jsonEncode({'id': data['id'], 'result': result}),
          );
          await request.response.close();
        });
        final workspace = container.read(workspaceProvider.notifier);
        final target = ProjectorNode(
          id: 'same-card',
          name: 'Griffyn',
          ipAddress: '127.0.0.1',
          port: server.port,
          brand: ProjectorBrand.christie,
          x: 123,
          y: 456,
        );
        workspace.setNodes([target]);
        expect(
          await workspace.applyChristieSettings(
            target,
            network: const ChristieNetworkSettings(
              '192.168.0.150',
              '255.255.255.0',
              '0.0.0.0',
            ),
          ),
          outcome,
        );
        final card = container.read(workspaceProvider).single;
        expect(
          card.ipAddress,
          outcome == ChristieSettingsResult.rejected
              ? target.ipAddress
              : '192.168.0.150',
        );
        expect(card.id, target.id);
        expect(card.name, target.name);
        expect(card.x, target.x);
        expect(card.y, target.y);
        expect(writes, 1);
      },
    );
  }
  test('Static IP validates host, mask and gateway together', () {
    expect(
      const ChristieNetworkSettings(
        '192.168.0.131',
        '255.255.255.0',
        '0.0.0.0',
      ).error,
      isNull,
    );
    for (final settings in [
      const ChristieNetworkSettings(
        '192.168.0.256',
        '255.255.255.0',
        '0.0.0.0',
      ),
      const ChristieNetworkSettings('192.168.0.0', '255.255.255.0', '0.0.0.0'),
      const ChristieNetworkSettings(
        '192.168.0.255',
        '255.255.255.0',
        '0.0.0.0',
      ),
      const ChristieNetworkSettings('192.168.0.131', '255.0.255.0', '0.0.0.0'),
      const ChristieNetworkSettings(
        '192.168.0.131',
        '255.255.255.0',
        '192.168.1.1',
      ),
      const ChristieNetworkSettings(
        '192.168.0.131',
        '255.255.255.0',
        '192.168.0.131',
      ),
    ]) {
      expect(settings.error, isNotNull);
    }
  });

  test(
    'Settings check permissions and never replay an uncertain write',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final driver = ChristieDriver();
      addTearDown(() async {
        driver.dispose();
        await server.close(force: true);
      });
      var enabled = false;
      var fail = false;
      final writes = <Map>[];
      server.listen((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        Object? result = true;
        switch (data['method']) {
          case 'session:connect':
            result = '/cgi-bin/c4jweb?SessionId=settings';
          case 'session:getNotifications':
            result = [];
          case 'status:getGroups':
            result = [];
          case 'menu:get':
            result = {
              'items': [
                {'code': 'MMC+FDEF', 'access': 2, 'enabled': enabled},
                {'code': 'MMC+NETA', 'access': 2, 'enabled': enabled},
              ],
            };
          case 'control:set':
          case 'network:setAddress':
            writes.add(data);
            if (fail) {
              request.response.write('invalid response after write');
              await request.response.close();
              return;
            }
        }
        request.response.write(
          jsonEncode({'jsonrpc': '2.0', 'id': data['id'], 'result': result}),
        );
        await request.response.close();
      });
      final target = ProjectorNode(
        id: 'settings',
        name: 'Christie',
        ipAddress: '127.0.0.1',
        port: server.port,
        brand: ProjectorBrand.christie,
        x: 0,
        y: 0,
      );
      expect(
        await driver.factoryReset(target),
        ChristieSettingsResult.rejected,
      );
      expect(writes, isEmpty);
      enabled = true;
      expect(
        await driver.factoryReset(target),
        ChristieSettingsResult.accepted,
      );
      expect(writes.single['params'], {'code': 'DEF', 'value': 111});
      const settings = ChristieNetworkSettings(
        '192.168.0.150',
        '255.255.255.0',
        '0.0.0.0',
      );
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(
        await driver.changeNetwork(target, settings),
        ChristieSettingsResult.accepted,
      );
      expect(writes.last['method'], 'network:setAddress');
      expect(writes.last['params'], settings.toJson());
      fail = true;
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(
        await driver.changeNetwork(target, settings),
        ChristieSettingsResult.unknown,
      );
      expect(writes.length, 3);
    },
  );
}

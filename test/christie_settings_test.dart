import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/projector_probe_result.dart';
import 'package:projector_grid/features/workspace/domain/christie_network.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/domain/projector_telemetry.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_driver.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/projector_driver_registry.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';

import 'support/christie_subscription.dart';

// Keep the real settings RPC on the loopback server. The address in its payload
// is device data, so simulate the subsequent reconnect entirely in memory.
class _NetworkChangeDriver extends ChristieDriver {
  final probes = <String>[];
  final refreshes = <String>[];

  @override
  Future<ProbeResult> probe(ProjectorNode node) async {
    probes.add(node.ipAddress);
    return ProbeResult.online;
  }

  @override
  Future<ProjectorTelemetry> refreshTelemetry(ProjectorNode node) async {
    refreshes.add(node.ipAddress);
    return const ProjectorTelemetry(serialNumber: 'reconnected');
  }
}

void main() {
  for (final outcome in ChristieSettingsResult.values) {
    test(
      'Card follows new IP for $outcome without changing identity',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final driver = _NetworkChangeDriver();
        final container = ProviderContainer(
          overrides: [
            workspaceProvider.overrideWith(
              () => WorkspaceNotifier(
                driverRegistry: ProjectorDriverRegistry(christieDriver: driver),
              ),
            ),
          ],
        );
        final reconnected = Completer<void>();
        final subscription = container.listen(workspaceProvider, (_, nodes) {
          if (!reconnected.isCompleted &&
              nodes.singleOrNull?.serialNumber == 'reconnected') {
            reconnected.complete();
          }
        });
        addTearDown(() async {
          subscription.close();
          container.dispose();
          await server.close(force: true);
        });
        const network = ChristieNetworkSettings(
          '192.0.2.150',
          '255.255.255.0',
          '0.0.0.0',
        );
        var writes = 0;
        final session = ChristieSubscription();
        server.listen((request) async {
          final data =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          if (session.hold(data['method'])) return;
          Object? result = true;
          switch (data['method']) {
            case 'session:connect':
              result = '/cgi-bin/c4jweb?SessionId=card';
            case 'session:getNotifications':
            case 'video:getInputInfo':
              result = [];
            case 'status:getGroups':
              result = [];
            case 'menu:get':
              await session.ready;
              result = {
                'items': [
                  {'code': 'MMC+NETA', 'access': 2, 'enabled': true},
                ],
              };
            case 'network:setAddress':
              writes++;
              expect(data['params'], network.toJson());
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
            container.read(workspaceProvider).single,
            network: network,
          ),
          outcome,
        );
        final changed = outcome != ChristieSettingsResult.rejected;
        if (changed) await reconnected.future;
        expect(driver.probes, [if (changed) network.ip]);
        expect(driver.refreshes, [if (changed) network.ip]);
        final card = container.read(workspaceProvider).single;
        expect(card.ipAddress, changed ? network.ip : target.ipAddress);
        if (changed) expect(card.connectionStatus, ConnectionStatus.connected);
        expect(card.port, target.port);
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
      var session = ChristieSubscription();
      final writes = <Map>[];
      server.listen((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        if (session.hold(data['method'])) return;
        Object? result = true;
        switch (data['method']) {
          case 'session:connect':
            result = '/cgi-bin/c4jweb?SessionId=settings';
          case 'session:getNotifications':
          case 'video:getInputInfo':
            result = [];
          case 'status:getGroups':
            result = [];
          case 'menu:get':
            await session.ready;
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
      session = ChristieSubscription();
      await session.ready;
      expect(
        await driver.changeNetwork(target, settings),
        ChristieSettingsResult.accepted,
      );
      expect(writes.last['method'], 'network:setAddress');
      expect(writes.last['params'], settings.toJson());
      fail = true;
      session = ChristieSubscription();
      await session.ready;
      expect(
        await driver.changeNetwork(target, settings),
        ChristieSettingsResult.unknown,
      );
      expect(writes.length, 3);
    },
  );
}

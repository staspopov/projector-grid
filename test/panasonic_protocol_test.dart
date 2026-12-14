import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/panasonic_protocol_service.dart';
import 'package:projector_grid/core/services/projector_probe_result.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/panasonic_driver.dart';

// A full NTCONTROL poll also asks PJLink for errors on the default port.
// Keep that independent channel out of the NTCONTROL fixture.
class _TelemetryService extends PanasonicProtocolService {
  @override
  Future<String> queryPjlinkErrors(
    String ip,
    String password, {
    int port = 4352,
  }) async => 'NO ERRORS';
}

void main() {
  const host = '127.0.0.1';
  final service = PanasonicProtocolService();
  late ServerSocket server;
  late int port;
  late String greeting;
  late String? Function(String) reply;
  final commands = <String>[];
  final connections = <Future<void>>[];

  // One CR-terminated request per connection. A null reply keeps the
  // connection open until the client times out. Record partial writes too.
  Future<void> serve(Socket socket) async {
    final request = StringBuffer();
    try {
      socket.write('$greeting\r');
      await for (final bytes in socket) {
        request.write(ascii.decode(bytes));
        if (!request.toString().contains('\r')) continue;
        final command = request.toString();
        commands.add(command);
        request.clear();
        final response = reply(command);
        if (response != null) {
          socket.write('$response\r');
          await socket.flush();
          break;
        }
      }
    } finally {
      if (request.isNotEmpty) commands.add(request.toString());
      socket.destroy();
    }
  }

  setUp(() async {
    commands.clear();
    connections.clear();
    greeting = 'NTCONTROL 0';
    reply = (_) => '00PON';
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
    server.listen((socket) => connections.add(serve(socket)));
  });

  tearDown(() async {
    await server.close();
    await Future.wait(connections);
  });

  group('PJLink', () {
    // JBMIA PJLink Specifications v1.04, pp. 24–25. The published digest
    // is independent of the hashing code under test.
    const password = 'JBMIAProjectorLink';
    const digest = '5d8409bc1c3fa39749434aa3a5c38682';

    test('PJLINK 0 omits the digest even with a configured password', () async {
      greeting = 'PJLINK 0';
      reply = (_) => '%1ERST=000000';
      final status = await service.queryPjlinkErrors(
        host,
        password,
        port: port,
      );
      expect(commands, ['%1ERST ?\r']);
      expect(status, 'NO ERRORS');
    });

    test('PJLINK 1 prefixes ERST with the published MD5 digest', () async {
      greeting = 'PJLINK 1 498e4a67';
      reply = (cmd) =>
          cmd == '$digest%1ERST ?\r' ? '%1ERST=102000' : 'PJLINK ERRA';
      final status = await service.queryPjlinkErrors(
        host,
        password,
        port: port,
      );
      expect(commands, ['$digest%1ERST ?\r']);
      expect(status, 'Fan warning; Temperature error');
    });

    for (final protocol in [1, 2]) {
      test(
        'authenticates Class $protocol discovery, input read and selection',
        () async {
          greeting = 'PJLINK 1 498e4a67';
          final id = protocol == 1 ? '31' : '3A';
          final replies = {
            if (protocol == 1) '$digest%2INST ?\r': '%2INST=ERR1',
            '$digest%${protocol}INST ?\r': '%${protocol}INST=$id',
            if (protocol == 2) '$digest%2INNM ?$id\r': '%2INNM=HDMI1',
            '$digest%${protocol}INPT ?\r': '%${protocol}INPT=$id',
            '$digest%${protocol}INPT $id\r': '%${protocol}INPT=OK',
          };
          reply = (cmd) => replies[cmd] ?? 'PJLINK ERRA';
          final inputs = await service.queryInputs(host, password, port: port);
          expect(inputs?.protocolClass, protocol);
          expect(inputs?.current, id);
          expect(
            inputs?.inputs.single.name,
            protocol == 1 ? 'Digital 1' : 'HDMI 1',
          );
          expect(
            await service.selectInput(host, password, protocol, id, port: port),
            isTrue,
          );
          expect(commands, replies.keys.toList());
        },
      );
    }

    test('ERRA rejects status and inputs without a Class 1 retry', () async {
      greeting = 'PJLINK 1 498e4a67';
      reply = (_) => 'PJLINK ERRA';
      expect(
        await service.queryPjlinkErrors(host, password, port: port),
        'N/A (PJLink auth failed)',
      );
      expect(await service.queryInputs(host, password, port: port), isNull);
      expect(await service.readInput(host, password, 2, port: port), isNull);
      expect(
        await service.selectInput(host, password, 2, '31', port: port),
        isFalse,
      );
      expect(commands.map((cmd) => cmd.substring(32)), [
        '%1ERST ?\r',
        '%2INST ?\r',
        '%2INPT ?\r',
        '%2INPT 31\r',
      ]);
    });
  });

  group('NTCONTROL', () {
    Future<bool> send() =>
        service.sendCommand(host, port, 'test', 'fixture', 'PON');
    Future<String?> raw([String command = 'QID']) =>
        service.sendRawCommand(host, port, 'test', 'fixture', command);
    Future<ProbeResult> probe() =>
        service.probeProjector(host, port, 'test', 'fixture');
    Future<Map<String, dynamic>?> discover() =>
        service.discoverProjector(host, port, 'test', 'fixture');

    // Fixed MD5 and SHA-256 vectors for test:fixture:12ab34CD.
    for (final (mode, prefix) in [
      ('0', ''),
      ('1 12ab34CD', 'c94d60e1cd727730b7f054fb021ab601'),
      (
        '2 12ab34CD',
        '1d2413e78cc67bb35f972e3a531fa28e787759696419416fd8d218f03022861c',
      ),
    ]) {
      test(
        'mode ${mode[0]} frames commands and strips one response prefix',
        () async {
          greeting = 'NTCONTROL $mode';
          expect(await send(), isTrue);
          reply = (_) => '0000PT-RZ1000';
          expect(await raw(), '00PT-RZ1000');
          expect(
            await probe(),
            mode == '0' ? ProbeResult.unprotected : ProbeResult.online,
          );
          expect(commands, [
            '${prefix}00PON\r',
            '${prefix}00QID\r',
            '${prefix}00QID\r',
          ]);
        },
      );
    }

    for (final invalid in ['HELLO', 'NTCONTROL 1 nothex!!', 'NTCONTROL 2']) {
      test('invalid greeting "$invalid" fails without sending bytes', () async {
        greeting = invalid;
        final results = (
          await send(),
          await raw(),
          await probe(),
          await discover(),
        );
        await Future.wait(connections);
        expect(connections, hasLength(4));
        expect(commands, isEmpty);
        expect(results, (false, null, ProbeResult.offline, null));
      });
    }

    test('a silent peer times out after receiving the commands', () async {
      reply = (_) => null;
      expect(await (send(), raw()).wait, (false, null));
      expect(commands, unorderedEquals(['00PON\r', '00QID\r']));
    });

    test('an empty response is not a successful command', () async {
      reply = (_) => '';
      expect((await send(), await raw()), (false, null));
    });

    test('a prefix without a payload fails both command APIs', () async {
      reply = (_) => '00';
      expect((await send(), await raw()), (false, null));
      expect(commands, ['00PON\r', '00QID\r']);
    });

    test('numeric replies retain every digit after one prefix', () async {
      for (final payload in ['0', '1', '00', '000', '001']) {
        reply = (_) => '00$payload';
        expect(await raw(payload.length == 1 ? 'QSH' : 'QPW'), payload);
      }
    });

    test('a refused loopback connection is a transport failure', () async {
      await server.close();
      expect(await (send(), raw()).wait, (false, null));
      expect(connections, isEmpty);
    });

    for (final code in [
      'ERRA',
      'ERR1',
      'ERR2',
      'ERR3',
      'ERR4',
      'ERR5',
      'ER401',
      'ER402',
    ]) {
      test('$code is a projector rejection with or without framing', () async {
        reply = (_) => code;
        expect(await send(), isFalse);
        expect(
          await probe(),
          code == 'ERRA' ? ProbeResult.unauthorized : ProbeResult.offline,
        );
        expect(
          (await discover())?['status'],
          code == 'ERRA' ? 'auth_error' : null,
        );
        reply = (_) => '00$code';
        expect(await raw(), isNull);
        expect(await service.querySignal(host, port, '', ''), code);
      });
    }

    test('ER-prefixed fields are data for both command APIs', () async {
      for (final data in ['ERWI0=+00384', 'ERRS2=F305', 'ER401=value']) {
        reply = (_) => '00$data';
        final result = (
          await send(),
          await raw('QVX:${data.split('=').first}'),
        );
        expect(result, (true, data));
      }
    });

    test('discovery and probe accept a model beginning with ER', () async {
      reply = (_) => '00ERRA-100';
      expect(
        ((await discover())?['name'], await probe()),
        ('ERRA-100', ProbeResult.unprotected),
      );
    });

    final telemetry = _TelemetryService();
    final driver = PanasonicDriver(service: telemetry);
    ProjectorNode node() => ProjectorNode(
      id: 'local',
      name: 'Local',
      ipAddress: host,
      port: port,
      x: 0,
      y: 0,
    );

    test('a rejected model query stops polling before any follow-up', () async {
      reply = (_) => '00ERR3';
      expect(await driver.poll(node()), isNull);
      expect(commands, ['00QID\r']);
    });

    test(
      'telemetry keeps ER data and distinguishes no signal from failure',
      () async {
        final values = {
          '00QID\r': 'PT-RZ21K',
          '00QIN\r': 'ERWI0=+00384',
          '00QVX:NSGS1\r': 'NSGS1=ERRS2=F305',
        };
        reply = (cmd) => '00${values[cmd] ?? '001'}';
        final data = await driver.poll(node());
        expect((data?.input, data?.signal), ('ERWI0=+00384', 'ERRS2=F305'));
        values['00QVX:NSGS1\r'] = 'ER401';
        expect((await driver.pollHealth(node())).signal, 'NO SIGNAL');
        values['00QVX:NSGS1\r'] = 'ER402';
        expect((await driver.pollHealth(node())).signal, 'SIGNAL UNKNOWN');
      },
    );

    test(
      'valid measurements and a confirmed open shutter survive polling',
      () async {
        reply = (cmd) => switch (cmd) {
          '00QID\r' => '00PT-RZ21K',
          '00QSN\r' => '00ER-001',
          '00QSH\r' => '000',
          '00QVX:RTMS1\r' => '00RTMS1=1000',
          '00QVX:VMOI2\r' => '00VMOI2=230',
          _ => '00001',
        };
        final data = await driver.poll(node());
        expect(data?.serialNumber, 'ER-001');
        expect(data?.runtime, '1000H');
        expect(data?.acVoltage, '230V');
        expect(data?.shutterKnown, isTrue);
        expect(data?.shutterStatus, ShutterStatus.open);
      },
    );

    test(
      'failed telemetry fields do not become measurements or an open shutter',
      () async {
        reply = (cmd) => cmd == '00QID\r' ? '00PT-RZ21K' : 'ERR3';
        final data = await driver.poll(node());
        expect(
          (
            data?.serialNumber,
            data?.input,
            data?.runtime,
            data?.acVoltage,
            data?.shutterKnown,
            data?.shutterStatus,
          ),
          ('-', '-', '-', '-', false, ShutterStatus.closed),
        );
      },
    );

    test('a transport failure after QID is not a measurement', () async {
      greeting = 'NTCONTROL 0';
      reply = (_) {
        greeting = 'INVALID';
        return '00ERRA-100';
      };
      final data = await driver.poll(node());
      expect(data?.modelName, 'ERRA-100');
      expect(
        (
          data?.serialNumber,
          data?.input,
          data?.signal,
          data?.runtime,
          data?.acVoltage,
        ),
        ('-', '-', 'SIGNAL UNKNOWN', '-', '-'),
      );
      expect(commands, ['00QID\r']);
    });
  });
}

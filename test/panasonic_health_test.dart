import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/panasonic_protocol_service.dart';

void main() {
  test(
    'reads Class 2 inputs and names, then switches by the advertised ID',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final replies = {
        '%2INST ?': '%2INST=31 32 3A',
        '%2INNM ?31': '%2INNM=HDMI 1',
        '%2INNM ?32': '%2INNM=HDMI 2',
        '%2INNM ?3A': '%2INNM=SDI',
        '%2INPT ?': '%2INPT=32',
        '%2INPT 3A': '%2INPT=OK',
      };
      final commands = <String>[];
      server.listen((socket) {
        socket.write('PJLINK 0\r');
        socket.listen((bytes) {
          final command = ascii.decode(bytes).trim();
          commands.add(command);
          socket.write('${replies[command] ?? "%2INPT=ERR2"}\r');
          socket.close();
        });
      });
      final service = PanasonicProtocolService();
      final status = await service.queryInputs(
        '127.0.0.1',
        '',
        port: server.port,
      );
      expect(status?.protocolClass, 2);
      expect(status?.current, '32');
      expect(status?.inputs.map((input) => (input.id, input.name)).toList(), [
        ('31', 'HDMI 1'),
        ('32', 'HDMI 2'),
        ('3A', 'SDI'),
      ]);
      expect(
        await service.selectInput('127.0.0.1', '', 2, '3A', port: server.port),
        isTrue,
      );
      expect(commands, unorderedEquals(replies.keys));
    },
  );

  test('Class 1 uses only the advertised terminals and labels ambiguous types generically', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final replies = {
      '%2INST ?': '%2INST=ERR1',
      '%1INST ?': '%1INST=11 33',
      '%1INPT ?': '%1INPT=33',
    };
    server.listen((socket) {
      socket.write('PJLINK 0\r');
      socket.listen((bytes) {
        socket.write(
          '${replies[ascii.decode(bytes).trim()] ?? "%1INPT=ERR1"}\r',
        );
        socket.close();
      });
    });
    final status = await PanasonicProtocolService().queryInputs(
      '127.0.0.1',
      '',
      port: server.port,
    );
    expect(status?.protocolClass, 1);
    expect(status?.inputs.map((input) => (input.id, input.name, input.named)), [
      ('11', 'RGB 1', false),
      ('33', 'Digital 3', false),
    ]);
  });

  for (final (reply, expected) in [
    ('000000', 'NO ERRORS'),
    ('102000', 'Fan warning; Temperature error'),
    ('000', 'N/A (PJLink response: %1ERST=000)'),
  ]) {
    test('PJLink status $reply uses the standard query syntax', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final commands = <String>[];
      server.listen((socket) {
        socket.write('PJLINK 0\r');
        socket.listen((bytes) {
          commands.add(ascii.decode(bytes));
          socket.write('%1ERST=$reply\r');
          socket.close();
        });
      });
      final status = await PanasonicProtocolService().queryPjlinkErrors(
        '127.0.0.1',
        '',
        port: server.port,
      );
      expect(commands, ['%1ERST ?\r']);
      expect(status, expected);
    });
  }
}

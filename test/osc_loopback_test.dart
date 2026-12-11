import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:osc/osc.dart';
import 'package:projector_grid/core/services/osc_service.dart';

void main() {
  test('OSC receives a command over UDP', () async {
    final service = OscService();
    addTearDown(service.stop);
    final loopback = InternetAddress.loopbackIPv4;
    final reservation = await RawDatagramSocket.bind(loopback, 0);
    final port = reservation.port;
    reservation.close();
    final received = Completer<({String command, bool all})>();
    service.onCommand = ({required ntcontrolCmd, groupId, all = false}) async {
      received.complete((command: ntcontrolCmd, all: all));
    };
    await service.start(
      networkDevice: loopback.address,
      receivePort: port,
      sendIp: loopback.address,
      sendPort: port,
    );
    expect(service.isActive, isTrue);

    final sender = await RawDatagramSocket.bind(loopback, 0);
    addTearDown(sender.close);
    sender.send(
      OSCMessage('/pgrid/all/shutter/open', arguments: []).toBytes(),
      loopback,
      port,
    );
    expect(await received.future.timeout(const Duration(seconds: 3)), (
      command: 'OSH:0',
      all: true,
    ));
  });
}

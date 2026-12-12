import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/datagram_socket.dart';

import 'flutter_test_config.dart' show verifyNoNetworkAccess;

void main() {
  // Use the unspecified address and port zero, never a LAN destination.
  final denied = throwsA(
    isA<TestFailure>().having(
      (error) => error.message,
      'message',
      allOf(contains('Unexpected network access'), contains('0.0.0.0')),
    ),
  );

  test(
    'teardown detects a TCP attempt even if the driver catches it',
    () async {
      try {
        final socket = await Socket.connect(InternetAddress.anyIPv4, 0);
        socket.destroy();
        fail('Unexpected TCP connection');
      } on SocketException {
        // Simulate a driver reporting offline instead of propagating the error.
      }
      expect(verifyNoNetworkAccess, denied);
      verifyNoNetworkAccess(); // The next test must start with a clean record.
    },
  );

  test('HTTP requests are denied and recorded before connecting', () async {
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    await expectLater(
      () => client.getUrl(Uri.parse('http://0.0.0.0:0/')),
      throwsA(isA<SocketException>()),
    );
    expect(verifyNoNetworkAccess, denied);
  });

  test('bindDatagram models offline UDP even on loopback', () async {
    await expectLater(
      bindDatagram(InternetAddress.loopbackIPv4, 0).then((socket) {
        socket.close();
        fail('Unexpected UDP socket');
      }),
      throwsA(
        isA<SocketException>().having(
          (error) => error.message,
          'message',
          'UDP unavailable in tests',
        ),
      ),
    );
  });
}

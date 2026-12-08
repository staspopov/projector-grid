import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/christie_discovery_service.dart';

void main() {
  for (final status in [401, 403]) {
    test(
      'Generic HTTP $status does not identify a Christie projector',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          request.response.statusCode = status;
          await request.response.close();
        });
        expect(
          await ChristieDiscoveryService().probe('127.0.0.1', server.port),
          isNull,
        );
      },
    );
  }
  test('An open HTTP port alone does not create a projector card', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('<html>Not a projector</html>');
      await request.response.close();
    });
    expect(
      await ChristieDiscoveryService().probe('127.0.0.1', server.port),
      isNull,
    );
  });
  test('An unavailable address does not create a projector card', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close(force: true);
    expect(await ChristieDiscoveryService().probe('127.0.0.1', port), isNull);
  });
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/projector_probe_result.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/domain/projector_telemetry.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/panasonic_driver.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/projector_driver_registry.dart';
import 'package:projector_grid/features/workspace/presentation/providers/event_log_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';

void main() {
  WorkspaceNotifier workspaceFor(
    _PanasonicStub driver,
    int count, {
    void Function(ProviderContainer)? onContainer,
  }) {
    final container = ProviderContainer(
      overrides: [
        workspaceProvider.overrideWith(
          () => WorkspaceNotifier(
            driverRegistry: ProjectorDriverRegistry(panasonicDriver: driver),
          ),
        ),
      ],
    );
    final listener = container.listen(workspaceProvider, (_, _) {});
    addTearDown(() {
      driver.release();
      listener.close();
      container.dispose();
    });
    final workspace = container.read(workspaceProvider.notifier);
    onContainer?.call(container);
    workspace.setNodes([
      for (var index = 0; index < count; index++)
        ProjectorNode(
          id: '$index',
          name: 'Panasonic $index',
          ipAddress: '127.0.0.1',
          connectionStatus: ConnectionStatus.connected,
          x: 0,
          y: 0,
        ),
    ]);
    return workspace;
  }

  test(
    'full polling starts the next node while the first is still waiting',
    () async {
      final driver = _PanasonicStub();
      final workspace = workspaceFor(driver, 17);
      final all = workspace.refreshAll();
      await driver.lastFull.future.timeout(const Duration(seconds: 2));
      expect(driver.fullFinished.contains('0'), isFalse);
      expect(driver.fullFinished, contains('16'));
      expect(driver.peakFullReads, 16);
      driver.release();
      await all;
      expect(driver.fullFinished.length, 17);
    },
  );

  test(
    'fast health polling keeps running while another node is stalled',
    () async {
      final driver = _PanasonicStub();
      workspaceFor(driver, 13);
      await driver.lastHealthRepeated.future.timeout(
        const Duration(seconds: 7),
      );
      expect(driver.healthCalls['0'], 1);
      expect(driver.healthCalls['12'], greaterThanOrEqualTo(2));
      driver.release();
    },
  );

  test('unknown full poll keeps a shutter changed during the read', () async {
    final driver = _ShutterStub();
    late ProviderContainer container;
    final workspace = workspaceFor(
      driver,
      1,
      onContainer: (value) => container = value,
    );
    ProjectorNode card() => container.read(workspaceProvider).single;

    final pending = workspace.refreshAll();
    await driver.started.future;
    expect(card().shutterStatus, ShutterStatus.closed);
    await workspace.sendCommandToAll('OSH:0');
    expect(card().shutterStatus, ShutterStatus.open);
    driver.release();
    await pending;
    expect(card().serialNumber, 'updated');
    expect(card().shutterStatus, ShutterStatus.open);

    driver.shutterKnown = true;
    await workspace.refreshAll();
    expect(card().shutterStatus, ShutterStatus.closed);
  });

  testWidgets('delayed QSH applies only 0 and 1', (tester) async {
    final driver = _ShutterStub()..release();
    late ProviderContainer container;
    final workspace = workspaceFor(
      driver,
      1,
      onContainer: (value) => container = value,
    );
    try {
      for (final (reply, expected) in [
        ('2', ShutterStatus.closed),
        ('', ShutterStatus.closed),
        ('00', ShutterStatus.closed),
        ('0', ShutterStatus.open),
        (null, ShutterStatus.open),
        ('ERR3', ShutterStatus.open),
        ('1', ShutterStatus.closed),
      ]) {
        driver.qsh = reply;
        driver.queries.clear();
        await workspace.sendCommandToAll('POF');
        await tester.pump(const Duration(seconds: 5));
        expect(driver.queries, ['QSH']);
        expect(
          container.read(workspaceProvider).single.shutterStatus,
          expected,
          reason: 'QSH reply: $reply',
        );
      }
    } finally {
      // Stop periodic polling before the fake clock checks pending timers.
      container.dispose();
    }
  });

  test('Panasonic health polling logs signal loss and recovery', () async {
    final driver = _PanasonicStub()..release();
    late ProviderContainer container;
    final workspace = workspaceFor(
      driver,
      1,
      onContainer: (value) => container = value,
    );
    await workspace.refreshAll();
    List<String> signalEvents() => container
        .read(eventLogProvider)
        .map((event) => event.message)
        .where((message) => message.startsWith('Signal '))
        .toList();
    Future<void> waitForSignal(String expected) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (container.read(workspaceProvider).single.signal != expected) {
        if (DateTime.now().isAfter(deadline)) fail('Expected $expected');
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    driver.signal = 'NO SIGNAL';
    await waitForSignal('NO SIGNAL');
    await workspace.refreshAll();
    expect(signalEvents(), ['Signal lost: HDMI 1 — NO SIGNAL']);

    driver.signal = '1920x1080 60Hz';
    await waitForSignal(driver.signal);
    expect(signalEvents(), [
      'Signal restored: HDMI 1 — 1920x1080 60Hz',
      'Signal lost: HDMI 1 — NO SIGNAL',
    ]);
  });
}

class _ShutterStub extends _PanasonicStub {
  final started = Completer<void>();
  bool shutterKnown = false;
  String? qsh;
  final queries = <String>[];

  @override
  Future<ProjectorTelemetry> poll(ProjectorNode node) async {
    if (!started.isCompleted) started.complete();
    await _blocked.future;
    return ProjectorTelemetry(
      serialNumber: 'updated',
      shutterKnown: shutterKnown,
      shutterStatus: shutterKnown ? ShutterStatus.closed : node.shutterStatus,
    );
  }

  @override
  Future<bool> sendLegacyCommand(ProjectorNode node, String command) async =>
      true;

  @override
  Future<String?> queryLegacyCommand(ProjectorNode node, String command) async {
    queries.add(command);
    return qsh;
  }
}

class _PanasonicStub extends PanasonicDriver {
  final _blocked = Completer<void>();
  final lastFull = Completer<void>();
  final lastHealthRepeated = Completer<void>();
  final fullFinished = <String>{};
  final healthCalls = <String, int>{};
  var activeFullReads = 0;
  var peakFullReads = 0;
  var signal = '1920x1080 60Hz';

  void release() {
    if (!_blocked.isCompleted) _blocked.complete();
  }

  @override
  Future<ProbeResult> probe(ProjectorNode node) async => ProbeResult.online;

  @override
  Future<ProjectorTelemetry?> poll(ProjectorNode node) async {
    activeFullReads++;
    if (activeFullReads > peakFullReads) peakFullReads = activeFullReads;
    if (node.id == '0') await _blocked.future;
    await Future<void>.delayed(Duration.zero);
    activeFullReads--;
    fullFinished.add(node.id);
    if (node.id == '16') lastFull.complete();
    return ProjectorTelemetry(
      powerStatus: PowerStatus.on,
      input: 'HDMI 1',
      signal: signal,
    );
  }

  @override
  Future<({PowerStatus? power, String errors, String input, String signal})>
  pollHealth(ProjectorNode node) async {
    final calls = healthCalls.update(
      node.id,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
    if (node.id == '0') await _blocked.future;
    if (node.id == '12' && calls == 2) lastHealthRepeated.complete();
    return (
      power: PowerStatus.on,
      errors: 'NO ERRORS',
      input: 'HDMI 1',
      signal: signal,
    );
  }
}

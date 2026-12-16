import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/panasonic_protocol_service.dart';
import 'package:projector_grid/core/services/projector_probe_result.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/domain/projector_telemetry.dart';
import 'package:projector_grid/features/workspace/domain/scheduled_task.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_driver.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/panasonic_driver.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/projector_driver_registry.dart';
import 'package:projector_grid/features/workspace/presentation/providers/app_settings_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/event_log_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/poll_status_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/project_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/scheduled_tasks_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';

class _Panasonic extends PanasonicDriver {
  final reads = <Completer<ProjectorTelemetry>>[];
  final commands = <String>[];
  final sent = Completer<bool>();
  final health = Completer<String>();
  int healthCalls = 0;
  int queries = 0;
  final shutter = Completer<String>();
  final ignition = Completer<void>();
  final ignitionTargets = <String>[];

  @override
  Future<void> igniteAllLamps(
    ProjectorNode node, {
    required String servicePassword,
    void Function(String message)? onProgress,
  }) async {
    ignitionTargets.add(node.id);
    await ignition.future;
    onProgress?.call('late progress');
  }

  @override
  Future<ProbeResult> probe(ProjectorNode node) async => ProbeResult.online;
  @override
  Future<ProjectorTelemetry> poll(ProjectorNode node) {
    final read = Completer<ProjectorTelemetry>();
    reads.add(read);
    return read.future;
  }

  @override
  Future<({PowerStatus? power, String errors, String input, String signal})>
  pollHealth(ProjectorNode node) async {
    healthCalls++;
    return (
      power: PowerStatus.on,
      errors: '-',
      input: 'HDMI',
      signal: await health.future,
    );
  }

  @override
  Future<bool> sendLegacyCommand(ProjectorNode node, String command) {
    commands.add(command);
    return sent.future;
  }

  @override
  Future<String?> queryLegacyCommand(ProjectorNode node, String command) async {
    queries++;
    return shutter.future;
  }
}

class _Christie extends ChristieDriver {
  bool disposed = false;
  final events = StreamController<ChristieSignalUpdate>.broadcast();
  @override
  Stream<ChristieSignalUpdate> get signalUpdates => events.stream;
  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

ProjectorNode card([int id = 0]) => ProjectorNode(
  id: '$id',
  name: 'test',
  ipAddress: '127.0.0.1',
  x: 0,
  y: 0,
  connectionStatus: ConnectionStatus.connected,
);

// Keep the file read in the widget test clock so subsequent periodic timers
// are advanced by pump, including those installed on a reopen.
class _LocalProject extends ProjectStateNotifier {
  @override
  Future<String> readProjectFile(String path) async =>
      File(path).readAsStringSync();
}

class _Rig {
  late _Panasonic pan;
  late _Christie christie;
  late final container = ProviderContainer(
    overrides: [
      projectStateProvider.overrideWith(_LocalProject.new),
      scheduledTasksProvider.overrideWith(
        () => ScheduledTasksNotifier(clock: () => DateTime(2026)),
      ),
      workspaceProvider.overrideWith(
        () => WorkspaceNotifier(
          createRegistry: () => ProjectorDriverRegistry(
            panasonicDriver: pan = _Panasonic(),
            christieDriver: christie = _Christie(),
          ),
        ),
      ),
    ],
  );
  late final ws = container.read(workspaceProvider.notifier);
  late final project = container.read(projectStateProvider.notifier);
  List<ProjectorNode> get nodes => container.read(workspaceProvider);
  PollStatus get status => container.read(pollStatusProvider);
  _Rig() {
    container.listen(projectStateProvider, (_, _) {});
    container.listen(pollStatusProvider, (_, _) {});
    ws.setNodes([card()]);
  }
}

void _sessionTest(String name, Future<void> Function(WidgetTester, _Rig) body) {
  testWidgets(name, (tester) async {
    final rig = _Rig();
    try {
      await body(tester, rig);
    } finally {
      rig.container.dispose();
      await tester.pump(Duration.zero);
    }
  });
}

void main() {
  _sessionTest(
    'New releases active and queued refreshes without a device reply',
    (tester, r) async {
      r.ws.setNodes(List.generate(20, card));
      final old = r.pan;
      var finished = false;
      unawaited(
        r.ws.refreshAll().then((_) {
          finished = true;
        }),
      );
      await tester.pump();
      expect(old.reads, hasLength(16));
      await r.ws.refreshAll();
      r.project.newProject();
      await tester.pump();
      expect(finished, isTrue);
      expect(r.status.isPolling, isFalse);
      expect(r.status.lastCompletedAt, isNull);
      for (final read in old.reads) {
        read.complete(ProjectorTelemetry());
      }
      await tester.pump();
      expect(old.reads, hasLength(16));
      expect(r.status.lastCompletedAt, isNull);
    },
  );

  for (final failure in [false, true]) {
    _sessionTest(
      'late full read and finally cannot touch identical B (error: $failure)',
      (tester, r) async {
        unawaited(r.ws.refreshAll());
        await tester.pump();
        final old = r.pan.reads.single;
        r.project.newProject();
        r.ws.setNodes([card()]);
        unawaited(r.ws.refreshAll());
        await tester.pump();
        if (failure) {
          old.completeError(Exception('late'));
        } else {
          old.complete(ProjectorTelemetry(serialNumber: 'A'));
        }
        await tester.pump();
        expect(r.nodes.single.serialNumber, '-');
        expect(r.nodes.single.connectionStatus, ConnectionStatus.connected);
        expect(r.status.isPolling, isTrue);
        expect(r.status.lastCompletedAt, isNull);
        r.pan.reads.single.complete(ProjectorTelemetry(serialNumber: 'B'));
        await tester.pump();
        expect(r.nodes.single.serialNumber, 'B');
        expect(r.status.isPolling, isFalse);
      },
    );
  }

  _sessionTest('old Christie stream cannot update same endpoint', (
    tester,
    r,
  ) async {
    final old = r.christie;
    final node = card().copyWith(brand: ProjectorBrand.christie);
    r.ws.setNodes([node]);
    r.project.newProject();
    r.ws.setNodes([node]);
    old.events.add(
      ChristieSignalUpdate(node, ProjectorTelemetry(signal: 'stale')),
    );
    await tester.pump();
    expect(r.nodes.single.signal, isNot('stale'));
    expect(old.disposed, isTrue);
    expect(old.events.hasListener, isFalse);
    expect(r.christie.events.hasListener, isTrue);
  });

  _sessionTest('old Panasonic health and delayed shutter check are retired', (
    tester,
    r,
  ) async {
    final old = r.pan;
    old.sent.complete(true);
    await r.ws.sendCommandToAll('PON');
    expect(old.healthCalls, 1);
    r.project.newProject();
    r.ws.setNodes([card()]);
    old.health.complete('late');
    await tester.pump(const Duration(seconds: 9));
    expect(r.nodes.single.signal, isNot('late'));
    expect(old.queries + r.pan.queries, 0);
  });

  _sessionTest('a shutter read already sent by A cannot update B', (
    tester,
    r,
  ) async {
    final old = r.pan;
    old.sent.complete(true);
    await r.ws.sendCommandToAll('PON');
    await tester.pump(const Duration(seconds: 8));
    expect(old.queries, 1);
    r.project.newProject();
    r.ws.setNodes([card()]);
    old.shutter.complete('0');
    await tester.pump();
    expect(r.nodes.single.shutterStatus, ShutterStatus.closed);
  });

  _sessionTest('retiring a lamp workflow drops progress and follow-up work', (
    tester,
    r,
  ) async {
    final old = r.pan;
    r.ws.setNodes([card(), card(1)]);
    r.ws.selectAll();
    final pending = r.ws.igniteSelected();
    expect(old.ignitionTargets, ['0']);
    final log = r.container.read(eventLogProvider);
    r.project.newProject();
    r.ws.setNodes([card(), card(1)]);
    await pending;
    old.ignition.complete();
    await tester.pump();
    expect(r.container.read(eventLogProvider), same(log));
    expect(old.ignitionTargets, ['0']);
    expect(r.pan.ignitionTargets, isEmpty);
    expect(r.pan.reads, isEmpty);
  });

  _sessionTest(
    'retired batch never sends the next 100 or applies optimistic results',
    (tester, r) async {
      final old = r.pan;
      r.ws.setNodes(List.generate(101, card));
      var complete = false;
      final command = r.ws.sendCommandToAll('OSH:0').then((_) {
        complete = true;
      });
      expect(old.commands, hasLength(100));
      r.project.newProject();
      r.ws.setNodes([card()]);
      await tester.pump();
      expect(complete, isTrue);
      old.sent.complete(true);
      await command;
      await tester.pump();
      expect(old.commands, hasLength(100));
      expect(r.nodes.single.shutterStatus, ShutterStatus.closed);
    },
  );

  _sessionTest('scheduler stops its pass and leaves matching tasks untouched', (
    tester,
    r,
  ) async {
    r.ws.setPollingInterval(3600);
    final old = r.pan;
    final tasks = r.container.read(scheduledTasksProvider.notifier);
    ScheduledTask task(String name) => ScheduledTask(
      id: name,
      name: name,
      command: name,
      commandLabel: name,
      target: ScheduleTarget.all,
      scheduleType: ScheduleType.once,
      oneTimeAt: DateTime(2000),
    );
    tasks.loadTasks([task('first'), task('second')]);
    await tester.pump(const Duration(minutes: 1));
    expect(old.commands, ['first']);
    r.project.newProject();
    r.ws.setNodes([card()]);
    tasks.loadTasks([task('first')]);
    old.sent.complete(true);
    await tester.pump();
    expect(r.container.read(scheduledTasksProvider).single.lastRunAt, isNull);
    expect(old.commands, ['first']);
    expect(r.pan.commands, isEmpty);
  });

  test('concurrent Open and New cannot replace a pending Open', () async {
    final r = _Rig();
    addTearDown(r.container.dispose);
    final dir = Directory.systemTemp.createTempSync('grid-switch-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/test.pgrid')
      ..writeAsStringSync(jsonEncode({'version': 3, 'nodes': []}));
    final first = r.project.openProject(file.path);
    expect(r.project.newProject(), isFalse);
    final second = r.project.openProject(file.path);
    expect(r.nodes, hasLength(1));
    expect(await second, isFalse);
    expect(await first, isTrue);
    expect(r.container.read(projectStateProvider).sessionId, 1);
  });

  test('guard spans confirmation and rejects edits even on dirty A', () async {
    final r = _Rig();
    addTearDown(r.container.dispose);
    final confirm = Completer<bool>();
    final first = r.project.changeProject(
      create: true,
      confirm: () => confirm.future,
    );
    expect(r.project.newProject(), isFalse);
    expect(await r.project.changeProject(create: true), isFalse);
    r.ws.setNodes([card().copyWith(x: 80)]);
    confirm.complete(true);
    expect(await first, isFalse);
    expect(r.nodes.single.x, 80);
    expect(r.container.read(projectStateProvider).isDirty, isTrue);
    expect(
      await r.project.changeProject(create: true, confirm: () async => false),
      isFalse,
    );
    await expectLater(
      r.project.changeProject(
        create: true,
        confirm: () async => throw StateError('failed'),
      ),
      throwsStateError,
    );
    expect(r.project.newProject(), isTrue);
  });

  test('edits during file read abort Open without retiring A', () async {
    final r = _Rig();
    addTearDown(r.container.dispose);
    final dir = Directory.systemTemp.createTempSync('grid-edit-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/test.pgrid')
      ..writeAsStringSync('{"nodes":[]}');
    final old = r.christie;
    final opening = r.project.openProject(file.path);
    r.ws.setNodes([card().copyWith(x: 60)]);
    expect(await opening, isFalse);
    expect(r.nodes.single.x, 60);
    expect(old.disposed, isFalse);
    expect(await r.project.openProject(file.path), isTrue);
  });

  _sessionTest('cancel and malformed Open preserve live A and its refresh', (
    tester,
    r,
  ) async {
    final old = r.christie;
    final refresh = r.ws.refreshAll();
    await tester.pump();
    expect(
      await r.project.changeProject(create: true, confirm: () async => false),
      isFalse,
    );
    final dir = Directory.systemTemp.createTempSync('grid-error-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/broken.pgrid')
      ..writeAsStringSync('{"nodes":[],"scheduledTasks":[0]}');
    expect(await r.project.openProject(file.path), isFalse);
    expect(old.disposed, isFalse);
    expect(old.events.hasListener, isTrue);
    expect(r.status.isPolling, isTrue);
    r.pan.reads.single.complete(ProjectorTelemetry(serialNumber: 'still A'));
    await refresh;
    expect(r.nodes.single.serialNumber, 'still A');
  });

  _sessionTest(
    'A A B A opens once per session and preserves the polling interval',
    (tester, r) async {
      final dir = Directory.systemTemp.createTempSync('grid-repeat-');
      addTearDown(() => dir.deleteSync(recursive: true));
      r.ws.setPollingInterval(10);
      final settings = r.container.listen(appSettingsProvider, (_, _) {});
      for (final name in ['A', 'A', 'B', 'A']) {
        final monitoring = name == 'B';
        r.container
            .read(appSettingsProvider.notifier)
            .setMonitoringView(monitoring);
        final file = File('${dir.path}/$name.pgrid')
          ..writeAsStringSync(
            jsonEncode({
              'version': 3,
              'nodes': [
                {
                  'id': '0',
                  'name': name,
                  'ipAddress': '127.0.0.1',
                  'port': 1024,
                  'login': '',
                  'password': '',
                  'x': 0,
                  'y': 0,
                },
              ],
            }),
          );
        final old = r.christie;
        final previous = r.pan;
        expect(await r.project.openProject(file.path), isTrue);
        await tester.pump();
        expect(old.disposed, isTrue);
        expect(old.events.hasListener, isFalse);
        expect(r.christie.events.hasListener, isTrue);
        expect(settings.read().isMonitoringView, monitoring);
        if (previous.reads.isNotEmpty) {
          previous.reads.last.complete(
            ProjectorTelemetry(serialNumber: 'previous'),
          );
          await tester.pump();
          expect(r.nodes.single.serialNumber, '-');
          expect(r.status.lastCompletedAt, isNull);
        }
        expect(r.status.isPolling, isTrue);
        r.pan.reads.single.complete(ProjectorTelemetry(serialNumber: name));
        await tester.pump();
        expect(r.status.isPolling, isFalse);
        expect(r.nodes.single.serialNumber, name);
        r.pan.health.complete('ok');
        await tester.pump(const Duration(seconds: 10));
        expect(r.pan.reads, hasLength(2));
      }
    },
  );

  _sessionTest('old completions cannot free slots in a full new queue', (
    tester,
    r,
  ) async {
    r.ws.setNodes(List.generate(18, card));
    final old = r.pan;
    final first = r.ws.refreshAll();
    await tester.pump();
    r.project.newProject();
    r.ws.setNodes(List.generate(18, card));
    final second = r.ws.refreshAll();
    await tester.pump();
    expect(r.pan.reads, hasLength(16));
    for (final read in old.reads) {
      read.complete(ProjectorTelemetry());
    }
    await first;
    await tester.pump();
    expect(r.pan.reads, hasLength(16));
    expect(r.status.isPolling, isTrue);
    for (final read in r.pan.reads) {
      read.complete(ProjectorTelemetry());
    }
    await tester.pump();
    expect(r.pan.reads, hasLength(18));
    for (final read in r.pan.reads.skip(16)) {
      read.complete(ProjectorTelemetry());
    }
    await second;
    expect(r.status.isPolling, isFalse);
  });

  for (final pjlink in [false, true]) {
    test(
      'Panasonic dispose closes a pending handshake (PJLink: $pjlink)',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final accepted = Completer<Socket>();
        var connections = 0;
        final subscription = server.listen((socket) {
          connections++;
          if (!accepted.isCompleted) {
            accepted.complete(socket);
          } else {
            socket.destroy();
          }
        });
        final service = PanasonicProtocolService();
        addTearDown(() async {
          service.dispose();
          await subscription.cancel();
          await server.close();
        });
        final request = pjlink
            ? service.queryPjlinkErrors('127.0.0.1', '', port: server.port)
            : service.sendRawCommand('127.0.0.1', server.port, '', '', 'QPW');
        final peer = await accepted.future;
        addTearDown(peer.destroy);
        final bytes = peer.expand((part) => part).toList();
        service.dispose();
        expect(await bytes.timeout(const Duration(seconds: 2)), isEmpty);
        await request;
        await service.probeProjector('127.0.0.1', server.port, '', '');
        expect(connections, 1);
      },
    );
  }
}

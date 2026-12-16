import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/panasonic_protocol_service.dart';
import 'package:projector_grid/core/services/projector_probe_result.dart';
import 'package:projector_grid/features/workspace/domain/christie_network.dart';
import 'package:projector_grid/features/workspace/domain/projector_group.dart';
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
import 'package:projector_grid/features/workspace/presentation/providers/selection_provider.dart';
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
  final controls = <String>[];
  final accepted = Completer<bool>();
  @override
  Future<bool> setControl(ProjectorNode node, String code, Object? value) {
    controls.add(node.ipAddress);
    return accepted.future;
  }

  Completer<ChristieSettingsResult>? pendingSettings;
  int networkChanges = 0;
  @override
  Future<ChristieSettingsResult> changeNetwork(
    ProjectorNode node,
    ChristieNetworkSettings settings,
  ) async {
    networkChanges++;
    if (pendingSettings != null) return pendingSettings!.future;
    return ChristieSettingsResult.accepted;
  }

  final probes = <String>[];
  @override
  Future<ProbeResult> probe(ProjectorNode node) async {
    probes.add(node.ipAddress);
    return ProbeResult.offline;
  }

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
  _sessionTest('Christie timer never refreshes replacement connection', (
    tester,
    r,
  ) async {
    r.ws.setNodes([card().copyWith(brand: ProjectorBrand.christie)]);
    r.christie.accepted.complete(true);
    await r.ws.sendCommandToAll('PON');
    r.ws.updateNode('0', '127.0.0.2', 1024, '', '', ProjectorBrand.christie);
    await tester.pump();
    expect(r.christie.probes, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    expect(r.christie.probes, hasLength(1));
  });
  _sessionTest('stale Christie control cannot succeed or retarget', (
    tester,
    r,
  ) async {
    r.ws.setNodes([card().copyWith(brand: ProjectorBrand.christie)]);
    final n = r.nodes.single;
    final pending = r.ws.setChristieControl(n, 'TEST', 1);
    r.ws.updateNode('0', '127.0.0.2', 1024, '', '', ProjectorBrand.christie);
    r.christie.accepted.complete(true);
    final result = await pending;
    await r.ws.setChristieControl(n, 'TEST', 1);
    expect(r.christie.controls, [n.ipAddress]);
    expect(result, false);
  });
  void change(_Rig r, [int id = 0]) {
    final n = r.nodes[id];
    r.ws.updateNode(n.id, '127.0.0.2', n.port, n.login, n.password, n.brand);
  }

  group('endpoint ABA', () {
    void restore(_Rig r, [int id = 0]) {
      change(r, id);
      r.ws.undo();
    }

    _sessionTest('old QSH cannot overwrite fresh shutter telemetry', (
      tester,
      r,
    ) async {
      r.pan.sent.complete(true);
      r.pan.health.complete('ready');
      await r.ws.sendCommandToAll('PON');
      await tester.pump(const Duration(seconds: 8));
      expect(r.pan.queries, 1);
      restore(r);
      await tester.pump();
      r.pan.reads.single.complete(
        const ProjectorTelemetry(
          serialNumber: 'fresh',
          shutterStatus: ShutterStatus.closed,
        ),
      );
      await tester.pump();
      expect(r.nodes.single.serialNumber, 'fresh');
      r.pan.shutter.complete('0');
      await tester.pump();
      expect(r.nodes.single.shutterStatus, ShutterStatus.closed);
    });

    for (final deleted in [false, true]) {
      _sessionTest(
        'late shutter acknowledgement after ${deleted ? "delete and Undo" : "manual address restore"}',
        (tester, r) async {
          final original = r.nodes.single;
          final command = r.ws.sendCommandToAll('OSH:0');
          if (deleted) {
            r.ws.deleteNode(original.id);
            r.ws.undo();
          } else {
            change(r);
            r.ws.updateNode(
              original.id,
              original.ipAddress,
              original.port,
              original.login,
              original.password,
              original.brand,
            );
          }
          expect(r.nodes.single.ipAddress, original.ipAddress);
          r.pan.sent.complete(true);
          await command;
          expect(r.nodes.single.shutterStatus, ShutterStatus.closed);
        },
      );
    }

    _sessionTest(
      'restored card polls independently and ignores late full telemetry',
      (tester, r) async {
        final old = r.ws.refreshAll();
        await tester.pump();
        expect(r.pan.reads, hasLength(1));
        restore(r);
        await tester.pump();
        expect(r.pan.reads, hasLength(2));
        r.pan.reads.last.complete(
          const ProjectorTelemetry(serialNumber: 'fresh'),
        );
        await tester.pump();
        expect(r.nodes.single.serialNumber, 'fresh');
        r.pan.reads.first.complete(
          const ProjectorTelemetry(serialNumber: 'stale'),
        );
        await old;
        await tester.pump();
        expect(r.nodes.single.serialNumber, 'fresh');
        expect(r.pan.reads, hasLength(2));
      },
    );

    _sessionTest('retired full poll cannot remove the replacement poll', (
      tester,
      r,
    ) async {
      var released = false;
      final old = r.ws.refreshAll().then((_) {
        released = true;
      });
      await tester.pump();
      r.ws.deleteNode('0');
      r.ws.undo();
      await tester.pump();
      expect(released, isTrue);
      expect(r.pan.reads, hasLength(2));
      r.pan.reads.first.complete(
        const ProjectorTelemetry(serialNumber: 'stale'),
      );
      await old;
      await tester.pump();
      expect(r.nodes.single.serialNumber, '-');
      final next = r.ws.refreshAll();
      await tester.pump();
      expect(r.pan.reads, hasLength(2));
      r.pan.reads.last.complete(const ProjectorTelemetry(serialNumber: 'new'));
      await next;
      expect(r.nodes.single.serialNumber, 'new');
    });

    _sessionTest('Panasonic delay cannot query restored connection', (
      tester,
      r,
    ) async {
      r.pan.sent.complete(true);
      r.pan.health.complete('ready');
      await r.ws.sendCommandToAll('PON');
      restore(r);
      await tester.pump(const Duration(seconds: 9));
      expect(r.pan.queries, 0);
    });

    _sessionTest('Christie delay cannot probe restored connection', (
      tester,
      r,
    ) async {
      r.ws.setNodes([card().copyWith(brand: ProjectorBrand.christie)]);
      r.christie.accepted.complete(true);
      await r.ws.sendCommandToAll('PON');
      restore(r);
      await tester.pump();
      expect(r.christie.probes, ['127.0.0.1']);
      await tester.pump(const Duration(seconds: 1));
      expect(r.christie.probes, hasLength(1));
    });

    _sessionTest('old Christie stream cannot replace a fresh reading', (
      tester,
      r,
    ) async {
      r.ws.setNodes([card().copyWith(brand: ProjectorBrand.christie)]);
      final old = r.nodes.single;
      restore(r);
      await tester.pump();
      r.christie.events.add(
        ChristieSignalUpdate(
          r.nodes.single,
          const ProjectorTelemetry(modelName: 'fresh'),
        ),
      );
      r.christie.events.add(
        ChristieSignalUpdate(old, const ProjectorTelemetry(modelName: 'stale')),
      );
      await tester.pump();
      expect(r.nodes.single.modelName, 'fresh');
    });

    _sessionTest(
      'queued command skips restored card but sends to unchanged peers',
      (tester, r) async {
        r.ws.setNodes(List.generate(102, card));
        final pending = r.ws.sendCommandToAll('OSH:0');
        expect(r.pan.commands, hasLength(100));
        restore(r, 100);
        await tester.pump();
        r.pan.reads.single.complete(const ProjectorTelemetry());
        await tester.pump();
        expect(r.nodes[100].connectionStatus, ConnectionStatus.connected);
        r.pan.sent.complete(true);
        await pending;
        expect(r.pan.commands, hasLength(101));
        expect(r.nodes[100].shutterStatus, ShutterStatus.closed);
        expect(r.nodes[101].shutterStatus, ShutterStatus.open);
      },
    );

    _sessionTest(
      'late Christie network result cannot rewrite restored address',
      (tester, r) async {
        r.ws.setNodes([card().copyWith(brand: ProjectorBrand.christie)]);
        final original = r.nodes.single;
        final gate = r.christie.pendingSettings =
            Completer<ChristieSettingsResult>();
        final pending = r.ws.applyChristieSettings(
          original,
          network: const ChristieNetworkSettings(
            '192.0.2.2',
            '255.255.255.0',
            '192.0.2.1',
          ),
        );
        expect(r.christie.networkChanges, 1);
        restore(r);
        gate.complete(ChristieSettingsResult.accepted);
        await pending;
        expect(r.nodes.single.ipAddress, original.ipAddress);
        expect(r.ws.canRedo, true);
      },
    );

    _sessionTest(
      'old health query cannot block restored full poll or write signal',
      (tester, r) async {
        r.pan.sent.complete(true);
        await r.ws.sendCommandToAll('PON');
        expect(r.pan.healthCalls, 1);
        restore(r);
        await tester.pump();
        expect(r.pan.reads, hasLength(1));
        r.pan.reads.single.complete(const ProjectorTelemetry(signal: 'fresh'));
        await tester.pump();
        r.pan.health.complete('old');
        await tester.pump();
        expect(r.nodes.single.signal, 'fresh');
      },
    );

    _sessionTest(
      'retired reads keep their slot and stale queue entries are skipped',
      (tester, r) async {
        r.ws.setNodes(List.generate(17, card));
        final original = r.ws.refreshAll();
        await tester.pump();
        expect(r.pan.reads, hasLength(16));
        restore(r, 16);
        restore(r, 0);
        await tester.pump();
        expect(r.pan.reads, hasLength(16));
        r.pan.reads.first.complete(
          const ProjectorTelemetry(serialNumber: 'stale'),
        );
        await tester.pump();
        expect(r.pan.reads, hasLength(17));
        expect(r.nodes.first.serialNumber, '-');
        for (final read in r.pan.reads.skip(1)) {
          read.complete(const ProjectorTelemetry(serialNumber: 'live'));
        }
        await tester.pump();
        await original;
        expect(r.pan.reads, hasLength(18));
        r.pan.reads.last.complete(
          const ProjectorTelemetry(serialNumber: 'live'),
        );
        await tester.pump();
        expect(r.nodes.every((n) => n.serialNumber == 'live'), true);
        expect(r.status.isPolling, false);
      },
    );

    _sessionTest('redo of port change cannot revive prior shutter command', (
      tester,
      r,
    ) async {
      final n = r.nodes.single;
      r.ws.updateNode(
        n.id,
        n.ipAddress,
        n.port + 1,
        n.login,
        n.password,
        n.brand,
      );
      await tester.pump();
      r.pan.reads.single.complete(const ProjectorTelemetry());
      await tester.pump();
      final pending = r.ws.sendCommandToAll('OSH:0');
      expect(r.pan.commands, hasLength(1));
      r.ws.undo();
      r.ws.redo();
      r.pan.sent.complete(true);
      await pending;
      expect(r.nodes.single.port, n.port + 1);
      expect(r.nodes.single.shutterStatus, ShutterStatus.closed);
    });

    _sessionTest(
      'group, move, undo and telemetry preserve in-flight commands',
      (tester, r) async {
        final command = r.ws.sendCommandToAll('OSH:0');
        r.ws.addGroup(const ProjectorGroup(id: 'g', name: 'test', color: 1));
        r.ws.assignNodesToGroup(['0'], 'g');
        r.ws.setNodePositionsFromDrag('0', const Offset(20, 0), {
          '0': Offset.zero,
        });
        r.ws.endMove();
        r.ws.undo();
        r.ws.redo();
        final poll = r.ws.refreshAll();
        await tester.pump();
        r.pan.reads.single.complete(
          const ProjectorTelemetry(serialNumber: 'new'),
        );
        await poll;
        r.pan.sent.complete(true);
        await command;
        expect(r.nodes.single.serialNumber, 'new');
        expect(r.nodes.single.shutterStatus, ShutterStatus.open);
      },
    );
  });

  _sessionTest('late shutter command cannot update changed endpoint', (
    tester,
    r,
  ) async {
    final pending = r.ws.sendCommandToAll('OSH:0');
    change(r);
    r.pan.sent.complete(true);
    await pending;
    expect(r.nodes.single.shutterStatus, ShutterStatus.closed);
  });
  _sessionTest('queued batch skips a changed endpoint', (tester, r) async {
    r.ws.setNodes(List.generate(101, card));
    final pending = r.ws.sendCommandToAll('OSH:0');
    change(r, 100);
    r.pan.sent.complete(true);
    await pending;
    expect(r.pan.commands, hasLength(100));
    expect(r.nodes.first.shutterStatus, ShutterStatus.open);
  });
  _sessionTest('QSH timer does not follow a changed endpoint', (
    tester,
    r,
  ) async {
    r.pan.sent.complete(true);
    await r.ws.sendCommandToAll('PON');
    change(r);
    await tester.pump(const Duration(seconds: 9));
    expect(r.pan.queries, 0);
  });
  for (final redo in [false, true]) {
    _sessionTest(
      'pending QSH ignores endpoint restored by ${redo ? "redo" : "undo"}',
      (tester, r) async {
        change(r);
        if (redo) r.ws.undo();
        await tester.pump();
        r.pan.reads.first.complete(const ProjectorTelemetry());
        await tester.pump();
        if (r.pan.reads.length > 1) {
          r.pan.reads.last.complete(const ProjectorTelemetry());
          await tester.pump();
        }
        r.pan.sent.complete(true);
        await r.ws.sendCommandToAll('PON');
        await tester.pump(const Duration(seconds: 8));
        expect(r.pan.queries, 1);
        if (redo) {
          r.ws.redo();
        } else {
          r.ws.undo();
        }
        r.pan.shutter.complete('0');
        await tester.pump();
        expect(r.nodes.single.shutterStatus, ShutterStatus.closed);
      },
    );
  }
  _sessionTest('lamp sequence skips changed next endpoint', (tester, r) async {
    r.ws.setNodes([card(), card(1)]);
    r.ws.selectAll();
    final pending = r.ws.igniteSelected();
    change(r, 1);
    r.pan.ignition.complete();
    await tester.pump();
    for (final read in r.pan.reads) {
      read.complete(const ProjectorTelemetry());
    }
    await tester.pump();
    expect(r.pan.ignitionTargets, ['0']);
    await pending;
  });

  test('reported model takes priority over legacy labels', () {
    final legacy = card().copyWith(name: 'PT-RZ21K');
    expect(legacy.isRz21k, true);
    expect(legacy.copyWith(modelName: 'PT-DZ21K').isPanasonicLaser, false);
    expect(card().copyWith(modelName: 'PT-RZ21K').isPanasonicLaser, true);
    expect(card().copyWith(name: 'My RZ21K screen').isRz21k, false);
  });

  _sessionTest('Christie signal preserves label and allows pending Open', (
    tester,
    r,
  ) async {
    r.ws.setNodes([
      card().copyWith(brand: ProjectorBrand.christie, name: 'Boxer'),
    ]);
    final n = r.nodes.single;
    r.ws.saveBeforeMove();
    r.ws.setNodePositionsFromDrag(n.id, const Offset(20, 0), {
      n.id: Offset.zero,
    });
    r.ws.endMove();
    final gate = Completer<UnsavedChoice>();
    final dir = Directory.systemTemp.createTempSync('grid-signal-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/next.pgrid')
      ..writeAsStringSync('{"version":3,"nodes":[]}');
    final opening = r.project.changeProject(
      path: file.path,
      confirm: () => gate.future,
    );
    r.christie.events.add(
      ChristieSignalUpdate(
        n,
        const ProjectorTelemetry(modelName: 'Griffyn RGB', intakeTemp: '32'),
      ),
    );
    r.christie.events.add(
      ChristieSignalUpdate(n, const ProjectorTelemetry(intakeTemp: '33')),
    );
    await tester.pump();
    expect(r.nodes.single.name, 'Boxer');
    expect(r.nodes.single.effectiveModel, 'Griffyn RGB');
    gate.complete(UnsavedChoice.discard);
    await tester.pump();
    expect(await opening, true);
    expect(r.nodes, isEmpty);
  });

  _sessionTest('fresh Christie readings survive undo and redo', (
    tester,
    r,
  ) async {
    r.ws.setNodes([
      card().copyWith(brand: ProjectorBrand.christie, name: 'Griffyn RGB'),
    ]);
    final n = r.nodes.single;
    r.ws.setNodePositionsFromDrag(n.id, const Offset(20, 0), {
      n.id: Offset.zero,
    });
    r.ws.endMove();
    r.christie.events.add(
      ChristieSignalUpdate(
        n,
        const ProjectorTelemetry(modelName: 'Boxer', intakeTemp: '33'),
      ),
    );
    await tester.pump();
    r.ws.undo();
    expect(r.nodes.single.intakeTemp, '33');
    expect(r.nodes.single.effectiveModel, 'Boxer');
    expect(r.nodes.single.name, 'Griffyn RGB');
    r.ws.redo();
    expect(r.nodes.single.modelName, 'Boxer');
  });

  _sessionTest(
    'history restores only local endpoints and requests monitoring',
    (tester, r) async {
      r.ws.setNodes([
        card().copyWith(
          brand: ProjectorBrand.christie,
          modelName: 'Boxer',
          intakeTemp: '30',
        ),
      ]);
      final n = r.nodes.single;
      r.ws.updateNode(n.id, n.ipAddress, n.port, n.login, n.password, n.brand);
      expect(r.ws.canUndo, false);
      await r.ws.applyChristieSettings(
        n,
        network: const ChristieNetworkSettings(
          '192.0.2.2',
          '255.255.255.0',
          '192.0.2.1',
        ),
      );
      expect(r.christie.networkChanges, 1);
      await tester.pump();
      expect(r.nodes.single.modelName, isNull);
      r.christie.events.add(
        ChristieSignalUpdate(n, const ProjectorTelemetry(modelName: 'stale')),
      );
      await tester.pump();
      expect(r.nodes.single.modelName, isNull);
      r.ws.undo();
      await tester.pump();
      expect(r.nodes.single.ipAddress, n.ipAddress);
      expect(r.nodes.single.intakeTemp, '-');
      expect(r.nodes.single.modelName, isNull);
      expect(r.christie.probes, contains(n.ipAddress));
      r.ws.redo();
      await tester.pump();
      expect(r.nodes.single.ipAddress, '192.0.2.2');
      expect(r.christie.networkChanges, 1);
      expect(r.pan.commands, isEmpty);
    },
  );

  _sessionTest('batch addition and deletion each take one step', (
    tester,
    r,
  ) async {
    r.ws.addProjectors([
      for (int i = 1; i <= 2; i++) {'ip': '127.0.0.$i', 'status': 'auth_error'},
    ]);
    expect(r.nodes.length, 3);
    r.container
        .read(selectionProvider.notifier)
        .set(r.nodes.skip(1).map((n) => n.id).toSet());
    r.ws.deleteSelected();
    expect(r.nodes.length, 1);
    r.ws.undo();
    expect(r.nodes.length, 3);
    r.ws.undo();
    expect(r.nodes.length, 1);
    expect(r.ws.canUndo, false);
  });

  _sessionTest('poll preserves label and history', (tester, r) async {
    final refresh = r.ws.refreshAll();
    await tester.pump();
    r.pan.reads.single.complete(
      const ProjectorTelemetry(modelName: 'PT-RZ21K'),
    );
    await tester.pump();
    await refresh;
    expect(r.nodes.single.name, 'test');
    expect(r.nodes.single.isRz21k, true);
  });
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
    final oldTarget = r.nodes.single;
    r.project.newProject();
    r.ws.setNodes([node]);
    old.events.add(
      ChristieSignalUpdate(oldTarget, ProjectorTelemetry(signal: 'stale')),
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
    final confirm = Completer<UnsavedChoice>();
    final first = r.project.changeProject(
      create: true,
      confirm: () => confirm.future,
    );
    expect(r.project.newProject(), isFalse);
    expect(await r.project.changeProject(create: true), isFalse);
    r.ws.setNodes([card().copyWith(x: 80)]);
    confirm.complete(UnsavedChoice.discard);
    expect(await first, isFalse);
    expect(r.nodes.single.x, 80);
    expect(r.container.read(projectStateProvider).isDirty, isTrue);
    expect(
      await r.project.changeProject(
        create: true,
        confirm: () async => UnsavedChoice.cancel,
      ),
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
      await r.project.changeProject(
        create: true,
        confirm: () async => UnsavedChoice.cancel,
      ),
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

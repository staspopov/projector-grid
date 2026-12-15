import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/app/app.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/presentation/providers/event_log_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/project_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/scheduled_tasks_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/selection_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/projector_workspace.dart';

class _CancelledDialogs extends ProjectStateNotifier {
  int openAttempts = 0;
  int saveAsAttempts = 0;

  @override
  Future<bool> pickAndOpenProject() async {
    openAttempts++;
    return false;
  }

  @override
  Future<bool> saveProjectAs() async {
    saveAsAttempts++;
    return false;
  }
}

class _OfflineWorkspace extends WorkspaceNotifier {
  late ProviderContainer container;
  bool failInstall = false;

  @override
  void setNodes(List<ProjectorNode> nodes) {
    if (failInstall) throw StateError('installation failed');
    super.setNodes(nodes);
  }

  final refreshes = <(String?, String, String, String)>[];

  @override
  List<ProjectorNode> build() => [];

  @override
  Future<void> refreshAll() async {
    refreshes.add((
      container.read(projectStateProvider).currentFilePath,
      state.first.name,
      groups.firstOrNull?.name ?? '',
      container.read(scheduledTasksProvider).firstOrNull?.name ?? '',
    ));
  }
}

Map<String, dynamic> node(String name, {String id = 'same'}) => {
  'id': id,
  'name': name,
  'ipAddress': '127.0.0.1',
  'brand': 'christie',
  'port': 3002,
  'login': '',
  'password': '',
  'x': 20,
  'y': 40,
};

Map<String, dynamic> project(String name) => {
  'version': 3,
  'nodes': [
    {...node(name), 'groupId': name},
    {...node(name, id: 'second'), 'brand': 'panasonic'},
  ],
  'groups': [
    {'id': name, 'name': name, 'color': 1},
  ],
  'scheduledTasks': <dynamic>[
    {
      'id': name,
      'name': name,
      'command': 'test',
      'commandLabel': 'test',
      'target': 'group',
      'targetGroupId': name,
      'scheduleType': 'daily',
      'timeOfDay': '12:00',
      'enabled': false,
    },
  ],
};

void main() {
  late ProviderContainer container;
  late _CancelledDialogs controller;
  late _OfflineWorkspace workspace;
  late File a, b;
  ProjectState current() => container.read(projectStateProvider);
  List<ProjectorNode> nodes() => container.read(workspaceProvider);

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('grid-projects-');
    addTearDown(() => dir.deleteSync(recursive: true));
    a = File('${dir.path}/a.pgrid')
      ..writeAsStringSync(jsonEncode(project('A')));
    b = File('${dir.path}/b.pgrid')
      ..writeAsStringSync(jsonEncode(project('B')));
    workspace = _OfflineWorkspace();
    controller = _CancelledDialogs();
    container = ProviderContainer(
      overrides: [
        workspaceProvider.overrideWith(() => workspace),
        projectStateProvider.overrideWith(() => controller),
      ],
    );
    workspace.container = container;
    addTearDown(container.dispose);
    container.listen(projectStateProvider, (_, _) {});
    container.listen(selectionProvider, (_, _) {});
    controller.clearRecentProjects();
  });

  void move({bool finish = true}) {
    workspace.saveBeforeMove();
    workspace.setNodePositionsFromDrag('same', const Offset(20, 0), {
      'same': Offset(nodes().first.x, 40),
    });
    if (finish) workspace.endMove();
  }

  Future<void> prepareA({bool save = false}) async {
    await controller.openProject(a.path);
    workspace.refreshes.clear();
    move();
    move(finish: false);
    workspace.undo();
    container.read(selectionProvider.notifier).selectOnly('same');
    workspace.startMarqueeSelection(append: true);
    if (save) expect(await controller.saveProject(), isTrue);
    expect(current().isDirty, !save);
    expect(workspace.canUndo && workspace.canRedo, isTrue);
  }

  void corruptTasks() {
    final data = project('B');
    data['scheduledTasks'].add(42);
    b.writeAsStringSync(jsonEncode(data));
  }

  for (final save in [false, true]) {
    test('bad last task preserves A and both stacks (saved: $save)', () async {
      await prepareA(save: save);
      corruptTasks();
      await controller.openProject(b.path);
      expect(workspace.refreshes, isEmpty);
      expect(current().currentFilePath, a.path);
      expect(current().isDirty, !save);
      expect(nodes().first.name, 'A');
      expect(workspace.groups.single.name, 'A');
      expect(container.read(scheduledTasksProvider).single.name, 'A');
      expect(container.read(selectionProvider), {'same'});
      workspace.redo();
      expect(nodes().first.x, 60);
      expect(current().isDirty, isTrue);
      workspace.undo();
      workspace.undo();
      expect(nodes().first.x, 20);
    });
  }

  test('tracking survives a late decode failure', () async {
    await prepareA(save: true);
    corruptTasks();
    await controller.openProject(b.path);
    move();
    expect(current().isDirty, isTrue);
  });

  for (final action in ['new', 'open', 'reopen']) {
    test('$action clears history and transient state', () async {
      await prepareA();
      if (action == 'new') {
        controller.newProject();
      } else {
        await controller.openProject(action == 'open' ? b.path : a.path);
      }
      expect(workspace.canUndo, isFalse);
      expect(workspace.canRedo, isFalse);
      expect(container.read(selectionProvider), isEmpty);
      expect(current().isDirty, isFalse);
      workspace.undo();
      workspace.redo();
      if (action == 'new') {
        expect(current().currentFilePath, isNull);
        expect(nodes(), isEmpty);
        expect(workspace.groups, isEmpty);
        expect(container.read(scheduledTasksProvider), isEmpty);
        expect(workspace.refreshes, isEmpty);
        return;
      }
      final name = action == 'open' ? 'B' : 'A';
      final path = action == 'open' ? b.path : a.path;
      expect(current().currentFilePath, path);
      expect(workspace.refreshes, [(path, name, name, name)]);
      expect(nodes().map((n) => n.brand), [
        ProjectorBrand.christie,
        ProjectorBrand.panasonic,
      ]);
      workspace.selectNodesInRect(Rect.zero, append: true);
      expect(container.read(selectionProvider), isEmpty);
      move();
      expect(current().isDirty, isTrue);
      workspace.undo();
      expect(nodes().first.name, name);
      expect(nodes().first.x, 20);
    });
  }

  test(
    'missing, corrupt and unsupported files allow retry without leaking data',
    () async {
      await prepareA();
      b.deleteSync();
      for (final data in [
        null,
        '{"password":"secret"',
        jsonEncode({...project('B'), 'version': 99}),
      ]) {
        if (data != null) b.writeAsStringSync(data);
        final count = container.read(eventLogProvider).length;
        await controller.openProject(b.path);
        expect(container.read(eventLogProvider), hasLength(count + 1));
        expect(
          container.read(eventLogProvider).first.message,
          isNot(contains('secret')),
        );
        expect(current().currentFilePath, a.path);
        expect(workspace.refreshes, isEmpty);
      }
      b.writeAsStringSync(jsonEncode(project('B')));
      await controller.openProject(b.path);
      expect(current().currentFilePath, b.path);
    },
  );

  test('v3 Christie fleet and legacy optional fields', () async {
    b.writeAsStringSync(
      jsonEncode({
        'version': 3,
        'nodes': [
          for (var i = 0; i < 18; i++)
            {...node('C', id: '$i'), 'ipAddress': '127.0.0.${i + 1}'},
        ],
      }),
    );
    await controller.openProject(b.path);
    expect(nodes(), hasLength(18));
    expect(nodes().every((n) => n.brand == ProjectorBrand.christie), isTrue);
    for (final version in [null, 1, 2]) {
      b.writeAsStringSync(
        jsonEncode({
          'version': ?version,
          'nodes': [node('legacy')..remove('brand')],
        }),
      );
      expect(await controller.openProject(b.path), isTrue);
      expect(nodes().single.brand, ProjectorBrand.panasonic);
    }
  });

  test('invalid structures fail before any workspace change', () async {
    await prepareA();
    final session = current().sessionId;
    for (final data in [
      [],
      {},
      {
        ...project('B'),
        'nodes': [node('one'), node('two')],
      },
      {
        ...project('B'),
        'nodes': [node('B')..remove('id')],
      },
      {
        ...project('B'),
        'groups': ['secret'],
      },
      {
        ...project('B'),
        'groups': [
          {'color': 'secret'},
        ],
      },
      for (final entry in [
        {'timeOfDay': '25:01'},
        {
          'weekdays': [8],
        },
        {'oneTimeAt': 'secret'},
        {'target': 'secret'},
        {'scheduleType': 'secret'},
      ])
        project('B')..['scheduledTasks'].first.addAll(entry),
    ]) {
      b.writeAsStringSync(jsonEncode(data));
      expect(await controller.openProject(b.path), isFalse);
      expect(current().openError, isNot(contains('secret')));
      expect(current().sessionId, session);
      expect(nodes().first.name, 'A');
      expect(workspace.refreshes, isEmpty);
    }
  });

  Future<void> showApp(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => true,
    );
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MyApp()),
    );
    await tester.pump();
  }

  testWidgets('failed Recent reopen shows a safe error and stays in Projects', (
    tester,
  ) async {
    await tester.runAsync(() => controller.openProject(a.path));
    a.writeAsStringSync('{"password":"secret"');
    await showApp(tester);
    final tile = tester.widget<ListTile>(find.widgetWithText(ListTile, a.path));
    await tester.runAsync(() async {
      final reported = Completer<void>();
      container.listen(projectStateProvider, (_, next) {
        if (next.openError != null) reported.complete();
      });
      tile.onTap!();
      await reported.future.timeout(const Duration(seconds: 3));
    });
    await tester.pumpAndSettle();
    expect(find.text('Recent Projects'), findsOneWidget);
    expect(find.text('Failed to open project: Invalid JSON.'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'an unexpected installation exception restores dirty tracking',
    () async {
      await prepareA(save: true);
      workspace.failInstall = true;
      expect(controller.newProject, throwsStateError);
      move();
      expect(current().isDirty, isTrue);
    },
  );

  test('failed save preserves dirty state and history', () async {
    await prepareA();
    a.deleteSync();
    Directory(a.path).createSync();
    expect(await controller.saveProject(), isFalse);
    expect(current().isDirty, isTrue);
    expect(current().currentFilePath, a.path);
    expect(workspace.canUndo && workspace.canRedo, isTrue);
  });

  testWidgets(
    'cancel, cancelled Save As and discard then cancel Open keep edits',
    (tester) async {
      await showApp(tester);
      workspace.setNodes([
        const ProjectorNode(
          id: 'same',
          name: 'A',
          ipAddress: '127.0.0.1',
          x: 20,
          y: 40,
        ),
      ]);
      move();
      for (final choice in ['Cancel', 'Save', 'Discard']) {
        await tester.tap(find.text('Open File…'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(choice));
        await tester.pumpAndSettle();
        expect(find.text('Recent Projects'), findsOneWidget);
        expect(current().isDirty, isTrue);
        expect(workspace.canUndo, isTrue);
        expect(nodes().first.x, 40);
        expect(current().openError, isNull);
        expect(controller.openAttempts, choice == 'Discard' ? 1 : 0);
      }
      expect(controller.saveAsAttempts, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('canvas survives failure and resets on reopen and New', (
    tester,
  ) async {
    await showApp(tester);
    await tester.tap(find.text('New Project'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.openProject(a.path));
    await tester.pumpAndSettle();
    Iterable<ScrollPosition> positions() => tester
        .stateList<ScrollableState>(
          find.descendant(
            of: find.byType(ProjectorWorkspace),
            matching: find.byType(Scrollable),
          ),
        )
        .map((s) => s.position)
        .where((p) => p.maxScrollExtent > 100);
    for (final reopen in [true, false]) {
      final zoom = find.descendant(
        of: find.byType(ProjectorWorkspace),
        matching: find.byIcon(Icons.zoom_in),
      );
      await tester.tap(zoom);
      await tester.pumpAndSettle();
      expect(find.text('110%'), findsOneWidget);
      expect(positions(), hasLength(2));
      for (final position in positions()) {
        position.jumpTo(100);
      }
      await tester.pump();
      corruptTasks();
      await tester.runAsync(() => controller.openProject(b.path));
      await tester.pumpAndSettle();
      expect(find.text('110%'), findsOneWidget);
      expect(positions().map((p) => p.pixels), [100, 100]);
      if (reopen) {
        await tester.runAsync(() => controller.openProject(a.path));
      } else {
        controller.newProject();
      }
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
      expect(positions().map((p) => p.pixels), [0, 0]);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

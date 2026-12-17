import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/app/app.dart';
import 'package:projector_grid/core/services/app_config_dir.dart';
import 'package:projector_grid/core/services/mac_project_files.dart';
import 'package:projector_grid/features/workspace/presentation/providers/app_settings_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/preferences_dialog.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/presentation/providers/event_log_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/project_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/scheduled_tasks_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/selection_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/projector_workspace.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/projector_card.dart';

// Intercept only the requested project directory. Keep the suite's IO
// overrides (including the isolated Recent file) for everything else.
class _SaveProbe {
  final Directory directory;
  _SaveProbe(this.directory);
  final writes = <String>[];
  final replacements = <String>[];
  final started = Completer<void>();
  Completer<void>? hold;
  bool failWrite = false;
  bool failReplace = false;
  bool failRecent = false;
  int recentFailures = 0;

  Future<bool> run(Future<bool> Function() save) {
    final parent = IOOverrides.current!;
    return IOOverrides.runZoned(
      save,
      createFile: (path) {
        if (failRecent && path.endsWith('recent.json')) {
          recentFailures++;
          throw const FileSystemException('Recent unavailable');
        }
        final file = parent.createFile(path);
        return file.parent.path == directory.path
            ? _ProbedFile(file, this)
            : file;
      },
    );
  }
}

class _ProbedFile implements File {
  final File file;
  final _SaveProbe probe;
  _ProbedFile(this.file, this.probe);
  @override
  String get path => file.path;
  @override
  Directory get parent => file.parent;
  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) async {
    await file.create(recursive: recursive, exclusive: exclusive);
    return this;
  }

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    probe.writes.add(path);
    if (!probe.started.isCompleted) {
      probe.started.complete();
      await probe.hold?.future;
    }
    if (probe.failWrite) {
      await file.writeAsString('partial');
      throw FileSystemException('secret: $contents');
    }
    return file.writeAsString(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
  }

  @override
  Future<File> rename(String target) {
    probe.replacements.add(target);
    if (probe.failReplace) throw const FileSystemException('secret');
    return file.rename(target);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      file.delete(recursive: recursive);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CancelledDialogs extends ProjectStateNotifier {
  bool useMacFiles = false;
  @override
  MacProjectFiles? get macFiles => useMacFiles ? MacProjectFiles() : null;

  String? openPath;
  final reads = <String>[];
  bool syncRead = false;
  int openAttempts = 0;
  int saveAsAttempts = 0;
  String? savePath;
  final pickerStarted = Completer<void>();
  Completer<String?>? picker;
  bool pickerError = false;
  Completer<String>? readGate;
  @override
  Future<String> readProjectFile(String path) async {
    reads.add(path);
    if (readGate != null) return readGate!.future;
    if (syncRead) return File(path).readAsStringSync();
    return super.readProjectFile(path);
  }

  @override
  Future<String?> pickProjectPath() async {
    if (useMacFiles) return super.pickProjectPath();
    openAttempts++;
    return openPath;
  }

  @override
  Future<String?> pickSavePath(String name) async {
    saveAsAttempts++;
    if (saveAsAttempts == 1) pickerStarted.complete();
    if (pickerError) throw const FileSystemException('secret');
    if (picker != null && saveAsAttempts == 1) return picker!.future;
    return savePath;
  }
}

class _OfflineWorkspace extends WorkspaceNotifier {
  late ProviderContainer container;
  bool failInstall = false;

  @override
  void setNodes(List<ProjectorNode> nodes, {bool initial = false}) {
    if (failInstall) throw StateError('installation failed');
    super.setNodes(nodes, initial: initial);
  }

  final refreshes = <(String?, String, String, String)>[];

  @override
  void startMonitoring() {}

  @override
  void setPollingInterval(int seconds) {}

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
  TestWidgetsFlutterBinding.ensureInitialized();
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

  void unnamedProject() {
    workspace.setNodes([
      const ProjectorNode(
        id: 'same',
        name: 'Local',
        ipAddress: '127.0.0.1',
        x: 20,
        y: 40,
      ),
    ]);
  }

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

  test('saved revisions survive undo, redo and branching', () async {
    await controller.openProject(a.path);
    move();
    move();
    expect(await controller.saveProject(), true);
    workspace.undo();
    expect(current().isDirty, true);
    workspace.redo();
    expect(current().isDirty, false);
    workspace.undo();
    move();
    expect(current().isDirty, true);
    expect(workspace.canRedo, false);
  });

  test('empty group OSC and membership are undoable', () async {
    await controller.openProject(a.path);
    final g = workspace.groups.single.copyWith(id: 'empty');
    workspace.addGroup(g);
    expect(current().isDirty, true);
    await controller.saveProject();
    workspace.updateGroup(g.copyWith(oscAddress: '/test'));
    expect(current().isDirty, true);
    workspace.undo();
    expect(workspace.groups.last, g);
    expect(current().isDirty, false);
    workspace.assignNodesToGroup(['same', 'second'], 'empty');
    workspace.deleteGroup('empty');
    workspace.undo();
    expect(nodes().every((n) => n.groupId == 'empty'), true);
    workspace.undo();
    expect(current().isDirty, false);
  });

  test('group drag snaps once and empty actions preserve redo', () async {
    await controller.openProject(a.path);
    container.read(selectionProvider.notifier).set({'same', 'second'});
    void drag(double dx) {
      workspace.saveBeforeMove();
      workspace.setNodePositionsFromDrag('same', Offset(dx, 0), {
        for (final n in nodes()) n.id: Offset(n.x, n.y),
      });
      workspace.snapNodeToGrid('same');
      workspace.endMove();
    }

    drag(17);
    expect(nodes().map((n) => n.x), [40, 40]);
    workspace.undo();
    expect(nodes().map((n) => n.x), [20, 20]);
    drag(3);
    workspace.deleteSelected();
    workspace.updateGroup(workspace.groups.single);
    workspace.assignNodesToGroup(['same'], 'A');
    expect(workspace.canRedo, true);
    expect(workspace.canUndo, false);
    expect(current().isDirty, false);
  });

  test('schedule changes outlive undo and ignore lastRunAt', () async {
    await controller.openProject(a.path);
    final tasks = container.read(scheduledTasksProvider.notifier);
    final task = container.read(scheduledTasksProvider).single;
    tasks.update(task.copyWith(lastRunAt: DateTime(2026)));
    expect(current().isDirty, false);
    move();
    tasks.toggleEnabled(task.id);
    workspace.undo();
    expect(current().isDirty, true);
    expect(workspace.canRedo, true);
  });

  test('save marks only its captured revision', () async {
    await controller.openProject(a.path);
    move();
    final saving = controller.saveProject();
    move();
    expect(await saving, true);
    expect(current().isDirty, true);
    workspace.undo();
    expect(current().isDirty, false);
  });

  test('history limit never reuses saved revision', () async {
    await controller.openProject(a.path);
    for (int i = 0; i < 55; i++) {
      move();
    }
    int count = 0;
    while (workspace.canUndo) {
      workspace.undo();
      count++;
    }
    expect(count, 50);
    expect(current().isDirty, true);
  });

  test('Save As keeps redo and writes only v3 configuration', () async {
    await controller.openProject(a.path);
    move();
    workspace.undo();
    workspace.setNodes([
      nodes().first.copyWith(modelName: 'Boxer', intakeTemp: '36'),
      nodes().last,
    ]);
    controller.savePath = b.path;
    expect(await controller.saveProjectAs(), true);
    workspace.redo();
    expect(current().isDirty, true);
    workspace.undo();
    expect(current().isDirty, false);
    expect(nodes().first.modelName, 'Boxer');
    expect(nodes().first.intakeTemp, '36');
    final raw = b.readAsStringSync();
    expect(
      raw,
      isNot(
        contains(
          RegExp('Boxer|intakeTemp|revision|modelName|connectionGeneration'),
        ),
      ),
    );
    expect(jsonDecode(raw)['version'], 3);
    expect(await controller.openProject(b.path), true);
    expect(nodes().first.name, 'A');
    expect(nodes().first.groupId, workspace.groups.single.id);
    expect(container.read(scheduledTasksProvider).single.name, 'A');
  });

  test(
    'even a forced session change cannot mark fresh edits as saved',
    () async {
      await controller.openProject(a.path);
      final group = workspace.groups.single;
      final original = a.readAsBytesSync();
      move();
      final saving = controller.saveProject();
      expect(controller.newProject(), isFalse);
      // Bypass the guarded project API to exercise the session fallback.
      workspace.replaceProject([], []);
      workspace.addGroup(group);
      expect(await saving, false);
      expect(a.readAsBytesSync(), original);
      expect(current().currentFilePath, a.path);
      expect(current().isDirty, true);
    },
  );

  test('schedule changes during save survive undo', () async {
    await controller.openProject(a.path);
    final saving = controller.saveProject();
    container.read(scheduledTasksProvider.notifier).toggleEnabled('A');
    expect(await saving, true);
    move();
    workspace.undo();
    expect(current().isDirty, true);
  });

  group('macOS project channel', () {
    const channel = MethodChannel('projector_grid/project_files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory staging;
    late List<String> calls;
    late Set<String> bookmarks;
    String? pick, destination;
    bool? refresh;
    bool denyStaging = false;

    setUp(() {
      controller.useMacFiles = true;
      staging = a.parent.createTempSync('replacement-');
      calls = [];
      bookmarks = {};
      pick = destination = null;
      refresh = true;
      denyStaging = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        final args = call.arguments as Map?;
        final path = args?['path'] as String?;
        switch (call.method) {
          case 'open':
            if (pick != null) bookmarks.add(pick!);
            return pick;
          case 'save':
            return destination;
          case 'beginAccess':
            return bookmarks.contains(path);
          case 'replacementDirectory':
            if (denyStaging) throw PlatformException(code: 'secret');
            return staging.path;
          case 'endAccess':
            if (args!['saved'] == true) {
              if (refresh == null) throw PlatformException(code: 'secret');
              if (refresh == false) return false;
              bookmarks.add(path!);
            }
            return true;
          default:
            fail('Unexpected method');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    test('cancel and Preferences selection do not install a project', () async {
      expect(await controller.pickAndOpenProject(), false);
      expect(await controller.saveProjectAs(), false);
      pick = a.path;
      expect(await controller.pickProjectPath(), a.path);
      expect(current().currentFilePath, isNull);
      expect(calls, ['open', 'save', 'open']);
      expect(await controller.openProject(a.path), true);
      expect(
        await controller.openProject(current().recentProjects.first),
        true,
      );
      expect(calls.skip(3), [
        'beginAccess',
        'endAccess',
        'beginAccess',
        'endAccess',
      ]);
    });

    test(
      'denial never reads an accessible path and manual selection recovers',
      () async {
        expect(await controller.openProject(a.path), false);
        expect(current().currentFilePath, isNull);
        expect(workspace.refreshes, isEmpty);
        expect(calls, ['beginAccess']);
        pick = a.path;
        expect(await controller.pickAndOpenProject(), true);
        final session = current().sessionId;
        a.deleteSync();
        expect(await controller.openProject(a.path), false);
        expect(current().sessionId, session);
        expect(calls.skip(1), [
          'open',
          'beginAccess',
          'endAccess',
          'beginAccess',
          'endAccess',
        ]);
      },
    );

    test(
      'first Save and overwrite work without sibling creation rights',
      () async {
        unnamedProject();
        destination = '${a.parent.path}/new.pgrid';
        final original = IOOverrides.current!;
        int denied = 0;
        Future<bool> limitedSave() => IOOverrides.runZoned(
          controller.saveProject,
          createFile: (path) {
            final file = original.createFile(path);
            if (file.parent.path == a.parent.path && path.endsWith('.tmp')) {
              denied++;
              throw const FileSystemException('Sibling creation denied');
            }
            return file;
          },
        );
        controller.useMacFiles = false;
        controller.savePath = destination;
        expect(await limitedSave(), false);
        expect(denied, 1);
        expect(current().isDirty, true);
        controller.useMacFiles = true;
        expect(await limitedSave(), true);
        move();
        expect(await limitedSave(), true);
        expect(denied, 1);
        expect(staging.listSync(), isEmpty);
        expect(await controller.openProject(destination!), true);
        expect(nodes().first.x, 40);
        expect(calls, [
          'save',
          'replacementDirectory',
          'endAccess',
          'beginAccess',
          'replacementDirectory',
          'endAccess',
          'beginAccess',
          'endAccess',
        ]);
      },
    );

    test(
      'Save As keeps the pin and restores Recent in a fresh container',
      () async {
        pick = a.path;
        final pinned = await controller.pickProjectPath();
        final settings = container.read(appSettingsProvider.notifier);
        expect(settings.setStartupProject(true, pinned!), true);
        addTearDown(
          () => File(appConfigFilePath('app_settings.json')).deleteSync(),
        );
        expect(await controller.openProject(pinned), true);
        move();
        destination = b.path;
        expect(await controller.saveProjectAs(), true);
        expect(current().currentFilePath, b.path);
        final freshWorkspace = _OfflineWorkspace();
        final fresh = ProviderContainer(
          overrides: [
            workspaceProvider.overrideWith(() => freshWorkspace),
            projectStateProvider.overrideWith(
              () => _CancelledDialogs()..useMacFiles = true,
            ),
          ],
        );
        freshWorkspace.container = fresh;
        addTearDown(fresh.dispose);
        fresh.listen(projectStateProvider, (_, _) {});
        final startup = fresh.read(appSettingsProvider).startupProjectPath;
        expect(startup, a.path);
        final recent = fresh.read(projectStateProvider).recentProjects.first;
        expect(recent, b.path);
        final notifier = fresh.read(projectStateProvider.notifier);
        calls.clear();
        expect(await notifier.openProject(startup), true);
        expect(fresh.read(workspaceProvider).first.x, 20);
        expect(await notifier.openProject(recent), true);
        expect(fresh.read(workspaceProvider).first.x, 40);
        expect(calls, ['beginAccess', 'endAccess', 'beginAccess', 'endAccess']);
      },
    );

    test(
      'refused staging or rename keeps original, path, history and edits',
      () async {
        pick = a.path;
        await controller.pickAndOpenProject();
        move();
        destination = b.path;
        final original = b.readAsBytesSync();
        denyStaging = true;
        expect(await controller.saveProjectAs(), false);
        expect(current().fileError, isNot(contains('secret')));
        denyStaging = false;
        final probe = _SaveProbe(staging)..failReplace = true;
        expect(await probe.run(controller.saveProjectAs), false);
        expect(probe.replacements, [b.path]);
        expect(b.readAsBytesSync(), original);
        expect(staging.listSync(), isEmpty);
        expect(current().currentFilePath, a.path);
        expect(current().isDirty && workspace.canUndo, true);
        expect(bookmarks, {a.path});
        expect(calls.skip(3), [
          'save',
          'replacementDirectory',
          'endAccess',
          'save',
          'replacementDirectory',
          'endAccess',
        ]);
      },
    );

    for (final failure in ['denied', 'channel error']) {
      test(
        'post-rename $failure blocks exit and reports committed bytes',
        () async {
          pick = a.path;
          await controller.pickAndOpenProject();
          move();
          refresh = failure == 'denied' ? false : null;
          expect(
            await controller.confirmExit(() async => UnsavedChoice.save),
            false,
          );
          expect(jsonDecode(a.readAsStringSync())['nodes'][0]['x'], 40);
          expect(current().fileError, startsWith('Project written'));
          expect(current().isDirty, true);
          expect(calls.skip(3), [
            'beginAccess',
            'replacementDirectory',
            'endAccess',
          ]);
        },
      );
    }
  });

  group('safe save', () {
    test(
      'first Save and overwrite use closed sibling files and leave no residue',
      () async {
        await controller.openProject(a.path);
        final destination = File('${a.parent.path}/copy.pgrid');
        controller.savePath = destination.path;
        final probe = _SaveProbe(a.parent);
        expect(await probe.run(controller.saveProjectAs), isTrue);
        final first = jsonDecode(destination.readAsStringSync());
        expect(first['version'], 3);
        expect(first['nodes'].first['x'], 20);
        move();
        expect(await probe.run(controller.saveProject), isTrue);
        final second = jsonDecode(destination.readAsStringSync());
        expect(second['nodes'].first['x'], 40);
        expect(probe.writes.toSet(), hasLength(2));
        expect(probe.replacements, [destination.path, destination.path]);
        expect(a.parent.listSync(), hasLength(3));
        expect(current().recentProjects.first, destination.path);
        expect(await controller.openProject(destination.path), isTrue);
        expect(nodes().first.x, 40);
      },
    );

    for (final replace in [false, true]) {
      test(
        'failed ${replace ? "replacement" : "partial write"} preserves bytes, path, recent and history',
        () async {
          await prepareA();
          final before = current();
          final original = b.readAsBytesSync();
          final other = File('${a.parent.path}/unrelated.tmp')
            ..writeAsStringSync('keep');
          final probe = _SaveProbe(a.parent)
            ..failWrite = !replace
            ..failReplace = replace;
          controller.savePath = b.path;
          expect(await probe.run(controller.saveProjectAs), isFalse);
          expect(current().fileError, startsWith('Failed to save project'));
          expect(current().fileError, isNot(contains('secret')));
          expect(current().fileError, isNot(contains('nodes')));
          expect(b.readAsBytesSync(), original);
          expect(other.readAsStringSync(), 'keep');
          expect(a.parent.listSync(), hasLength(3));
          expect(probe.replacements, replace ? [b.path] : isEmpty);
          expect(current().currentFilePath, a.path);
          expect(current().recentProjects, before.recentProjects);
          expect(current().isDirty, isTrue);
          expect(workspace.canUndo && workspace.canRedo, isTrue);
          workspace.undo();
          expect(current().isDirty, isFalse);
          workspace.redo();
          expect(current().isDirty, isTrue);
          expect(await controller.saveProjectAs(), isTrue);
          expect(current().currentFilePath, b.path);
          expect(current().isDirty, isFalse);
        },
      );
    }

    test('one writer excludes Save, Save As, New and Open during IO', () async {
      await prepareA();
      final probe = _SaveProbe(a.parent)..hold = Completer<void>();
      final original = a.readAsBytesSync();
      final pending = probe.run(controller.saveProject);
      await probe.started.future.timeout(const Duration(seconds: 3));
      try {
        expect(a.readAsBytesSync(), original);
        expect(await probe.run(controller.saveProject), isFalse);
        expect(await controller.saveProjectAs(), isFalse);
        expect(controller.saveAsAttempts, 0);
        expect(controller.newProject(), isFalse);
        expect(await controller.openProject(b.path), isFalse);
        expect(probe.writes, hasLength(1));
        move();
        container.read(scheduledTasksProvider.notifier).toggleEnabled('A');
      } finally {
        probe.hold!.complete();
        await pending;
      }
      expect(await pending, isTrue);
      final saved = jsonDecode(a.readAsStringSync());
      expect(saved['nodes'].first['x'], 40);
      expect(saved['scheduledTasks'].single['enabled'], isFalse);
      expect(nodes().first.x, 60);
      expect(current().isDirty, true);
      expect(await controller.saveProject(), true);
    });

    test(
      'pending unnamed Save holds dialog guard through cancellation',
      () async {
        controller.picker = Completer<String?>();
        final first = controller.saveProject();
        expect(await controller.saveProjectAs(), false);
        expect(controller.saveAsAttempts, 1);
        expect(controller.newProject(), false);
        expect(await controller.openProject(b.path), false);
        expect(
          await controller.confirmExit(() => fail('unexpected dialog')),
          false,
        );
        controller.picker!.complete(null);
        expect(await first, false);
        expect(current().currentFilePath, isNull);
        expect(await controller.openProject(b.path), true);
      },
    );
    test('picker exception is contained and releases guard', () async {
      await prepareA();
      controller.pickerError = true;
      expect(await controller.saveProjectAs(), false);
      expect(current().isDirty, true);
      expect(await controller.saveProject(), true);
    });
    test('Open reading a file excludes independent saves', () async {
      await prepareA();
      controller.readGate = Completer<String>();
      final opening = controller.openProject(b.path);
      expect(await controller.saveProject(), false);
      expect(await controller.saveProjectAs(), false);
      expect(controller.saveAsAttempts, 0);
      controller.readGate!.complete(b.readAsStringSync());
      expect(await opening, true);
    });
    for (final create in [true, false]) {
      test(
        '${create ? "New" : "Open"} saves an unnamed project before switching',
        () async {
          unnamedProject();
          controller.savePath = a.path;
          expect(
            await controller.changeProject(
              create: create,
              path: create ? null : b.path,
              confirm: () async => UnsavedChoice.save,
            ),
            true,
          );
          expect(controller.saveAsAttempts, 1);
          expect(
            jsonDecode(a.readAsStringSync())['nodes'].single['name'],
            'Local',
          );
          expect(current().currentFilePath, create ? null : b.path);
          expect(current().recentProjects, contains(a.path));
          expect(current().isDirty, false);
          expect(workspace.canUndo, false);
        },
      );
    }
    test(
      'nested Save As cancellation and failed replace leave A open',
      () async {
        unnamedProject();
        move();
        final original = a.readAsBytesSync();
        Future<bool> open() => controller.changeProject(
          path: b.path,
          confirm: () async => UnsavedChoice.save,
        );
        expect(await open(), false);
        expect(current().isDirty, true);
        controller.savePath = a.path;
        final probe = _SaveProbe(a.parent)..failReplace = true;
        expect(await probe.run(open), false);
        expect(a.readAsBytesSync(), original);
        expect(current().currentFilePath, isNull);
        expect(current().recentProjects, isEmpty);
        expect(nodes().first.x, 40);
        expect(workspace.canUndo, true);
        expect(await open(), true);
      },
    );

    for (final exit in [false, true]) {
      test(
        'edits during confirmation save prevent ${exit ? "exit" : "Open"}',
        () async {
          await prepareA();
          final probe = _SaveProbe(a.parent)..hold = Completer<void>();
          Future<UnsavedChoice> ask() async => UnsavedChoice.save;
          final transition = probe.run(
            () => exit
                ? controller.confirmExit(ask)
                : controller.changeProject(path: b.path, confirm: ask),
          );
          await probe.started.future.timeout(const Duration(seconds: 3));
          try {
            expect(await controller.saveProject(), false);
            expect(await controller.saveProjectAs(), false);
            expect(await controller.confirmExit(ask), false);
            if (exit) {
              container
                  .read(scheduledTasksProvider.notifier)
                  .toggleEnabled('A');
            } else {
              move();
            }
          } finally {
            probe.hold!.complete();
          }
          expect(await transition, false);
          expect(current().currentFilePath, a.path);
          expect(current().isDirty, true);
          expect(current().fileError, contains('changed while waiting'));
          expect(jsonDecode(a.readAsStringSync())['nodes'].first['x'], 40);
          expect(nodes().first.x, exit ? 40 : 60);
          expect(await controller.confirmExit(ask), true);
          expect(current().isDirty, false);
        },
      );
    }
    test(
      'confirmation excludes independent Save before nested Save As',
      () async {
        unnamedProject();
        final ask = Completer<UnsavedChoice>();
        controller.picker = Completer<String?>();
        final transition = controller.changeProject(
          create: true,
          confirm: () => ask.future,
        );
        expect(await controller.saveProject(), false);
        expect(controller.saveAsAttempts, 0);
        ask.complete(UnsavedChoice.save);
        await controller.pickerStarted.future.timeout(
          const Duration(seconds: 3),
        );
        expect(controller.saveAsAttempts, 1);
        expect(await controller.saveProjectAs(), false);
        expect(await controller.openProject(b.path), false);
        controller.picker!.complete(null);
        expect(await transition, false);
        expect(current().isDirty, true);
        expect(
          await controller.confirmExit(() async => UnsavedChoice.save),
          false,
        );
        expect(controller.newProject(), true);
      },
    );

    test('Recent failure after replacement still returns success', () async {
      await prepareA();
      final probe = _SaveProbe(a.parent)..failRecent = true;
      controller.savePath = b.path;
      expect(await probe.run(controller.saveProjectAs), true);
      expect(probe.recentFailures, 1);
      expect(current().currentFilePath, b.path);
      expect(current().isDirty, false);
      expect(jsonDecode(b.readAsStringSync())['nodes'].first['x'], 40);
    });
  });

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
    final original = b.readAsBytesSync();
    expect(await controller.openProject(b.path), isTrue);
    expect(b.readAsBytesSync(), original);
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
      expect(current().fileError, isNot(contains('secret')));
      expect(current().sessionId, session);
      expect(nodes().first.name, 'A');
      expect(workspace.refreshes, isEmpty);
    }
  });

  final titles = <String>[];
  int destroys = 0;
  Future<void> showApp(WidgetTester tester) async {
    if (Platform.isMacOS) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.menu,
        (call) async => null,
      );
    }
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async {
        if (call.method == 'destroy') destroys++;
        if (call.method == 'setTitle') {
          titles.add(call.arguments['title'] as String);
        }
        return true;
      },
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

  // Platform.isMacOS enables the native menu. Flutter tests otherwise
  // default to Android, where platform-provided macOS items are invalid.
  void testDesktop(String name, WidgetTesterCallback body) {
    testWidgets(
      name,
      body,
      variant: Platform.isMacOS
          ? TargetPlatformVariant.only(TargetPlatform.macOS)
          : const DefaultTestVariant(),
    );
  }

  group('startup', () {
    late File config;
    void pin(Object enabled, Object path) {
      config.writeAsStringSync(
        jsonEncode({
          'openProjectOnStartup': enabled,
          'startupProjectPath': path,
          'pollingIntervalSeconds': 37,
        }),
      );
      container.invalidate(appSettingsProvider);
    }

    setUp(() {
      config = File(appConfigFilePath('app_settings.json'));
      controller.syncRead = true;
      addTearDown(() {
        if (config.existsSync()) config.deleteSync();
      });
    });

    for (final mode in ['clean', 'legacy', 'disabled', 'bad flag']) {
      testDesktop('$mode shows Projects without reads', (tester) async {
        if (mode == 'legacy') {
          config.writeAsStringSync('{"pollingIntervalSeconds":37}');
          container.invalidate(appSettingsProvider);
        } else if (mode != 'clean') {
          pin(mode == 'disabled' ? false : 'yes', a.path);
        }
        await showApp(tester);
        expect(find.text('New Project'), findsOneWidget);
        expect(controller.reads, isEmpty);
        final settings = container.read(appSettingsProvider);
        expect(settings.openProjectOnStartup, false);
        if (mode != 'clean') expect(settings.pollingIntervalSeconds, 37);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    test(
      'real settings survive a new container, Save As and clearing Recent',
      () async {
        final settings = container.read(appSettingsProvider.notifier);
        expect(settings.setStartupProject(true, a.path), true);
        await controller.openProject(a.path);
        controller.savePath = b.path;
        expect(await controller.saveProjectAs(), true);
        controller.clearRecentProjects();
        expect(b.readAsStringSync(), isNot(contains('startupProjectPath')));
        final fresh = ProviderContainer();
        addTearDown(fresh.dispose);
        expect(fresh.read(appSettingsProvider).startupProjectPath, a.path);
        expect(fresh.read(appSettingsProvider).openProjectOnStartup, true);
      },
    );

    testDesktop('Preferences stages selection and preserves it on cancel', (
      tester,
    ) async {
      await showApp(tester);
      await tester.tap(find.text('New Project'));
      await tester.pumpAndSettle();
      showDialog<void>(
        context: tester.element(find.byType(ProjectorWorkspace)),
        builder: (_) => const PreferencesDialog(),
      );
      await tester.pumpAndSettle();
      final toggle = find.text('Open project on startup');
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(toggle);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        false,
      );
      controller.openPath = a.path;
      await tap(toggle);
      controller.openPath = null;
      await tap(find.text('Browse…'));
      await tap(toggle);
      await tap(toggle);
      expect(controller.openAttempts, 3);
      expect(find.byTooltip(a.path), findsOneWidget);
      expect(controller.reads, isEmpty);
      final save = find.widgetWithText(FilledButton, 'Save');
      // Block the isolated settings file, then let the user retry.
      final blocker = Directory(config.path)..createSync();
      try {
        await tap(save);
        expect(
          find.textContaining('Could not save startup project'),
          findsOneWidget,
        );
        expect(container.read(appSettingsProvider).openProjectOnStartup, false);
        expect(container.read(appSettingsProvider).startupProjectPath, isEmpty);
      } finally {
        blocker.deleteSync();
      }
      await tap(save);
      expect(container.read(appSettingsProvider).startupProjectPath, a.path);
      expect(container.read(appSettingsProvider).openProjectOnStartup, true);
      expect(current().currentFilePath, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    test('disable and re-enable keep the path across sessions', () {
      pin(true, a.path);
      expect(
        container
            .read(appSettingsProvider.notifier)
            .setStartupProject(false, a.path),
        true,
      );
      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      final stored = fresh.read(appSettingsProvider);
      expect(stored.openProjectOnStartup, false);
      expect(stored.startupProjectPath, a.path);
      expect(
        fresh
            .read(appSettingsProvider.notifier)
            .setStartupProject(true, stored.startupProjectPath),
        true,
      );
      expect(
        jsonDecode(config.readAsStringSync())['openProjectOnStartup'],
        true,
      );
      expect(AppSettings.isLocalProject('relative.pgrid'), false);
      expect(AppSettings.isLocalProject('//server/file.pgrid'), false);
    });

    testDesktop('pinned A wins over Recent B and opens just once', (
      tester,
    ) async {
      final local = a.renameSync('${a.parent.path}/Зал один.pgrid');
      pin(true, local.path);
      await controller.openProject(b.path);
      controller.reads.clear();
      workspace.refreshes.clear();
      await showApp(tester);
      await tester.pumpAndSettle();
      expect(current().currentFilePath, local.path);
      expect(current().isDirty, false);
      expect(titles.last, contains('Зал один.pgrid'));
      expect(current().recentProjects.first, local.path);
      expect(workspace.refreshes, hasLength(1));
      await tester.tap(find.byTooltip('Projects'));
      container
          .read(appSettingsProvider.notifier)
          .setThemeMode(ThemeMode.light);
      await tester.pumpAndSettle();
      expect(find.text('Recent Projects'), findsOneWidget);
      expect(controller.reads, [local.path]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testDesktop('pending startup excludes manual transitions', (tester) async {
      pin(true, a.path);
      controller.readGate = Completer<String>();
      await showApp(tester);
      expect(controller.newProject(), false);
      expect(await controller.openProject(b.path), false);
      controller.readGate!.complete(a.readAsStringSync());
      await tester.pumpAndSettle();
      expect(current().currentFilePath, a.path);
      expect(workspace.refreshes, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final failure in ['missing', 'broken', 'invalid']) {
      testDesktop('$failure shows Projects and permits manual Open', (
        tester,
      ) async {
        pin(true, failure == 'invalid' ? 42 : a.path);
        if (failure == 'missing') a.deleteSync();
        if (failure == 'broken') a.writeAsStringSync('{"password":"secret"');
        final original = config.readAsStringSync();
        await showApp(tester);
        await tester.pumpAndSettle();
        expect(find.text('New Project'), findsOneWidget);
        expect(find.textContaining('Failed to open project'), findsOneWidget);
        expect(find.textContaining('secret'), findsNothing);
        expect(workspace.refreshes, isEmpty);
        expect(current().sessionId, 0);
        expect(controller.reads, failure == 'invalid' ? isEmpty : [a.path]);
        expect(container.read(appSettingsProvider).pollingIntervalSeconds, 37);
        controller.openPath = b.path;
        await tester.tap(find.text('Open File…'));
        await tester.pumpAndSettle();
        expect(current().currentFilePath, b.path);
        expect(config.readAsStringSync(), original);
        await tester.pumpWidget(const SizedBox.shrink());
        if (failure == 'missing') {
          a.writeAsStringSync(jsonEncode(project('A')));
          container.invalidate(appSettingsProvider);
          await showApp(tester);
          await tester.pumpAndSettle();
          expect(current().currentFilePath, a.path);
          expect(controller.reads, [a.path, b.path, a.path]);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      });
    }
  });

  testDesktop('failed Recent reopen shows a safe error and stays in Projects', (
    tester,
  ) async {
    await tester.runAsync(() => controller.openProject(a.path));
    a.writeAsStringSync('{"password":"secret"');
    await showApp(tester);
    final tile = tester.widget<ListTile>(find.widgetWithText(ListTile, a.path));
    await tester.runAsync(() async {
      final reported = Completer<void>();
      container.listen(projectStateProvider, (_, next) {
        if (next.fileError != null) reported.complete();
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

  testDesktop(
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
        expect(current().fileError, isNull);
        expect(controller.openAttempts, choice == 'Discard' ? 1 : 0);
      }
      expect(controller.saveAsAttempts, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testDesktop('Ctrl+Q stays open on Save As failure and shows a safe message', (
    tester,
  ) async {
    await showApp(tester);
    await tester.tap(find.text('New Project'));
    await tester.pumpAndSettle();
    unnamedProject();
    controller.pickerError = true;
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(controller.saveAsAttempts, 1);
    expect(destroys, 0);
    expect(find.textContaining('Failed to save project'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(current().isDirty, true);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testDesktop('window dirty marker follows undo and redo', (tester) async {
    await showApp(tester);
    await tester.tap(find.text('New Project'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.openProject(a.path));
    await tester.pumpAndSettle();
    move();
    await tester.pump();
    expect(titles.last, contains('●'));
    workspace.undo();
    await tester.pump();
    expect(titles.last, isNot(contains('●')));
    workspace.redo();
    await tester.pump();
    expect(titles.last, contains('●'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final interrupt in ['cancel', 'inactive', 'undo']) {
    testDesktop(
      'card drag interrupted by $interrupt keeps next move independent',
      (tester) async {
        await showApp(tester);
        await tester.tap(find.text('New Project'));
        await tester.pumpAndSettle();
        await tester.runAsync(() => controller.openProject(a.path));
        await tester.pumpAndSettle();
        GestureDetector pan() => tester
            .widgetList<GestureDetector>(
              find.descendant(
                of: find.byType(ProjectorCard).first,
                matching: find.byType(GestureDetector),
              ),
            )
            .firstWhere((g) => g.onPanUpdate != null);
        void drag(double delta) {
          pan().onPanUpdate!(
            DragUpdateDetails(
              globalPosition: Offset.zero,
              delta: Offset(delta, 0),
            ),
          );
        }

        drag(40);
        await tester.pump();
        expect(nodes().first.x, 60);
        if (interrupt == 'inactive') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else if (interrupt == 'undo') {
          workspace.undo();
        } else {
          pan().onPanCancel?.call();
        }
        await tester.pump();
        expect(
          tester
              .widget<ProjectorCard>(find.byType(ProjectorCard).first)
              .isDragging,
          false,
        );
        final x = nodes().first.x;
        drag(20);
        pan().onPanEnd!(DragEndDetails());
        await tester.pump();
        expect(nodes().first.x, x + 20);
        workspace.undo();
        expect(nodes().first.x, x);
        if (interrupt != 'undo') {
          workspace.undo();
          expect(nodes().first.x, 20);
        }
        expect(current().isDirty, false);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testDesktop('canvas survives failure and resets on reopen and New', (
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

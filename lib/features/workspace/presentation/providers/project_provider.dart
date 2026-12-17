import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/services/app_config_dir.dart';
import '../../../../core/services/mac_project_files.dart';
import '../../domain/log_event.dart';
import '../../domain/projector_group.dart';
import '../../domain/projector_node.dart';
import '../../domain/scheduled_task.dart';
import 'event_log_provider.dart';
import 'scheduled_tasks_provider.dart';
import 'workspace_provider.dart';

part 'project_provider.g.dart';

enum UnsavedChoice { save, discard, cancel }

class ProjectState {
  final String? currentFilePath;
  final bool isDirty;
  // A successful reopen of the same path also needs a fresh canvas.
  final int sessionId;
  final String? fileError;
  final List<String> recentProjects;

  const ProjectState({
    this.currentFilePath,
    this.isDirty = false,
    this.sessionId = 0,
    this.fileError,
    this.recentProjects = const [],
  });

  ProjectState copyWith({
    String? currentFilePath,
    bool? isDirty,
    String? fileError,
    List<String>? recentProjects,
  }) {
    return ProjectState(
      currentFilePath: currentFilePath ?? this.currentFilePath,
      isDirty: isDirty ?? this.isDirty,
      sessionId: sessionId,
      fileError: fileError,
      recentProjects: recentProjects ?? this.recentProjects,
    );
  }
}

@riverpod
class ProjectStateNotifier extends _$ProjectStateNotifier {
  bool _suppressDirty = false;
  bool _busy = false;
  bool _editedWhileBusy = false;

  static String get _recentProjectsPath => appConfigFilePath('recent.json');

  @override
  ProjectState build() {
    final recentProjects = _loadRecentProjects();

    ref.listen(workspaceProvider, (previous, next) {
      if (_suppressDirty || previous == null) return;
      final revision = ref.read(workspaceProvider.notifier).revision;
      if (_observedRevision == revision) return;
      _observedRevision = revision;
      _edited();
    });

    ref.listen<List<ScheduledTask>>(scheduledTasksProvider, (previous, next) {
      if (_suppressDirty || previous == null) return;
      if (_taskConfigChanged(previous, next)) _edited();
    });

    return ProjectState(recentProjects: recentProjects);
  }

  int _observedRevision = 0;
  int _savedRevision = 0;
  List<ScheduledTask> _savedTasks = const [];

  bool get _dirty =>
      _observedRevision != _savedRevision ||
      _taskConfigChanged(_savedTasks, ref.read(scheduledTasksProvider));

  void _edited() {
    if (_busy) _editedWhileBusy = true;
    state = state.copyWith(isDirty: _dirty);
  }

  bool _taskConfigChanged(List<ScheduledTask> prev, List<ScheduledTask> next) {
    if (prev.length != next.length) return true;
    final prevMap = {for (final t in prev) t.id: t};
    for (final t in next) {
      final p = prevMap[t.id];
      if (p == null) return true;
      if (p.name != t.name ||
          p.command != t.command ||
          p.commandLabel != t.commandLabel ||
          p.target != t.target ||
          p.targetGroupId != t.targetGroupId ||
          p.scheduleType != t.scheduleType ||
          p.oneTimeAt != t.oneTimeAt ||
          p.timeOfDay != t.timeOfDay ||
          !_listsEqual(p.weekdays, t.weekdays) ||
          p.enabled != t.enabled) {
        return true;
      }
    }
    return false;
  }

  static bool _listsEqual<T>(List<T>? a, List<T>? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ── Project operations ────────────────────────────────────────────────────

  bool newProject() {
    if (_busy) return false;
    _busy = true;
    try {
      _installProject(nodes: [], groups: [], tasks: []);
      return true;
    } finally {
      _busy = false;
    }
  }

  Future<bool> openProject(String path) => changeProject(path: path);

  Future<bool> pickAndOpenProject() => changeProject();

  MacProjectFiles? get macFiles => Platform.isMacOS ? MacProjectFiles() : null;

  Future<String> readProjectFile(String path) =>
      macFiles?.read(path) ?? File(path).readAsString();

  Future<String?> pickProjectPath() =>
      macFiles?.pick() ?? showProjectOpenDialog();

  // Hold one guard from the first dialog until the final file operation.
  // Only a confirmation handled here can request a nested save.
  Future<bool> _exclusive(Future<bool> Function() operation) async {
    if (_busy) return false;
    _busy = true;
    _editedWhileBusy = false;
    try {
      return await operation();
    } finally {
      _busy = false;
    }
  }

  Future<bool> _confirm(Future<UnsavedChoice?> Function() ask) async {
    final choice = await ask();
    if (!ref.mounted) return false;
    if (choice == UnsavedChoice.save) return _save();
    return choice == UnsavedChoice.discard;
  }

  bool _unchanged(List<ProjectorGroup> groups) {
    if (!ref.mounted) return false;
    if (!_editedWhileBusy &&
        _listsEqual(groups, ref.read(workspaceProvider.notifier).groups)) {
      return true;
    }
    state = state.copyWith(
      isDirty: _dirty,
      fileError: 'Project changed while waiting. Please try again.',
    );
    return false;
  }

  Future<bool> confirmExit(Future<UnsavedChoice?> Function() ask) =>
      _exclusive(() async {
        final groups = ref.read(workspaceProvider.notifier).groups;
        return await _confirm(ask) && _unchanged(groups);
      });

  // Null path means the native picker unless creating an empty project.
  Future<bool> changeProject({
    bool create = false,
    String? path,
    Future<UnsavedChoice?> Function()? confirm,
    bool Function()? canInstall,
  }) => _exclusive(() async {
    final groups = ref.read(workspaceProvider.notifier).groups;
    bool ready() => _unchanged(groups) && canInstall?.call() != false;

    if (confirm != null && !await _confirm(confirm)) return false;
    if (!ready()) return false;
    if (create) {
      _installProject(nodes: [], groups: [], tasks: []);
      return true;
    }
    final String? selected;
    try {
      selected = path ?? await pickProjectPath();
    } on FileSystemException {
      return _openFailed('Cannot access the selection. Choose the file again.');
    }
    if (selected == null || !ref.mounted) return false;
    return _openFile(selected, ready);
  });

  void _installProject({
    String? path,
    required List<ProjectorNode> nodes,
    required List<ProjectorGroup> groups,
    required List<ScheduledTask> tasks,
  }) {
    final workspace = ref.read(workspaceProvider.notifier);
    final previous = _suppressDirty;
    _suppressDirty = true;
    try {
      workspace.replaceProject(nodes, groups);
      _observedRevision = _savedRevision = workspace.revision;
      _savedTasks = List.of(tasks);
      ref.read(scheduledTasksProvider.notifier).loadTasks(tasks);
    } finally {
      _suppressDirty = previous;
    }
    state = ProjectState(
      currentFilePath: path,
      sessionId: workspace.sessionId,
      recentProjects: path == null
          ? state.recentProjects
          : _addToRecent(path, state.recentProjects),
    );
    workspace.startMonitoring();
  }

  bool _openFailed(String reason, {String? missingPath}) {
    if (!ref.mounted) return false;
    final message = 'Failed to open project: $reason';
    state = state.copyWith(
      fileError: message,
      recentProjects: missingPath == null
          ? null
          : _removeFromRecent(missingPath, state.recentProjects),
    );
    if (missingPath != null) _saveRecentProjects(state.recentProjects);
    ref
        .read(eventLogProvider.notifier)
        .log(
          LogEvent(
            severity: LogSeverity.error,
            type: LogEventType.command,
            message: message,
          ),
        );
    return false;
  }

  Future<bool> _openFile(String path, bool Function() ready) async {
    final List<ProjectorNode> nodes;
    final List<ProjectorGroup> groups;
    final List<ScheduledTask> tasks;
    var section = 'JSON';
    try {
      final contents = await readProjectFile(path);
      if (!ready()) return false;
      final json = jsonDecode(contents) as Map<String, dynamic>;
      final version = json['version'];
      if (json.containsKey('version') &&
          (version is! int || version < 1 || version > 3)) {
        return _openFailed('Unsupported project version. Expected 1, 2 or 3.');
      }
      section = 'projector list';
      nodes = _deserializeNodes(json);
      // The canvas keys cards by ID and the workspace uses it for edits.
      if (nodes.map((node) => node.id).toSet().length != nodes.length) {
        return _openFailed('Duplicate projector ID.');
      }
      section = 'groups';
      groups = _deserializeGroups(json);
      section = 'scheduled tasks';
      tasks = _deserializeTasks(json);
    } on PathNotFoundException {
      return _openFailed('File not found.', missingPath: path);
    } on FileSystemException {
      return _openFailed('Cannot read the project file.');
    } on FormatException {
      // Decoder exceptions can include file contents and credentials.
      return _openFailed('Invalid $section.');
    } on TypeError {
      return _openFailed('Invalid $section.');
    }

    _installProject(path: path, nodes: nodes, groups: groups, tasks: tasks);
    _saveRecentProjects(state.recentProjects);
    ref.read(workspaceProvider.notifier).refreshAll();
    return true;
  }

  Future<bool> saveProject() => _exclusive(() => _save());

  Future<bool> saveProjectAs() => _exclusive(() => _save(saveAs: true));

  Future<String?> pickSavePath(String name) => showProjectSaveDialog(name);

  bool _sameSession(int session) =>
      ref.mounted &&
      state.sessionId == session &&
      ref.read(workspaceProvider.notifier).sessionId == session;

  Future<bool> _save({bool saveAs = false}) async {
    final session = state.sessionId;
    final access = macFiles;
    try {
      var path = state.currentFilePath;
      if (saveAs || path == null) {
        final name = path == null ? 'project.pgrid' : _fileName(path);
        final selected =
            await (access?.pickDestination(name) ?? pickSavePath(name));
        if (selected == null || !_sameSession(session)) {
          return false;
        }
        path = selected.toLowerCase().endsWith('.pgrid')
            ? selected
            : '$selected.pgrid';
      }
      return await _writeToFile(path, session, access);
    } catch (_) {
      if (_sameSession(session)) {
        // File and encoder exceptions can contain paths, JSON and credentials.
        state = state.copyWith(
          fileError:
              'Failed to save project. Check the destination and try again.',
        );
      }
      return false;
    } finally {
      // Also release a panel grant if encoding or session validation failed.
      if (access != null) await access.end();
    }
  }

  // ── Native file dialogs (no plugin — uses OS shell) ───────────────────────

  static Future<String?> showProjectOpenDialog({
    bool twist = false,
    bool warpMap = false,
  }) async {
    final extension = warpMap ? 'c4tw' : (twist ? 'twistx' : 'pgrid');
    if (Platform.isWindows) {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'''
Add-Type -AssemblyName System.Windows.Forms
$owner = New-Object System.Windows.Forms.Form
$owner.TopMost = $true
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Filter = 'Projector Control Project (*.pgrid)|*.pgrid'
$dialog.Title = 'Open Project'
$r = $dialog.ShowDialog($owner)
$owner.Dispose()
if ($r -eq 'OK') { Write-Output $dialog.FileName }
'''
            .replaceAll(
              'Projector Control Project (*.pgrid)|*.pgrid',
              warpMap
                  ? 'Christie Warp Map (*.c4tw)|*.c4tw'
                  : twist
                  ? 'Christie Twist (*.twistx)|*.twistx'
                  : 'Projector Control Project (*.pgrid)|*.pgrid',
            ),
      ], stdoutEncoding: utf8);
      final path = result.stdout.toString().trim();
      return path.isEmpty ? null : path;
    } else if (Platform.isMacOS) {
      final result = await Process.run('osascript', [
        '-e',
        'POSIX path of (choose file with prompt "Open Project" of type {"$extension"})',
      ]);
      final path = result.stdout.toString().trim();
      return path.isEmpty ? null : path;
    }
    return null;
  }

  static Future<String?> showProjectSaveDialog(
    String defaultName, {
    bool twist = false,
  }) async {
    final extension = twist ? 'twistx' : 'pgrid';
    final safeName = defaultName.toLowerCase().endsWith('.$extension')
        ? defaultName
        : '$defaultName.$extension';

    if (Platform.isWindows) {
      // Escape single quotes for PowerShell single-quoted string literals.
      final escaped = safeName.replaceAll("'", "''");
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        '''
Add-Type -AssemblyName System.Windows.Forms
\$owner = New-Object System.Windows.Forms.Form
\$owner.TopMost = \$true
\$dialog = New-Object System.Windows.Forms.SaveFileDialog
\$dialog.Filter = '${twist ? 'Christie Twist' : 'Projector Control Project'} (*.$extension)|*.$extension'
\$dialog.DefaultExt = '$extension'
\$dialog.FileName = '$escaped'
\$dialog.Title = 'Save Project'
\$r = \$dialog.ShowDialog(\$owner)
\$owner.Dispose()
if (\$r -eq 'OK') { Write-Output \$dialog.FileName }
''',
      ]);
      final path = result.stdout.toString().trim();
      return path.isEmpty ? null : path;
    } else if (Platform.isMacOS) {
      // Escape double quotes for the AppleScript string literal.
      final escaped = safeName.replaceAll('"', '\\"');
      final result = await Process.run('osascript', [
        '-e',
        'POSIX path of (choose file name with prompt "Save Project" default name "$escaped")',
      ]);
      final path = result.stdout.toString().trim();
      return path.isEmpty ? null : path;
    }
    return null;
  }

  Future<bool> _writeToFile(
    String path,
    int session,
    MacProjectFiles? access,
  ) async {
    final workspace = ref.read(workspaceProvider.notifier);
    final revision = workspace.revision;
    final nodes = ref.read(workspaceProvider);
    final groups = workspace.groups;
    final tasks = [
      for (final task in ref.read(scheduledTasksProvider))
        task.copyWith(weekdays: task.weekdays?.toList()),
    ];
    final json = jsonEncode({
      'version': 3,
      'groups': groups.map(_serializeGroup).toList(),
      'nodes': nodes.map(_serializeNode).toList(),
      'scheduledTasks': tasks.map(_scheduledTaskToJson).toList(),
    });

    final staging = access == null
        ? null
        : await access.replacementDirectory(path);
    await _replaceFile(path, json, session, staging);
    if (access != null && !await access.end(saved: true)) {
      // The rename committed. Do not claim that a failed bookmark refresh
      // left the old bytes intact or allow a pending exit to discard edits.
      if (_sameSession(session)) {
        state = state.copyWith(
          fileError: 'Project written, but access could not be restored. Choose the file again.',
        );
      }
      return false;
    }
    if (!_sameSession(session)) return false;
    _savedRevision = revision;
    _savedTasks = tasks;
    final updated = _addToRecent(path, state.recentProjects);
    state = state.copyWith(
      currentFilePath: path,
      isDirty: _dirty,
      recentProjects: updated,
    );
    _saveRecentProjects(updated);
    return true;
  }

  Future<void> _replaceFile(
    String path,
    String json,
    int session,
    Directory? staging,
  ) async {
    final parent = staging ?? File(path).parent;
    if (staging == null) await parent.create(recursive: true);
    final random = Random.secure();
    final suffix = base64Url.encode(
      List.generate(12, (_) => random.nextInt(256)),
    );
    final temp = File(
      '${parent.path}${Platform.pathSeparator}.pgrid-$suffix.tmp',
    );
    // Only clean up a file we created, even if a name collision occurs.
    await temp.create(exclusive: true);
    try {
      await temp.writeAsString(json, flush: true);
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.file &&
          type != FileSystemEntityType.notFound) {
        throw const FileSystemException('Expected a regular project file');
      }
      if (!_sameSession(session)) {
        throw StateError('Project changed during save');
      }
      // Same-volume rename uses MoveFileExW with REPLACE_EXISTING on
      // Windows and rename(2) on macOS. Never unlink the destination first.
      await temp.rename(path);
    } catch (_) {
      try {
        await temp.delete();
      } on FileSystemException {
        // Preserve the original failure if cleanup is also denied.
      }
      rethrow;
    }
  }

  // ── Serialization ─────────────────────────────────────────────────────────

  Map<String, dynamic> _serializeNode(ProjectorNode node) => {
    'id': node.id,
    'name': node.name,
    'ipAddress': node.ipAddress,
    'brand': node.brand.name,
    'port': node.port,
    'login': node.login,
    'password': node.password,
    'x': node.x,
    'y': node.y,
    if (node.groupId != null) 'groupId': node.groupId,
  };

  static Map<String, dynamic> _serializeGroup(ProjectorGroup group) => {
    'id': group.id,
    'name': group.name,
    'color': group.color,
    'oscAddress': group.oscAddress,
  };

  List<ProjectorNode> _deserializeNodes(Map<String, dynamic> json) {
    final nodes = json['nodes'] as List<dynamic>;
    if (nodes.length > 500) {
      throw FormatException(
        'Project contains too many nodes (${nodes.length}); maximum is 500',
      );
    }
    return nodes.map((n) {
      final nodeJson = n as Map<String, dynamic>;
      final x = (nodeJson['x'] as num).toDouble();
      final y = (nodeJson['y'] as num).toDouble();
      if (!x.isFinite || !y.isFinite) throw const FormatException();
      return ProjectorNode(
        id: nodeJson['id'] as String,
        name: nodeJson['name'] as String,
        ipAddress: nodeJson['ipAddress'] as String,
        brand: _projectorBrandFromJson(nodeJson['brand'] as String?),
        port: (nodeJson['port'] as int).clamp(1, 65535),
        login: nodeJson['login'] as String,
        password: nodeJson['password'] as String,
        x: x,
        y: y,
        groupId: nodeJson['groupId'] as String?,
      );
    }).toList();
  }

  static ProjectorBrand _projectorBrandFromJson(Object? value) =>
      ProjectorBrand.values.firstWhere(
        (brand) => brand.name == value,
        orElse: () => ProjectorBrand.panasonic,
      );

  static List<ProjectorGroup> _deserializeGroups(Map<String, dynamic> json) {
    final groups = json['groups'] as List<dynamic>?;
    if (groups == null) return [];
    return groups
        .cast<Map<String, dynamic>>()
        .map(
          (g) => ProjectorGroup(
            id: g['id'] as String,
            name: g['name'] as String,
            color: g['color'] as int,
            oscAddress: (g['oscAddress'] as String?) ?? '',
          ),
        )
        .toList();
  }

  static List<ScheduledTask> _deserializeTasks(Map<String, dynamic> json) {
    final list = json['scheduledTasks'] as List<dynamic>?;
    if (list == null) return [];
    return list
        .map((e) => _scheduledTaskFromJson(e as Map<String, dynamic>))
        .toList();
  }

  static ScheduledTask _scheduledTaskFromJson(Map<String, dynamic> j) {
    final time = j['timeOfDay'] as String?;
    if (time != null && !RegExp(r'^([01]?\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      throw const FormatException();
    }
    final weekdays = (j['weekdays'] as List<dynamic>?)?.cast<int>().toList();
    if (weekdays != null && weekdays.any((day) => day < 1 || day > 7)) {
      throw const FormatException();
    }
    return ScheduledTask(
      id: j['id'] as String,
      name: j['name'] as String,
      command: j['command'] as String,
      commandLabel: j['commandLabel'] as String,
      target: ScheduleTarget.values.firstWhere(
        (e) => e.name == (j['target'] ?? 'all'),
        orElse: () => throw const FormatException(),
      ),
      targetGroupId: j['targetGroupId'] as String?,
      scheduleType: ScheduleType.values.firstWhere(
        (e) => e.name == (j['scheduleType'] ?? 'daily'),
        orElse: () => throw const FormatException(),
      ),
      oneTimeAt: j['oneTimeAt'] != null
          ? DateTime.parse(j['oneTimeAt'] as String)
          : null,
      timeOfDay: time,
      weekdays: weekdays,
      enabled: j['enabled'] as bool? ?? true,
      lastRunAt: j['lastRunAt'] != null
          ? DateTime.parse(j['lastRunAt'] as String)
          : null,
    );
  }

  static Map<String, dynamic> _scheduledTaskToJson(ScheduledTask t) => {
    'id': t.id,
    'name': t.name,
    'command': t.command,
    'commandLabel': t.commandLabel,
    'target': t.target.name,
    if (t.targetGroupId != null) 'targetGroupId': t.targetGroupId,
    'scheduleType': t.scheduleType.name,
    if (t.oneTimeAt != null) 'oneTimeAt': t.oneTimeAt!.toIso8601String(),
    if (t.timeOfDay != null) 'timeOfDay': t.timeOfDay,
    if (t.weekdays != null) 'weekdays': t.weekdays,
    'enabled': t.enabled,
    if (t.lastRunAt != null) 'lastRunAt': t.lastRunAt!.toIso8601String(),
  };

  // ── Recent projects ───────────────────────────────────────────────────────

  List<String> _loadRecentProjects() {
    try {
      final file = File(_recentProjectsPath);
      if (!file.existsSync()) return [];
      final list = jsonDecode(file.readAsStringSync()) as List<dynamic>;
      // Sandboxed files may be invisible until Open resolves their bookmarks.
      if (macFiles != null) return List<String>.from(list);
      return list.cast<String>().where((p) => File(p).existsSync()).toList();
    } catch (_) {
      return [];
    }
  }

  void _saveRecentProjects(List<String> recent) {
    try {
      final file = File(_recentProjectsPath);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(recent));
    } catch (_) {}
  }

  List<String> _addToRecent(String path, List<String> current) {
    final updated = [path, ...current.where((p) => p != path)];
    return updated.take(10).toList();
  }

  List<String> _removeFromRecent(String path, List<String> current) {
    return current.where((p) => p != path).toList();
  }

  void clearRecentProjects() {
    state = state.copyWith(recentProjects: []);
    _saveRecentProjects([]);
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  static String _fileName(String path) => path.split(RegExp(r'[/\\]')).last;
}

/// Returns just the file name from a full path.
String projectFileName(String path) => path.split(RegExp(r'[/\\]')).last;

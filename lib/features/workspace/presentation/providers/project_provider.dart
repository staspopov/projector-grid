import 'dart:convert';
import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../core/services/app_config_dir.dart';
import '../../domain/log_event.dart';
import '../../domain/projector_group.dart';
import '../../domain/projector_node.dart';
import '../../domain/scheduled_task.dart';
import 'event_log_provider.dart';
import 'scheduled_tasks_provider.dart';
import 'workspace_provider.dart';

part 'project_provider.g.dart';

class ProjectState {
  final String? currentFilePath;
  final bool isDirty;
  // A successful reopen of the same path also needs a fresh canvas.
  final int sessionId;
  final String? openError;
  final List<String> recentProjects;

  const ProjectState({
    this.currentFilePath,
    this.isDirty = false,
    this.sessionId = 0,
    this.openError,
    this.recentProjects = const [],
  });

  ProjectState copyWith({
    String? currentFilePath,
    bool? isDirty,
    String? openError,
    List<String>? recentProjects,
  }) {
    return ProjectState(
      currentFilePath: currentFilePath ?? this.currentFilePath,
      isDirty: isDirty ?? this.isDirty,
      sessionId: sessionId,
      openError: openError,
      recentProjects: recentProjects ?? this.recentProjects,
    );
  }
}

@riverpod
class ProjectStateNotifier extends _$ProjectStateNotifier {
  bool _suppressDirty = false;
  bool _switching = false;
  bool _editedDuringSwitch = false;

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
    if (_switching) _editedDuringSwitch = true;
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
    if (_switching) return false;
    _switching = true;
    try {
      _installProject(nodes: [], groups: [], tasks: []);
      return true;
    } finally {
      _switching = false;
    }
  }

  Future<bool> openProject(String path) => changeProject(path: path);

  Future<bool> pickAndOpenProject() => changeProject();

  Future<String> readProjectFile(String path) => File(path).readAsString();

  Future<String?> pickProjectPath() => showProjectOpenDialog();

  // All UI entry points acquire this guard before asking about unsaved edits.
  // Null path means the native picker unless creating an empty project.
  Future<bool> changeProject({
    bool create = false,
    String? path,
    Future<bool> Function()? confirm,
    bool Function()? canInstall,
  }) async {
    if (_switching) return false;
    _switching = true;
    _editedDuringSwitch = false;
    try {
      final workspace = ref.read(workspaceProvider.notifier);
      final groups = workspace.groups;
      bool ready() {
        if (!ref.mounted || canInstall?.call() == false) return false;
        if (_editedDuringSwitch || !_listsEqual(groups, workspace.groups)) {
          state = state.copyWith(
            isDirty: _dirty,
            openError: 'Project changed while waiting. Please try again.',
          );
          return false;
        }
        return true;
      }

      if (confirm != null && !await confirm()) return false;
      if (!ready()) return false;
      if (create) {
        _installProject(nodes: [], groups: [], tasks: []);
        return true;
      }
      final selected = path ?? await pickProjectPath();
      if (selected == null || !ref.mounted) return false;
      return await _openFile(selected, ready);
    } finally {
      _switching = false;
    }
  }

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
      openError: message,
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

  /// Saves to current file if it exists, otherwise triggers saveProjectAs.
  Future<bool> saveProject() async {
    if (state.currentFilePath != null) {
      return _writeToFile(state.currentFilePath!);
    }
    return saveProjectAs();
  }

  Future<String?> pickSavePath(String name) => showProjectSaveDialog(name);

  /// Always shows the save dialog regardless of current file path.
  Future<bool> saveProjectAs() async {
    final defaultName = state.currentFilePath != null
        ? _fileName(state.currentFilePath!)
        : 'project.pgrid';

    final session = state.sessionId;
    final path = await pickSavePath(defaultName);
    if (!ref.mounted || state.sessionId != session) return false;
    if (path == null) return false;
    final filePath = path.endsWith('.pgrid') ? path : '$path.pgrid';
    return _writeToFile(filePath);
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
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Filter = 'Projector Grid Project (*.pgrid)|*.pgrid'
$dialog.Title = 'Open Project'
$r = $dialog.ShowDialog($owner)
$owner.Dispose()
if ($r -eq 'OK') { Write-Output $dialog.FileName }
'''
            .replaceAll(
              'Projector Grid Project (*.pgrid)|*.pgrid',
              warpMap
                  ? 'Christie Warp Map (*.c4tw)|*.c4tw'
                  : twist
                  ? 'Christie Twist (*.twistx)|*.twistx'
                  : 'Projector Grid Project (*.pgrid)|*.pgrid',
            ),
      ]);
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
\$dialog.Filter = '${twist ? 'Christie Twist' : 'Projector Grid Project'} (*.$extension)|*.$extension'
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

  Future<bool> _writeToFile(String path) async {
    try {
      final wsNotifier = ref.read(workspaceProvider.notifier);
      final session = wsNotifier.sessionId;
      final revision = wsNotifier.revision;
      final nodes = ref.read(workspaceProvider);
      final groups = wsNotifier.groups;
      final tasks = List.of(ref.read(scheduledTasksProvider));
      final json = jsonEncode({
        'version': 3,
        'groups': groups.map(_serializeGroup).toList(),
        'nodes': nodes.map(_serializeNode).toList(),
        'scheduledTasks': tasks.map(_scheduledTaskToJson).toList(),
      });

      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsString(json);
      if (!ref.mounted || session != wsNotifier.sessionId) return false;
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
    } catch (_) {
      return false;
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

import 'dart:math';
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/projector_node.dart';
import '../../domain/projector_group.dart';
import '../../domain/log_event.dart';
import '../../../../core/services/projector_probe_result.dart';
import '../../../../core/services/panasonic_inputs.dart';
import '../../../../core/services/panasonic_protocol_service.dart';
import '../../domain/projector_command.dart';
import '../../domain/christie_network.dart';
import '../../domain/christie_warp_map.dart';
import '../../infrastructure/drivers/projector_driver.dart';
import '../../infrastructure/drivers/projector_driver_registry.dart';
import '../../infrastructure/drivers/christie_driver.dart';
import '../../infrastructure/drivers/panasonic_driver.dart';
import 'event_log_provider.dart';
import 'selection_provider.dart';
import 'poll_status_provider.dart';
import 'app_settings_provider.dart';

part 'workspace_provider.g.dart';

@riverpod
class WorkspaceNotifier extends _$WorkspaceNotifier {
  WorkspaceNotifier({
    ProjectorDriverRegistry? driverRegistry,
    ProjectorDriverRegistry Function()? createRegistry,
  }) : _createRegistry = createRegistry ?? ProjectorDriverRegistry.new,
       _driverRegistry =
           driverRegistry ??
           createRegistry?.call() ??
           ProjectorDriverRegistry();

  final ProjectorDriverRegistry Function() _createRegistry;
  ProjectorDriverRegistry _driverRegistry;
  // Never rewind on Undo or reuse a deleted card's connection.
  int _nextConnectionGeneration = 1;
  int _sessionId = 0;
  int get sessionId => _sessionId;
  bool _active(int session) => !_isPollingDisposed && session == _sessionId;
  Timer? _pollingTimer;
  Timer? _healthTimer;
  final _fullPolls = <int, Completer<void>>{};
  final _activeFullPolls = <int>{};
  final _fullQueue = Queue<ProjectorNode>();
  final _healthDue = <String, Duration>{};
  final _recoveryPolls = <int>{};
  final _healthClock = Stopwatch();
  int _runningFullPolls = 0;
  static const _fullConcurrency = 16;
  static const _healthConcurrency = 12;
  static const _recoveryConcurrency = 4;
  static const _healthInterval = Duration(seconds: 3);
  static const _recoveryInterval = Duration(seconds: 12);
  final _healthPolls = <int, Future<void>>{};
  int _pollingIntervalSeconds = 60;
  int _pollingGeneration = 0;
  bool _isPollingDisposed = false;
  bool _refreshPending = false;
  final _missedHealthReads = <String, int>{};
  StreamSubscription<ChristieSignalUpdate>? _signalSubscription;
  final Map<String, ({String input, String signal})> _lastSignals = {};

  static const int _maxHistorySize = 50;
  final List<_WorkspaceSnapshot> _undoStack = [];
  final List<_WorkspaceSnapshot> _redoStack = [];
  int _revision = 0;
  int _nextRevision = 1;
  int get revision => _revision;
  _WorkspaceSnapshot? _moveStart;
  final _optimisticTimers = <Timer, int>{};
  final _pendingCommands = <void Function()>{};

  // A device may never answer. Detach callers at the switch and consume
  // any late error without keeping listeners for already finished commands.
  Future<T> _untilSwitch<T>(Future<T> operation, T cancelled) {
    final result = Completer<T>();
    void cancel() => result.complete(cancelled);
    _pendingCommands.add(cancel);
    operation.then(
      (value) {
        if (_pendingCommands.remove(cancel)) result.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (_pendingCommands.remove(cancel)) result.completeError(error, stack);
      },
    );
    return result.future;
  }

  List<ProjectorGroup> _groups = [];
  List<ProjectorGroup> get groups => List.unmodifiable(_groups);

  @override
  List<ProjectorNode> build() {
    _pollingIntervalSeconds = ref
        .read(appSettingsProvider)
        .pollingIntervalSeconds;
    startMonitoring();
    ref.onDispose(() {
      _isPollingDisposed = true;
      _stopMonitoring();
    });
    return [];
  }

  void startMonitoring() {
    if (_isPollingDisposed || _signalSubscription != null) return;
    final session = _sessionId;
    _signalSubscription = _driverRegistry.christieSignalUpdates.listen((
      update,
    ) {
      if (_active(session)) _applyChristieSignal(update);
    });
    _startPolling(seconds: _pollingIntervalSeconds);
    _healthClock.start();
    _healthTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _startDueHealthPolls(),
    );
  }

  void _stopMonitoring() {
    _pollingGeneration++;
    _pollingTimer?.cancel();
    _healthTimer?.cancel();
    for (final timer in _optimisticTimers.keys) {
      timer.cancel();
    }
    _optimisticTimers.clear();
    _signalSubscription?.cancel();
    _signalSubscription = null;
    for (final cancel in _pendingCommands) {
      cancel();
    }
    _pendingCommands.clear();
    _driverRegistry.dispose();
    // Includes both queued and running reads. Their late finally blocks
    // belong to the retired session and must not complete these again.
    for (final done in _fullPolls.values) {
      done.complete();
    }
    _fullPolls.clear();
    _fullQueue.clear();
    _activeFullPolls.clear();
    _runningFullPolls = 0;
    _refreshPending = false;
    _healthPolls.clear();
    _recoveryPolls.clear();
    _healthDue.clear();
    _missedHealthReads.clear();
    _lastSignals.clear();
  }

  // ── Undo / Redo ──────────────────────────────────────────────────────────

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  /// Strips transient fields so snapshots only capture user-editable state.
  List<ProjectorNode> _stripTransient(List<ProjectorNode> nodes) {
    return nodes
        .map(
          (n) => n.copyWith(
            connectionStatus: ConnectionStatus.offline,
            powerStatus: PowerStatus.standby,
            shutterStatus: ShutterStatus.closed,
            modelName: null,
            connectionGeneration: 0,
            serialNumber: '-',
            runtime: '-',
            intakeTemp: '-',
            exhaustTemp: '-',
            acVoltage: '-',
            errors: '-',
            input: '-',
            signal: '-',
            lensThrowRatio: null,
            activeLamps: -1,
          ),
        )
        .toList();
  }

  _WorkspaceSnapshot _createSnapshot() {
    return _WorkspaceSnapshot(
      revision: _revision,
      nodes: _stripTransient(state),
      groups: List.of(_groups),
    );
  }

  void _saveSnapshot() {
    endMove();
    _recordUndo(_createSnapshot());
    _revision = _nextRevision++;
  }

  void _recordUndo(_WorkspaceSnapshot before) {
    _undoStack.add(before);
    if (_undoStack.length > _maxHistorySize) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  /// Restores a snapshot while preserving live telemetry from current state.
  List<ProjectorNode> _mergeWithTelemetry(
    List<ProjectorNode> snapshot,
    List<ProjectorNode> refresh,
  ) {
    final currentMap = {for (var n in state) n.id: n};
    return snapshot.map((saved) {
      final live = currentMap[saved.id];
      if (live != null && _sameEndpoint(saved, live)) {
        return saved.copyWith(
          connectionGeneration: live.connectionGeneration,
          modelName: live.modelName,
          connectionStatus: live.connectionStatus,
          powerStatus: live.powerStatus,
          shutterStatus: live.shutterStatus,
          serialNumber: live.serialNumber,
          runtime: live.runtime,
          intakeTemp: live.intakeTemp,
          exhaustTemp: live.exhaustTemp,
          acVoltage: live.acVoltage,
          errors: live.errors,
          input: live.input,
          signal: live.signal,
          lensThrowRatio: live.lensThrowRatio,
          activeLamps: live.activeLamps,
        );
      }
      final restored = _newConnection(saved);
      refresh.add(restored);
      return restored;
    }).toList();
  }

  void _restoreSnapshot(_WorkspaceSnapshot snapshot) {
    final refresh = <ProjectorNode>[];
    final restored = _mergeWithTelemetry(snapshot.nodes, refresh);
    _revision = snapshot.revision;
    _groups = List.of(snapshot.groups);
    state = restored;
    _prunePollingState();
    for (final node in refresh) {
      _resetEndpoint(node);
    }
    ref.read(selectionProvider.notifier).clear();
    _notifyStateChanged();
  }

  void undo() {
    endMove();
    if (!canUndo) return;
    _redoStack.add(_createSnapshot());
    _restoreSnapshot(_undoStack.removeLast());
  }

  void redo() {
    endMove();
    if (!canRedo) return;
    _undoStack.add(_createSnapshot());
    _restoreSnapshot(_redoStack.removeLast());
  }

  bool get isMoving => _moveStart != null;

  void saveBeforeMove() {
    _moveStart ??= _createSnapshot();
  }

  // Preview positions without consuming history or invalidating redo.
  void _previewMove(List<ProjectorNode> nodes) {
    if (listEquals(nodes, state)) return;
    saveBeforeMove();
    _revision = _nextRevision++;
    state = nodes;
  }

  void endMove() {
    final before = _moveStart;
    if (before == null) return;
    _moveStart = null;
    if (_revision == before.revision) return;
    if (listEquals(before.nodes, _stripTransient(state))) {
      _revision = before.revision;
    } else {
      _recordUndo(before);
    }
    state = [...state];
  }

  // ── Groups ─────────────────────────────────────────────────────────────

  void setGroups(List<ProjectorGroup> groups) {
    _groups = List.of(groups);
  }

  void addGroup(ProjectorGroup group) {
    _saveSnapshot();
    _groups = [..._groups, group];
    // Trigger state rebuild so listeners (UI) update.
    state = [...state];
  }

  void updateGroup(ProjectorGroup updated) {
    if (!_groups.any((g) => g.id == updated.id && g != updated)) return;
    _saveSnapshot();
    _groups = _groups.map((g) => g.id == updated.id ? updated : g).toList();
    state = [...state];
  }

  void deleteGroup(String groupId) {
    if (!_groups.any((g) => g.id == groupId)) return;
    _saveSnapshot();
    _groups = _groups.where((g) => g.id != groupId).toList();
    // Unassign nodes that belonged to the deleted group.
    state = state
        .map((n) => n.groupId == groupId ? n.copyWith(groupId: null) : n)
        .toList();
  }

  void assignNodesToGroup(List<String> nodeIds, String? groupId) {
    final idSet = nodeIds.toSet();
    if (!state.any((n) => idSet.contains(n.id) && n.groupId != groupId)) return;
    _saveSnapshot();
    state = state
        .map((n) => idSet.contains(n.id) ? n.copyWith(groupId: groupId) : n)
        .toList();
  }

  /// Invoked whenever projector connection/status state changes (used by OSC to push status).
  void Function()? onStateChanged;

  void _notifyStateChanged() => onStateChanged?.call();

  void _logEvent(LogEvent event) {
    ref.read(eventLogProvider.notifier).log(event);
  }

  ProjectorNode _newConnection(ProjectorNode node) =>
      node.copyWith(connectionGeneration: _nextConnectionGeneration++);

  // History compares configuration only. Async work must also match its lifetime.
  bool _sameEndpoint(ProjectorNode n, ProjectorNode source) =>
      n.id == source.id &&
      n.brand == source.brand &&
      n.ipAddress == source.ipAddress &&
      n.port == source.port &&
      n.login == source.login &&
      n.password == source.password;

  bool _sameConnection(ProjectorNode n, ProjectorNode source) =>
      n.connectionGeneration == source.connectionGeneration &&
      _sameEndpoint(n, source);

  ProjectorNode? _currentEndpoint(ProjectorNode source) => _isPollingDisposed
      ? null
      : state.where((n) => _sameConnection(n, source)).firstOrNull;

  void _trackSignal(
    ProjectorNode node,
    PowerStatus power,
    String input,
    String signal,
  ) {
    final previous = _lastSignals[node.id];
    bool lost(String signal) =>
        signal == 'NO SIGNAL' || signal.startsWith('PARTIAL SIGNAL');
    final known = input != '-' && signal != 'SIGNAL UNKNOWN' && signal != '-';
    if (known && power == PowerStatus.on) {
      if (previous != null &&
          previous.input == input &&
          lost(previous.signal) != lost(signal)) {
        _logEvent(
          LogEvent(
            severity: lost(signal) ? LogSeverity.warning : LogSeverity.success,
            type: LogEventType.connectivity,
            message: lost(signal)
                ? 'Signal lost: $input — $signal'
                : 'Signal restored: $input — $signal',
            projectorIp: node.ipAddress,
            projectorName: node.name,
          ),
        );
      }
      _lastSignals[node.id] = (input: input, signal: signal);
    } else {
      // Unknown/network outages and power transitions are not cable failures.
      _lastSignals.remove(node.id);
    }
  }

  String? _knownModel(String? value, String? previous) =>
      value == null || value.trim().isEmpty || value.trim() == '-'
      ? previous
      : value;

  void _applyChristieSignal(ChristieSignalUpdate update) {
    final node = _currentEndpoint(update.node);
    if (node == null) return;
    final live = update.telemetry;
    _trackSignal(node, live.powerStatus, live.input, live.signal);
    final power = live.powerStatus == PowerStatus.unknown
        ? node.powerStatus
        : live.powerStatus;
    final errors = live.errors == '-' ? node.errors : live.errors;
    String knownValue(String reading, String previous) =>
        reading == '-' ? previous : reading;
    final updated = node.copyWith(
      modelName: _knownModel(live.modelName, node.modelName),
      connectionStatus: live.connectionStatus,
      input: knownValue(live.input, node.input),
      signal: live.signal,
      lensThrowRatio: live.lensThrowRatio,
      powerStatus: power,
      shutterStatus: live.shutterKnown
          ? live.shutterStatus
          : node.shutterStatus,
      errors: errors,
      serialNumber: knownValue(live.serialNumber, node.serialNumber),
      runtime: knownValue(live.runtime, node.runtime),
      intakeTemp: knownValue(live.intakeTemp, node.intakeTemp),
      exhaustTemp: knownValue(live.exhaustTemp, node.exhaustTemp),
      acVoltage: knownValue(live.acVoltage, node.acVoltage),
      activeLamps: live.activeLamps < 0 ? node.activeLamps : live.activeLamps,
    );
    if (node == updated) return;
    state = [
      for (final n in state)
        if (n.id == node.id) updated else n,
    ];
    _logHardwareErrorChange(node, errors);
    _notifyStateChanged();
  }

  void _startDueHealthPolls() {
    final session = _sessionId;
    final now = _healthClock.elapsed;
    final nodes = state.where((node) => node.brand == ProjectorBrand.panasonic);
    for (final node in nodes) {
      final due = _healthDue[node.id];
      if ((due != null && due > now) ||
          _activeFullPolls.contains(node.connectionGeneration)) {
        continue;
      }
      if (node.connectionStatus == ConnectionStatus.offline) {
        if (_recoveryPolls.length >= _recoveryConcurrency ||
            _fullPolls.containsKey(node.connectionGeneration)) {
          continue;
        }
        _healthDue[node.id] = now + _recoveryInterval;
        _recoveryPolls.add(node.connectionGeneration);
        unawaited(
          _pollSingleProjector(node).whenComplete(() {
            if (_active(session)) {
              _recoveryPolls.remove(node.connectionGeneration);
            }
          }),
        );
      } else if (_healthPolls.length < _healthConcurrency &&
          !_healthPolls.containsKey(node.connectionGeneration) &&
          (node.connectionStatus == ConnectionStatus.connected ||
              node.connectionStatus == ConnectionStatus.unprotected)) {
        unawaited(_pollPanasonicHealth(node));
      }
    }
  }

  Future<void> _pollPanasonicHealth(ProjectorNode source) async {
    final node = _currentEndpoint(source);
    if (node == null ||
        _activeFullPolls.contains(node.connectionGeneration) ||
        _healthPolls.containsKey(node.connectionGeneration) ||
        (node.connectionStatus != ConnectionStatus.connected &&
            node.connectionStatus != ConnectionStatus.unprotected)) {
      return;
    }
    final session = _sessionId;
    final poll = _readPanasonicHealth(node);
    _healthPolls[node.connectionGeneration] = poll;
    try {
      await poll;
    } on Exception {
      if (!_active(session)) return;
      final current = _currentEndpoint(node);
      if (current != null) _recordMissedHealthRead(current);
    } finally {
      if (_active(session)) {
        _healthPolls.remove(node.connectionGeneration);
        if (_currentEndpoint(node) != null) {
          _healthDue[node.id] = _healthClock.elapsed + _healthInterval;
        }
      }
    }
  }

  Future<void> _readPanasonicHealth(ProjectorNode node) async {
    final driver = _driverRegistry.forNode(node) as PanasonicDriver;
    final session = _sessionId;
    final health = await driver.pollHealth(node);
    if (!_active(session)) return;
    final current = _currentEndpoint(node);
    if (current == null) return;
    final power = health.power;
    if (power == null) {
      _recordMissedHealthRead(current);
      return;
    }
    _missedHealthReads.remove(current.id);
    final errors = health.errors;
    _trackSignal(current, power, health.input, health.signal);
    final updated = current.copyWith(
      powerStatus: power,
      errors: errors,
      input: health.input == '-' ? current.input : health.input,
      signal: health.signal,
    );
    if (current == updated) return;
    state = [
      for (final n in state)
        if (n.id == current.id) updated else n,
    ];
    _logHardwareErrorChange(current, errors);
    _notifyStateChanged();
  }

  void _recordMissedHealthRead(ProjectorNode node) {
    _lastSignals.remove(node.id);
    final misses = (_missedHealthReads[node.id] ?? 0) + 1;
    if (misses >= 2) {
      _missedHealthReads.remove(node.id);
      _markOffline(node);
    } else {
      _missedHealthReads[node.id] = misses;
    }
  }

  void _logHardwareErrorChange(ProjectorNode node, String errors) {
    if (errors == node.errors ||
        errors.startsWith('N/A') ||
        errors.startsWith('UNAVAILABLE') ||
        errors == 'NO ERRORS' ||
        errors == '-') {
      return;
    }
    _logEvent(
      LogEvent(
        severity: errors.startsWith('WARNING:') && !errors.contains('ERROR:')
            ? LogSeverity.warning
            : LogSeverity.error,
        type: LogEventType.hardware,
        message: 'Hardware error: $errors',
        projectorIp: node.ipAddress,
        projectorName: node.name,
      ),
    );
  }

  void _startPolling({int seconds = 60}) {
    _pollingIntervalSeconds = seconds;
    _pollingGeneration++; // invalidates any in-flight poll's reschedule
    _pollingTimer?.cancel();
    _pollingTimer = null;
    _scheduleNextPoll(_pollingGeneration);
  }

  void _scheduleNextPoll(int generation) {
    _pollingTimer = Timer(Duration(seconds: _pollingIntervalSeconds), () async {
      await _pollAllProjectors();
      // Only reschedule if this generation is still the active one.
      // If _startPolling was called while we were awaiting, the generation
      // will have been bumped and we bail out — the new chain is already running.
      if (!_isPollingDisposed && _pollingGeneration == generation) {
        _notifyStateChanged();
        _scheduleNextPoll(generation);
      }
    });
  }

  Future<void> refreshAll() {
    if (_isPollingDisposed) return Future.value();
    if (ref.read(pollStatusProvider).isPolling) _refreshPending = true;
    return _pollAllProjectors();
  }

  void replaceProject(List<ProjectorNode> nodes, List<ProjectorGroup> groups) {
    // Revoke ownership before disposing drivers or publishing any new state.
    _sessionId++;
    _stopMonitoring();
    ref.invalidate(pollStatusProvider);
    _driverRegistry = _createRegistry();
    _undoStack.clear();
    _redoStack.clear();
    _moveStart = null;
    endMarqueeSelection();
    setGroups(groups);
    setNodes(nodes, initial: true);
  }

  void setNodes(List<ProjectorNode> nodes, {bool initial = false}) {
    if (initial) {
      _revision = 0;
      _nextRevision = 1;
    } else if (!listEquals(_stripTransient(state), _stripTransient(nodes))) {
      _revision = _nextRevision++;
    }
    final previous = {
      if (!initial)
        for (final n in state) n.id: n,
    };
    state = nodes.map((node) {
      final old = previous[node.id];
      return old != null && _sameEndpoint(old, node)
          ? node.copyWith(connectionGeneration: old.connectionGeneration)
          : _newConnection(node);
    }).toList();
    _prunePollingState();
    _missedHealthReads.clear();
    _healthDue.clear();
    _lastSignals.clear();
    ref.read(selectionProvider.notifier).clear();
  }

  void setPollingInterval(int seconds) {
    _startPolling(seconds: seconds);
  }

  Future<void> _pollAllProjectors() async {
    if (ref.read(pollStatusProvider).isPolling) return;

    final session = _sessionId;
    ref.read(pollStatusProvider.notifier).started();
    try {
      await Future.wait(state.map(_pollSingleProjector));
    } finally {
      if (_active(session)) {
        ref.read(pollStatusProvider.notifier).completed();
        if (_refreshPending) {
          _refreshPending = false;
          unawaited(_pollAllProjectors());
        }
      }
    }
  }

  Future<void> _pollSingleProjector(ProjectorNode node) {
    if (_isPollingDisposed) return Future.value();
    final pending = _fullPolls[node.connectionGeneration];
    if (pending != null) return pending.future;
    final done = Completer<void>();
    _fullPolls[node.connectionGeneration] = done;
    _fullQueue.add(node);
    _startQueuedFullPolls();
    return done.future;
  }

  void _startQueuedFullPolls() {
    while (!_isPollingDisposed &&
        _runningFullPolls < _fullConcurrency &&
        _fullQueue.isNotEmpty) {
      _runningFullPolls++;
      unawaited(_runFullPoll(_fullQueue.removeFirst()));
    }
  }

  Future<void> _runFullPoll(ProjectorNode node) async {
    final session = _sessionId;
    _activeFullPolls.add(node.connectionGeneration);
    try {
      await _healthPolls[node.connectionGeneration]?.onError<Exception>(
        (_, _) {},
      );
      if (!_active(session)) return;
      final current = _currentEndpoint(node);
      if (current != null) await _readFullTelemetry(current);
    } on Exception {
      if (!_active(session)) return;
      final current = _currentEndpoint(node);
      if (current != null) _markOffline(current);
    } finally {
      if (_active(session)) {
        _runningFullPolls--;
        _activeFullPolls.remove(node.connectionGeneration);
        _fullPolls.remove(node.connectionGeneration)?.complete();
        _startQueuedFullPolls();
      }
    }
  }

  Future<void> _readFullTelemetry(ProjectorNode node) async {
    final oldStatus = node.connectionStatus;

    final driver = _driverRegistry.forNode(node);
    final session = _sessionId;
    final probe = await driver.probe(node);
    if (!_active(session)) return;
    final afterProbe = _currentEndpoint(node);
    if (afterProbe == null) return;

    if (probe == ProbeResult.unauthorized) {
      _lastSignals.remove(afterProbe.id);
      if (afterProbe.connectionStatus == ConnectionStatus.unauthorized) return;
      _logEvent(
        LogEvent(
          severity: LogSeverity.error,
          type: LogEventType.connectivity,
          message: 'Authentication failed',
          projectorIp: node.ipAddress,
          projectorName: node.name,
        ),
      );
      state = state
          .map(
            (n) => n.id == node.id
                ? n.copyWith(connectionStatus: ConnectionStatus.unauthorized)
                : n,
          )
          .toList();
      _notifyStateChanged();
      return;
    }

    if (probe == ProbeResult.offline) {
      _markOffline(afterProbe);
      return;
    }

    final targetStatus = probe == ProbeResult.unprotected
        ? ConnectionStatus.unprotected
        : ConnectionStatus.connected;

    final telemetry = await (driver is ChristieDriver
        ? driver.refreshTelemetry(node)
        : driver.poll(node));
    if (!_active(session)) return;
    final current = _currentEndpoint(node);
    if (current == null) return;
    if (driver is ChristieDriver && telemetry != null) {
      _applyChristieSignal(ChristieSignalUpdate(current, telemetry));
      return;
    }

    if (telemetry != null) {
      _trackSignal(
        current,
        telemetry.powerStatus,
        telemetry.input,
        telemetry.signal,
      );
      if (oldStatus == ConnectionStatus.offline ||
          oldStatus == ConnectionStatus.unauthorized) {
        _logEvent(
          LogEvent(
            severity: LogSeverity.success,
            type: LogEventType.connectivity,
            message: 'Came online',
            projectorIp: node.ipAddress,
            projectorName: node.name,
          ),
        );
      }

      final updated = current.copyWith(
        modelName: _knownModel(telemetry.modelName, current.modelName),
        serialNumber: telemetry.serialNumber,
        powerStatus: telemetry.powerStatus,
        shutterStatus: telemetry.shutterKnown
            ? telemetry.shutterStatus
            : current.shutterStatus,
        input: telemetry.input,
        signal: telemetry.signal,
        activeLamps: telemetry.activeLamps,
        runtime: telemetry.runtime,
        intakeTemp: telemetry.intakeTemp,
        exhaustTemp: telemetry.exhaustTemp,
        acVoltage: telemetry.acVoltage,
        errors: telemetry.errors,
        connectionStatus: targetStatus,
      );
      if (current == updated) return;
      state = [
        for (final n in state)
          if (n.id == node.id) updated else n,
      ];
      _notifyStateChanged();

      _logHardwareErrorChange(current, telemetry.errors);
    } else {
      _markOffline(current);
    }
  }

  void _markOffline(ProjectorNode node) {
    _lastSignals.remove(node.id);
    if (node.connectionStatus == ConnectionStatus.offline) return;
    _logEvent(
      LogEvent(
        severity: LogSeverity.warning,
        type: LogEventType.connectivity,
        message: 'Went offline',
        projectorIp: node.ipAddress,
        projectorName: node.name,
      ),
    );
    state = [
      for (final n in state)
        if (n.id == node.id)
          n.copyWith(
            connectionStatus: ConnectionStatus.offline,
            signal: 'SIGNAL UNKNOWN',
          )
        else
          n,
    ];
    _notifyStateChanged();
  }

  static const double _gridOriginX = 40;
  static const double _gridOriginY = 40;
  static const double _gridHGap = 20;
  static const double _gridVGap = 22;
  static const int _gridMaxCols = 10;

  (double, double) _gridPosition(int index) {
    final col = index % _gridMaxCols;
    final row = index ~/ _gridMaxCols;
    return (
      _gridOriginX + col * (projectorCardWidth + _gridHGap),
      _gridOriginY + row * (projectorCardHeight + _gridVGap),
    );
  }

  void addProjectors(List<Map<String, dynamic>> configs) {
    final rand = Random();

    int idx = 0;
    final newNodes = configs.map((config) {
      ConnectionStatus connStatus = ConnectionStatus.offline;
      if (config['status'] == 'online') {
        connStatus = ConnectionStatus.connected;
      } else if (config['status'] == 'unprotected') {
        connStatus = ConnectionStatus.unprotected;
      } else if (config['status'] == 'auth_error') {
        connStatus = ConnectionStatus.unauthorized;
      }

      final (x, y) = _gridPosition(idx);
      idx++;
      return ProjectorNode(
        id: '${DateTime.now().microsecondsSinceEpoch}_${rand.nextInt(100000)}_$idx',
        connectionGeneration: _nextConnectionGeneration++,
        name: config['name'] ?? 'Projector ${state.length + idx}',
        ipAddress: config['ip'] as String,
        brand: _projectorBrandFromConfig(config['brand']),
        port: config['port'] ?? 1024,
        login: config['login'] ?? '',
        password: config['password'] ?? '',
        x: x,
        y: y,
        connectionStatus: connStatus,
      );
    }).toList();

    if (newNodes.isEmpty) return;
    _saveSnapshot();
    state = [...state, ...newNodes];
    _notifyStateChanged();

    // Trigger an asynchronous ping for any newly added offline nodes
    for (var node in newNodes) {
      if (node.connectionStatus != ConnectionStatus.unauthorized) {
        _pollSingleProjector(node);
      }
    }
  }

  Future<void> sendCommandToSelected(String cmd) {
    final selected = ref.read(selectionProvider);
    return _dispatchToNodes(state.where((n) => selected.contains(n.id)), cmd);
  }

  Future<void> sendCommandToConfirmedNodes(
    List<ProjectorNode> confirmed,
    String command,
  ) async {
    // A selection change while the dialog is open must not add new recipients.
    await _dispatchToNodes(confirmed.map(_currentEndpoint).nonNulls, command);
  }

  Future<bool> movePanasonicLens(List<ProjectorNode> nodes, String command) {
    final selected = ref.read(selectionProvider);
    return _dispatchToNodes(
      nodes
          .map(_currentEndpoint)
          .nonNulls
          .where(
            (node) =>
                node.brand == ProjectorBrand.panasonic &&
                selected.contains(node.id),
          ),
      command,
    );
  }

  PanasonicProtocolService panasonicControls(ProjectorNode node) =>
      (_driverRegistry.forNode(node) as PanasonicDriver).controls;

  Future<String?> readPanasonicSetting(
    ProjectorNode target,
    String query,
  ) async {
    final node = _currentEndpoint(target);
    if (node == null ||
        node.brand != ProjectorBrand.panasonic ||
        (node.connectionStatus != ConnectionStatus.connected &&
            node.connectionStatus != ConnectionStatus.unprotected)) {
      return null;
    }
    final session = _sessionId;
    final reply = await _untilSwitch(
      _driverRegistry.forNode(node).queryLegacyCommand(node, query),
      null,
    );
    if (!_active(session)) return null;
    return _currentEndpoint(node) == null ? null : reply?.trim();
  }

  Future<PanasonicInputs?> readPanasonicInputs(ProjectorNode target) async {
    final node = _currentEndpoint(target);
    if (node == null || node.brand != ProjectorBrand.panasonic) return null;
    return _untilSwitch(
      (_driverRegistry.forNode(node) as PanasonicDriver).readInputs(node),
      null,
    );
  }

  Future<({bool accepted, String? current})> selectPanasonicInput(
    ProjectorNode target,
    int protocolClass,
    PanasonicInput input,
  ) async {
    final node = _currentEndpoint(target);
    if (node == null ||
        node.brand != ProjectorBrand.panasonic ||
        (node.connectionStatus != ConnectionStatus.connected &&
            node.connectionStatus != ConnectionStatus.unprotected)) {
      return (accepted: false, current: null);
    }

    final session = _sessionId;
    final result = await _untilSwitch(
      (_driverRegistry.forNode(node) as PanasonicDriver).selectInput(
        node,
        protocolClass,
        input.id,
      ),
      (accepted: false, current: null),
    );
    if (!_active(session)) return (accepted: false, current: null);
    final current = _currentEndpoint(node);
    if (current == null) return (accepted: false, current: null);
    _logEvent(
      LogEvent(
        severity: result.accepted ? LogSeverity.info : LogSeverity.error,
        type: LogEventType.command,
        message: result.accepted
            ? 'Sent: Input ${input.name}'
            : 'Failed: Input ${input.name}',
        projectorIp: current.ipAddress,
        projectorName: current.name,
      ),
    );
    if (input.named && result.current == input.id) {
      state = [
        for (final n in state)
          if (n.id == current.id) n.copyWith(input: input.name) else n,
      ];
      _notifyStateChanged();
    }
    return result;
  }

  Future<Map<String, dynamic>> readChristieKeystone(
    ProjectorNode node,
    String code,
  ) => (_driverRegistry.forNode(node) as ChristieDriver).readKeystone(
    node,
    code,
  );

  Future<bool> setChristieKeystone(
    ProjectorNode node,
    String code,
    Map<String, int> values,
  ) async {
    final target = state
        .where(
          (item) =>
              item.id == node.id &&
              item.ipAddress == node.ipAddress &&
              item.port == node.port &&
              item.brand == ProjectorBrand.christie,
        )
        .firstOrNull;
    if (target == null) return false;
    return (_driverRegistry.forNode(target) as ChristieDriver).setKeystone(
      target,
      code,
      values,
    );
  }

  Future<Map<String, dynamic>> readChristieMenu(
    ProjectorNode node,
    String code,
  ) => (_driverRegistry.forNode(node) as ChristieDriver).readMenu(node, code);

  Future<Map<String, dynamic>> readChristieControl(
    ProjectorNode node,
    String code,
  ) =>
      (_driverRegistry.forNode(node) as ChristieDriver).readControl(node, code);

  ProjectorNode _currentWarpTarget(ProjectorNode node) {
    final target = state
        .where(
          (item) =>
              item.id == node.id &&
              item.brand == ProjectorBrand.christie &&
              item.ipAddress == node.ipAddress &&
              item.port == node.port,
        )
        .firstOrNull;
    if (target == null) throw StateError('The selected projector has changed.');
    return target;
  }

  Future<List<int>> freeChristieWarpSlots(
    ProjectorNode node, {
    bool live = false,
  }) {
    final target = _currentWarpTarget(node);
    return (_driverRegistry.forNode(target) as ChristieDriver).freeWarpSlots(
      target,
      live: live,
    );
  }

  Future<void> applyChristieWarpMap(
    ProjectorNode node,
    ChristieWarpMap map,
    int slot,
    String name, {
    bool live = false,
  }) async {
    final target = _currentWarpTarget(node);
    final session = _sessionId;
    await (_driverRegistry.forNode(target) as ChristieDriver).applyWarpMap(
      target,
      map,
      slot,
      name,
      live: live,
    );
    if (!_active(session)) return;
    if (live) return;
    _logEvent(
      LogEvent(
        severity: LogSeverity.success,
        type: LogEventType.command,
        message: 'Applied Warp $name to slot $slot',
        projectorIp: target.ipAddress,
        projectorName: target.name,
      ),
    );
  }

  Future<bool> setChristieControl(
    ProjectorNode node,
    String code,
    Object? value,
  ) async {
    final current = _currentEndpoint(node);
    if (current == null || current.brand != ProjectorBrand.christie) {
      return false;
    }
    final session = _sessionId;
    final success = await _untilSwitch(
      (_driverRegistry.forNode(current) as ChristieDriver).setControl(
        current,
        code,
        value,
      ),
      false,
    );
    if (!_active(session) || _currentEndpoint(node) == null) return false;
    _logEvent(
      LogEvent(
        severity: success ? LogSeverity.info : LogSeverity.error,
        type: LogEventType.command,
        message:
            '${success ? 'Accepted' : 'Failed'}: Christie $code${value == null ? '' : ' = $value'}',
        projectorIp: current.ipAddress,
        projectorName: current.name,
      ),
    );
    return success;
  }

  /// Runs the guarded Panasonic reset/English/QUAD/four-lamp workflow for the
  /// currently selected projectors. The service password is never persisted.
  Future<void> igniteSelected({String servicePassword = ''}) async {
    final selected = ref.read(selectionProvider);
    final session = _sessionId;
    final targets = state.where((n) => selected.contains(n.id)).toList();
    for (final target in targets) {
      final node = _currentEndpoint(target);
      if (node == null) continue;
      final driver = _driverRegistry.forNode(node);
      if (node.isPanasonicLaser || driver is! FourLampCapableDriver) {
        _logEvent(
          LogEvent(
            severity: LogSeverity.warning,
            type: LogEventType.command,
            message: 'Four-lamp startup is not supported for ${node.name}',
            projectorIp: node.ipAddress,
            projectorName: node.name,
          ),
        );
        continue;
      }
      final fourLampDriver = driver as FourLampCapableDriver;
      _logEvent(
        LogEvent(
          severity: LogSeverity.info,
          type: LogEventType.command,
          message: 'Starting four-lamp startup workflow',
          projectorIp: node.ipAddress,
          projectorName: node.name,
        ),
      );
      try {
        await _untilSwitch<void>(
          fourLampDriver.igniteAllLamps(
            node,
            servicePassword: servicePassword,
            onProgress: (message) {
              if (!_active(session) || _currentEndpoint(node) == null) return;
              _logEvent(
                LogEvent(
                  severity: LogSeverity.info,
                  type: LogEventType.command,
                  message: message,
                  projectorIp: node.ipAddress,
                  projectorName: node.name,
                ),
              );
            },
          ),
          null,
        );
        if (!_active(session)) return;
        if (_currentEndpoint(node) == null) continue;
        _logEvent(
          LogEvent(
            severity: LogSeverity.success,
            type: LogEventType.command,
            message: 'Four-lamp startup complete (4/4)',
            projectorIp: node.ipAddress,
            projectorName: node.name,
          ),
        );
        await _pollSingleProjector(node);
        if (!_active(session)) return;
      } catch (error) {
        if (!_active(session)) return;
        if (_currentEndpoint(node) == null) continue;
        _logEvent(
          LogEvent(
            severity: LogSeverity.error,
            type: LogEventType.command,
            message: 'Four-lamp startup failed: $error',
            projectorIp: node.ipAddress,
            projectorName: node.name,
          ),
        );
      }
    }
  }

  // Caps how many TCP connections _dispatchToNodes and _pollAllProjectors
  // open at once. Firing every node in one Future.wait would open one socket
  // per target with no ceiling — fine for a handful of projectors, but large
  // installs (100+) could push the controlling machine's open-file-descriptor
  // limit. Batches keep both operations effectively simultaneous while
  // bounding peak socket usage, the same way scanNetwork bounds concurrent
  // scan probes.
  static const _networkBatchSize = 100;

  /// Sends [cmd] to every reachable node in [nodes] concurrently in batches
  /// of [_networkBatchSize], rather than awaiting each one's TCP round-trip
  /// in sequence.
  Future<bool> _dispatchToNodes(
    Iterable<ProjectorNode> nodes,
    String cmd,
  ) async {
    final session = _sessionId;
    final requested = nodes.toList();
    if (requested.map((n) => n.brand).toSet().length > 1 &&
        projectorCommandFromLegacy(cmd) == null) {
      _logEvent(
        LogEvent(
          severity: LogSeverity.warning,
          type: LogEventType.command,
          message: 'Select one brand for manufacturer-specific commands',
        ),
      );
      return false;
    }
    final targets = requested
        .where(
          (n) =>
              n.connectionStatus == ConnectionStatus.connected ||
              n.connectionStatus == ConnectionStatus.unprotected,
        )
        .toList();

    var succeeded = targets.isNotEmpty;
    for (var start = 0; start < targets.length; start += _networkBatchSize) {
      final batch = targets.sublist(
        start,
        (start + _networkBatchSize).clamp(0, targets.length),
      );
      final results = await _untilSwitch(
        Future.wait(
          batch.map((target) async {
            final node = _currentEndpoint(target);
            if (node == null) return false;
            final driver = _driverRegistry.forNode(node);
            final commonCommand = projectorCommandFromLegacy(cmd);
            final success = commonCommand != null
                ? await driver.sendCommand(node, commonCommand)
                : await driver.sendLegacyCommand(node, cmd);
            if (!_active(session) || _currentEndpoint(node) == null) {
              return false;
            }
            _logEvent(
              LogEvent(
                severity: success ? LogSeverity.info : LogSeverity.error,
                type: LogEventType.command,
                message: success
                    ? 'Sent: ${commandLabel(cmd)}'
                    : 'Failed: ${commandLabel(cmd)}',
                projectorIp: node.ipAddress,
                projectorName: node.name,
              ),
            );
            if (success) {
              _applyOptimisticUpdate(node, cmd);
            }
            return success;
          }),
        ),
        const <bool>[],
      );
      if (!_active(session)) return false;
      succeeded = succeeded && results.every((success) => success);
    }
    return succeeded;
  }

  // Helper to fetch a single specific telemetry string without hitting the entire sequence
  Future<void> _pollSpecificTelemetry(
    ProjectorNode initialNode,
    String command,
  ) async {
    final node = _currentEndpoint(initialNode);
    if (node == null) return;
    final session = _sessionId;
    final response = await _driverRegistry
        .forNode(node)
        .queryLegacyCommand(node, command);

    if (!_active(session) || _currentEndpoint(node) == null) return;
    if (command != 'QSH' || (response != '0' && response != '1')) return;
    final shutter = response == '1' ? ShutterStatus.closed : ShutterStatus.open;
    state = [
      for (final n in state)
        if (n.id == node.id) n.copyWith(shutterStatus: shutter) else n,
    ];
  }

  Future<void> sendCommandToGroup(String groupId, String cmd) =>
      _dispatchToNodes(state.where((n) => n.groupId == groupId), cmd);

  Future<void> sendCommandToAll(String cmd) => _dispatchToNodes(state, cmd);

  void _applyOptimisticUpdate(ProjectorNode node, String cmd) {
    // Christie reports warming/cooling asynchronously; don't label a newly
    // accepted power request as a completed transition.
    if (node.brand == ProjectorBrand.christie) {
      for (final seconds
          in (cmd == 'PON' || cmd == 'POF')
              ? [1, 3, 8, 15, 30, 60, 120, 180, 240]
              : [1]) {
        late Timer timer;
        timer = Timer(Duration(seconds: seconds), () {
          _optimisticTimers.remove(timer);
          final current = _currentEndpoint(node);
          if (current != null) unawaited(_pollSingleProjector(current));
        });
        _optimisticTimers[timer] = node.connectionGeneration;
      }
      return;
    }
    if (cmd == 'PON' || cmd == 'POF') {
      unawaited(_pollPanasonicHealth(node));
      late Timer t;
      t = Timer(Duration(seconds: cmd == 'PON' ? 8 : 5), () {
        _optimisticTimers.remove(t);
        _pollSpecificTelemetry(node, 'QSH');
      });
      _optimisticTimers[t] = node.connectionGeneration;
    } else if (cmd == 'OSH:0') {
      state = state
          .map(
            (n) => _sameConnection(n, node)
                ? n.copyWith(shutterStatus: ShutterStatus.open)
                : n,
          )
          .toList();
      _notifyStateChanged();
    } else if (cmd == 'OSH:1') {
      state = state
          .map(
            (n) => _sameConnection(n, node)
                ? n.copyWith(shutterStatus: ShutterStatus.closed)
                : n,
          )
          .toList();
      _notifyStateChanged();
    }
  }

  static const double _workspaceWidth = 3000.0;
  static const double _workspaceHeight = 3000.0;

  static double _clampX(double x) =>
      x.clamp(0.0, _workspaceWidth - projectorCardWidth);
  static double _clampY(double y) =>
      y.clamp(0.0, _workspaceHeight - projectorCardHeight);

  void setNodePositionsFromDrag(
    String id,
    Offset totalDelta,
    Map<String, Offset> startPositions,
  ) {
    final targetNode = state.where((n) => n.id == id).firstOrNull;
    if (targetNode == null) return;
    final selected = ref.read(selectionProvider);
    if (selected.contains(id)) {
      _previewMove(
        state.map((node) {
          final start = startPositions[node.id];
          if (selected.contains(node.id) && start != null) {
            return node.copyWith(
              x: _clampX(start.dx + totalDelta.dx),
              y: _clampY(start.dy + totalDelta.dy),
            );
          }
          return node;
        }).toList(),
      );
    } else {
      final start = startPositions[id];
      if (start == null) return;
      _previewMove(
        state.map((node) {
          if (node.id == id) {
            return node.copyWith(
              x: _clampX(start.dx + totalDelta.dx),
              y: _clampY(start.dy + totalDelta.dy),
            );
          }
          return node;
        }).toList(),
      );
    }
  }

  Future<ChristieSettingsResult> applyChristieSettings(
    ProjectorNode target, {
    ChristieNetworkSettings? network,
  }) async {
    final current = _currentEndpoint(target);
    if (current == null ||
        current.brand != ProjectorBrand.christie ||
        (network != null &&
            (network.error != null ||
                state.any(
                  (n) => n.id != current.id && n.ipAddress == network.ip,
                )))) {
      return ChristieSettingsResult.rejected;
    }
    final driver = _driverRegistry.forNode(current) as ChristieDriver;
    final session = _sessionId;
    final result = await _untilSwitch(
      network == null
          ? driver.factoryReset(current)
          : driver.changeNetwork(current, network),
      ChristieSettingsResult.rejected,
    );
    if (!_active(session)) return ChristieSettingsResult.rejected;
    _logEvent(
      LogEvent(
        severity: result == ChristieSettingsResult.accepted
            ? LogSeverity.info
            : LogSeverity.warning,
        type: LogEventType.command,
        message:
            '${network == null ? 'Factory reset' : 'Change IP to ${network.ip}'}: ${result.name}',
        projectorIp: current.ipAddress,
        projectorName: current.name,
      ),
    );
    // A network change can close the connection before its reply arrives.
    // Follow the requested address without replaying the device command.
    if (result != ChristieSettingsResult.rejected &&
        network != null &&
        _currentEndpoint(current) != null) {
      updateNode(
        current.id,
        network.ip,
        current.port,
        current.login,
        current.password,
        current.brand,
      );
    }
    return result;
  }

  void updateNode(
    String id,
    String ip,
    int port,
    String login,
    String password,
    ProjectorBrand brand,
  ) {
    final old = state.where((n) => n.id == id).firstOrNull;
    if (old == null) return;
    final changed = old.copyWith(
      ipAddress: ip,
      brand: brand,
      port: port,
      login: login,
      password: password,
    );
    if (_sameEndpoint(old, changed)) return;
    final target = _newConnection(_stripTransient([changed]).single);
    _saveSnapshot();
    state = [for (final node in state) node.id == id ? target : node];
    _prunePollingState();
    _resetEndpoint(target);
    _notifyStateChanged();
  }

  void _resetEndpoint(ProjectorNode node) {
    _healthDue.remove(node.id);
    _missedHealthReads.remove(node.id);
    _lastSignals.remove(node.id);
    unawaited(_pollSingleProjector(node));
  }

  static ProjectorBrand _projectorBrandFromConfig(Object? value) {
    if (value is ProjectorBrand) return value;
    return ProjectorBrand.values.firstWhere(
      (brand) => brand.name == value,
      orElse: () => ProjectorBrand.panasonic,
    );
  }

  void deleteSelected() {
    final selected = ref.read(selectionProvider);
    if (!state.any((n) => selected.contains(n.id))) return;
    _saveSnapshot();
    state = state.where((node) => !selected.contains(node.id)).toList();
    _prunePollingState();
    ref.read(selectionProvider.notifier).clear();
    _notifyStateChanged();
  }

  void deleteNode(String id) {
    if (!state.any((n) => n.id == id)) return;
    _saveSnapshot();
    state = state.where((node) => node.id != id).toList();
    _prunePollingState();
    ref.read(selectionProvider.notifier).removeIds([id]);
    _notifyStateChanged();
  }

  void _prunePollingState() {
    final live = state.map((n) => n.connectionGeneration).toSet();
    _optimisticTimers.removeWhere((timer, generation) {
      if (live.contains(generation)) return false;
      timer.cancel();
      return true;
    });
    _fullQueue.removeWhere((node) => !live.contains(node.connectionGeneration));
    // Release callers now. A running read still owns its concurrency slot
    // until its own finally block runs, but cannot finish a replacement poll.
    _fullPolls.removeWhere((generation, done) {
      if (live.contains(generation)) return false;
      done.complete();
      return true;
    });
    _healthPolls.removeWhere((generation, _) => !live.contains(generation));

    final remaining = state.map((node) => node.id).toSet();
    _healthDue.removeWhere((id, _) => !remaining.contains(id));
    _missedHealthReads.removeWhere((id, _) => !remaining.contains(id));
    _driverRegistry.retainNodes(state);
    _lastSignals.removeWhere((id, _) => !remaining.contains(id));
  }

  void snapNodeToGrid(String id) {
    double snap(double val) => (val / 20).round() * 20.0;
    final targetNode = state.where((n) => n.id == id).firstOrNull;
    if (targetNode == null) return;
    final selected = ref.read(selectionProvider);
    if (selected.contains(id)) {
      _previewMove(
        state.map((node) {
          if (selected.contains(node.id)) {
            return node.copyWith(
              x: _clampX(snap(node.x)),
              y: _clampY(snap(node.y)),
            );
          }
          return node;
        }).toList(),
      );
    } else {
      _previewMove(
        state.map((node) {
          if (node.id == id) {
            return node.copyWith(
              x: _clampX(snap(node.x)),
              y: _clampY(snap(node.y)),
            );
          }
          return node;
        }).toList(),
      );
    }
  }

  void selectNodeOnDown(String id, {bool multiSelect = false}) {
    final targetNode = state.where((n) => n.id == id).firstOrNull;
    if (targetNode == null) return;
    final selectionNotifier = ref.read(selectionProvider.notifier);
    if (multiSelect) {
      selectionNotifier.toggle(id);
    } else {
      // If not selected, select it and deselect others
      // If already selected, do nothing on mouse down to allow dragging multiple
      if (!ref.read(selectionProvider).contains(id)) {
        selectionNotifier.selectOnly(id);
      }
    }
  }

  void selectNodeOnTap(String id, {bool multiSelect = false}) {
    if (!multiSelect) {
      // On mouse up without drag, if no modifier key is pressed, ensure only this node is selected
      ref.read(selectionProvider.notifier).selectOnly(id);
    }
  }

  void deselectAll() {
    ref.read(selectionProvider.notifier).clear();
  }

  void selectAll() {
    ref.read(selectionProvider.notifier).set(state.map((n) => n.id).toSet());
  }

  void selectNodesInGroup(String groupId) {
    final ids = state
        .where((n) => n.groupId == groupId)
        .map((n) => n.id)
        .toSet();
    ref.read(selectionProvider.notifier).set(ids);
  }

  Set<String> _preDragSelection = {};

  void startMarqueeSelection({bool append = false}) {
    if (append) {
      _preDragSelection = Set<String>.of(ref.read(selectionProvider));
    } else {
      _preDragSelection = {};
      ref.read(selectionProvider.notifier).clear();
    }
  }

  void endMarqueeSelection() {
    _preDragSelection.clear();
  }

  void selectNodesInRect(Rect selectionRect, {bool append = false}) {
    final next = <String>{};
    for (final node in state) {
      // Fixed size for cards for intersection logic (120x100 based on 6x5 grid cells)
      final nodeRect = Rect.fromLTWH(
        node.x,
        node.y,
        projectorCardWidth,
        projectorCardHeight,
      );
      final isOverlapping = selectionRect.overlaps(nodeRect);

      if (append) {
        final wasSelected = _preDragSelection.contains(node.id);
        // If appending (Ctrl/Cmd pressed): toggle the state of overlapping items
        if (isOverlapping ? !wasSelected : wasSelected) {
          next.add(node.id);
        }
      } else {
        // Normal selection: only overlapping items are selected
        if (isOverlapping) next.add(node.id);
      }
    }
    ref.read(selectionProvider.notifier).set(next);
  }
}

class _WorkspaceSnapshot {
  final List<ProjectorNode> nodes;
  final List<ProjectorGroup> groups;

  final int revision;
  const _WorkspaceSnapshot({
    required this.revision,
    required this.nodes,
    required this.groups,
  });
}

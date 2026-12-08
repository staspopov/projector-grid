import '../../../../core/services/panasonic_protocol_service.dart';
import '../../../../core/services/panasonic_inputs.dart';
import '../../../../core/services/projector_probe_result.dart';
import '../../domain/projector_command.dart';
import '../../domain/projector_node.dart';
import '../../domain/projector_telemetry.dart';
import 'projector_driver.dart';

class PanasonicDriver implements ProjectorDriver, FourLampCapableDriver {
  PanasonicDriver({PanasonicProtocolService? service})
    : _service = service ?? PanasonicProtocolService();

  final PanasonicProtocolService _service;

  @override
  ProjectorBrand get brand => ProjectorBrand.panasonic;

  @override
  Future<ProbeResult> probe(ProjectorNode node) {
    return _service.probeProjector(
      node.ipAddress,
      node.port,
      node.login,
      node.password,
    );
  }

  @override
  Future<ProjectorTelemetry?> poll(ProjectorNode node) async {
    final telemetry = await _service.pollProjectorTelemetry(
      node.ipAddress,
      node.port,
      node.login,
      node.password,
    );
    if (telemetry == null) return null;
    return _normalizeTelemetry(telemetry);
  }

  Future<({PowerStatus? power, String errors, String input, String signal})>
  pollHealth(ProjectorNode node) async {
    final (power, errors) = await (
      queryLegacyCommand(node, 'QPW'),
      _service.queryPjlinkErrors(node.ipAddress, node.password),
    ).wait;
    final status = _parsePower(power);
    if (status != PowerStatus.on) {
      return (
        power: status,
        errors: errors,
        input: '-',
        signal: 'SIGNAL UNKNOWN',
      );
    }
    final input = await queryLegacyCommand(node, 'QIN');
    final signal = await _service.querySignal(
      node.ipAddress,
      node.port,
      node.login,
      node.password,
    );
    return (
      power: status,
      errors: errors,
      input: _normalizeInput(input),
      signal: _normalizeSignal(signal),
    );
  }

  PowerStatus? _parsePower(Object? value) => switch (value) {
    '000' => PowerStatus.standby,
    '001' => PowerStatus.on,
    _ => null,
  };

  Future<PanasonicInputs?> readInputs(ProjectorNode node) =>
      _service.queryInputs(node.ipAddress, node.password);

  Future<({bool accepted, String? current})> selectInput(
    ProjectorNode node,
    int protocolClass,
    String id,
  ) async {
    final accepted = await _service.selectInput(
      node.ipAddress,
      node.password,
      protocolClass,
      id,
    );
    if (!accepted) return (accepted: false, current: null);
    final current = await _service.readInput(
      node.ipAddress,
      node.password,
      protocolClass,
    );
    return (accepted: true, current: current);
  }

  @override
  Future<bool> sendCommand(ProjectorNode node, ProjectorCommand command) {
    return sendLegacyCommand(node, panasonicCommandFor(command));
  }

  @override
  Future<bool> sendLegacyCommand(ProjectorNode node, String command) {
    return _service.sendCommand(
      node.ipAddress,
      node.port,
      node.login,
      node.password,
      command,
    );
  }

  @override
  Future<String?> queryLegacyCommand(ProjectorNode node, String command) {
    return _service.sendRawCommand(
      node.ipAddress,
      node.port,
      node.login,
      node.password,
      command,
    );
  }

  @override
  Future<void> igniteAllLamps(
    ProjectorNode node, {
    required String servicePassword,
    void Function(String message)? onProgress,
  }) {
    return _service.igniteAllLamps(
      node.ipAddress,
      node.port,
      node.login,
      node.password,
      servicePassword: servicePassword,
      onProgress: onProgress,
    );
  }

  String _normalizeInput(String? input) => switch (input) {
    'HD1' => 'HDMI 1',
    'HD2' => 'HDMI 2',
    'SD1' => 'SDI 1',
    'SD2' => 'SDI 2',
    'DL1' => 'DIGITAL LINK',
    'DVI' => 'DVI-D',
    'DP1' => 'DISPLAY PORT',
    null || '' || 'Timeout' => '-',
    _ when input.startsWith('ER') => '-',
    _ => input,
  };

  String _normalizeSignal(String? raw) {
    final signal = (raw ?? '')
        .trim()
        .replaceFirst(RegExp(r'^NSGS1='), '')
        .trim();
    final status = signal.toUpperCase();
    if (status == 'ER401' || status == 'NO SIGNAL') return 'NO SIGNAL';
    if (status.isEmpty || status == 'TIMEOUT' || status.startsWith('ER')) {
      return 'SIGNAL UNKNOWN';
    }
    return signal;
  }

  ProjectorTelemetry _normalizeTelemetry(Map<String, dynamic> telemetry) {
    final runtimeRaw = ((telemetry['runtime'] as String?) ?? '')
        .replaceAll('RTMS1=', '')
        .trim();
    final runtime = runtimeRaw.isEmpty || runtimeRaw == 'ER401'
        ? '-'
        : '${runtimeRaw}H';

    String temperature(Object? raw) {
      if (raw is! String) return '-';
      final match = RegExp(r'^([+-]?\d+)/[+-]?\d+$').firstMatch(raw.trim());
      final degrees = int.tryParse(match?.group(1) ?? '');
      return degrees == null ? '-' : '$degrees°C';
    }

    final intake = temperature(telemetry['intakeTemp']);
    final exhaust = temperature(telemetry['exhaustTemp']);

    final voltageRaw = ((telemetry['acVoltage'] as String?) ?? '')
        .replaceAll('VMOI2=', '')
        .trim();
    var voltage = '-';
    if (voltageRaw != 'ER401' && voltageRaw.length > 3) {
      voltage = '${voltageRaw.substring(3)}V';
    } else if (voltageRaw.length == 3) {
      voltage = '${voltageRaw}V';
    }

    final errorsRaw = ((telemetry['errors'] as String?) ?? '')
        .replaceAll('ERRS2=', '')
        .trim();
    final errors = errorsRaw.isEmpty ? 'N/A' : errorsRaw;

    return ProjectorTelemetry(
      modelName: telemetry['modelName'] as String?,
      serialNumber: (telemetry['serialNumber'] as String?) ?? '-',
      powerStatus: _parsePower(telemetry['power']) ?? PowerStatus.unknown,
      shutterStatus: telemetry['shutter'] == '1'
          ? ShutterStatus.closed
          : ShutterStatus.open,
      input: _normalizeInput(telemetry['input'] as String?),
      signal: _normalizeSignal(telemetry['signal'] as String?),
      runtime: runtime,
      intakeTemp: intake,
      exhaustTemp: exhaust,
      acVoltage: voltage,
      errors: errors,
      activeLamps: (telemetry['activeLamps'] as int?) ?? -1,
    );
  }
}

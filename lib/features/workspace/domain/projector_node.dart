import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../core/services/panasonic_model.dart';

part 'projector_node.freezed.dart';

const projectorCardWidth = 120.0;
const projectorCardHeight = 118.0;

enum PowerStatus { on, standby, warmingUp, coolingDown, unknown }

extension PowerStatusLabel on PowerStatus {
  String get label => switch (this) {
    PowerStatus.on => 'ON',
    PowerStatus.standby => 'STANDBY',
    PowerStatus.warmingUp => 'WARMING UP',
    PowerStatus.coolingDown => 'COOLING DOWN',
    PowerStatus.unknown => 'UNKNOWN',
  };
}

enum ShutterStatus { open, closed }

enum ConnectionStatus {
  connected,
  offline,
  unauthorized,
  unprotected,
  reconnecting,
}

enum ProjectorBrand { panasonic, christie }

extension ProjectorLightSource on ProjectorNode {
  String get effectiveModel => modelName ?? name;

  bool get isRz21k =>
      brand == ProjectorBrand.panasonic && isPanasonicRz21k(effectiveModel);
  bool get isPanasonicLaser =>
      brand == ProjectorBrand.panasonic &&
      isPanasonicLaserModel(effectiveModel);
}

@freezed
abstract class ProjectorNode with _$ProjectorNode {
  const factory ProjectorNode({
    required String id,
    required String name,
    String? modelName,

    /// Runtime identity of this connection. Zero in configuration snapshots.
    @Default(0) int connectionGeneration,
    required String ipAddress,
    @Default(ProjectorBrand.panasonic) ProjectorBrand brand,
    @Default(1024) int port,
    @Default('admin1') String login,
    @Default('panasonic') String password,
    required double x,
    required double y,
    @Default(PowerStatus.standby) PowerStatus powerStatus,
    @Default(ShutterStatus.closed) ShutterStatus shutterStatus,
    @Default(ConnectionStatus.offline) ConnectionStatus connectionStatus,
    @Default('-') String serialNumber,
    @Default('-') String runtime,
    @Default('-') String intakeTemp,
    @Default('-') String exhaustTemp,
    @Default('-') String acVoltage,
    @Default('-') String errors,
    @Default('-') String input,
    @Default('-') String signal,
    String? lensThrowRatio,

    /// Number of currently operating lamps; -1 means telemetry is unknown.
    @Default(-1) int activeLamps,
    String? groupId,
  }) = _ProjectorNode;
}

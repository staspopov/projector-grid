import 'dart:io';

import 'release_channel.dart';

String windowsConfigDirectory(String appData, {required bool beta}) =>
    '$appData\\${beta ? 'ProjectorGridBeta' : 'ProjectorGrid'}';

String macConfigDirectory(String home, {required bool beta}) =>
    '$home/Library/Application Support/${beta ? 'ProjectorGridBeta' : 'ProjectorGrid'}';

void ensureBetaConfigDirectory(String appData) {
  if (appData.isEmpty) throw StateError('APPDATA is missing');
  Directory(windowsConfigDirectory(appData, beta: true))
      .createSync(recursive: true);
}

/// Returns the full path to [filename] inside the app's per-platform config
/// directory (Beta uses ProjectorGridBeta on Windows and macOS).
/// Stable uses `%APPDATA%\ProjectorGrid\` on Windows, `~/Library/Application
/// Support/ProjectorGrid/` on macOS, `~/.config/ProjectorGrid/` elsewhere.
String appConfigFilePath(String filename) {
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'] ?? '';
    return '${windowsConfigDirectory(appData, beta: isBeta)}\\$filename';
  } else if (Platform.isMacOS) {
    final home = Platform.environment['HOME'] ?? '';
    return '${macConfigDirectory(home, beta: isBeta)}/$filename';
  } else {
    final home = Platform.environment['HOME'] ?? '';
    return '$home/.config/ProjectorGrid/$filename';
  }
}

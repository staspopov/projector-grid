import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/app_config_dir.dart';
import 'package:projector_grid/core/services/release_channel.dart';
import 'package:projector_grid/core/services/windows_updates.dart';

void main() {
  test('Windows channels use distinct settings and recent project paths', () {
    expect(
      windowsConfigDirectory('root', beta: false),
      r'root\ProjectorControl',
    );
    expect(
      windowsConfigDirectory('root', beta: true),
      r'root\ProjectorControlBeta',
    );
    if (!Platform.isWindows) return;
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() => root.deleteSync(recursive: true));
    final legacy = [
      for (final name in ['ProjectorGrid', 'ProjectorGridBeta'])
        File('${root.path}\\$name\\app_settings.json')
          ..createSync(recursive: true),
    ];
    for (final file in legacy) {
      file.writeAsStringSync('{"openProjectOnStartup":true}');
    }
    ensureBetaConfigDirectory(root.path);
    expect(
      File('${root.path}\\ProjectorControlBeta\\app_settings.json')
          .existsSync(),
      isFalse,
    );
    final prefs = File('${root.path}\\ProjectorControlBeta\\window_prefs.json');
    prefs.writeAsStringSync('saved');
    ensureBetaConfigDirectory(root.path);
    expect(prefs.readAsStringSync(), 'saved');
    for (final file in legacy) {
      expect(file.readAsStringSync(), '{"openProjectOnStartup":true}');
    }
    expect(Directory('${root.path}\\ProjectorControl').existsSync(), isFalse);
    for (final name in [
      'recent.json',
      'window_prefs.json',
      'app_settings.json',
    ]) {
      final folder = isBeta ? 'ProjectorControlBeta' : 'ProjectorControl';
      expect(
        appConfigFilePath(name),
        '${Platform.environment['APPDATA']}\\$folder\\$name',
      );
    }
  });

  test('macOS isolates settings, geometry and recent projects', () {
    const base = 'home/Library/Application Support/ProjectorControl';
    expect(macConfigDirectory('home', beta: false), base);
    expect(macConfigDirectory('home', beta: true), '${base}Beta');
    if (!Platform.isMacOS) return;
    final folder = isBeta ? 'ProjectorControlBeta' : 'ProjectorControl';
    for (final name in [
      'recent.json',
      'window_prefs.json',
      'app_settings.json',
    ]) {
      expect(
        appConfigFilePath(name),
        '${Platform.environment['HOME']}/Library/Application Support/$folder/$name',
      );
    }
  });

  test('Beta shows version and never offers Stable updates', () {
    expect(const WindowsUpdates('owner/releases').enabled, !isBeta);
    const version = String.fromEnvironment('FLUTTER_BUILD_NAME');
    expect(
      appTitle,
      isBeta
          ? 'Projector Control Beta $betaVersion'
          : version.isEmpty
          ? 'Projector Control'
          : 'Projector Control $version',
    );
  });
}

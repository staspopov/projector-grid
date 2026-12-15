import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/app_config_dir.dart';
import 'package:projector_grid/core/services/release_channel.dart';
import 'package:projector_grid/core/services/windows_updates.dart';

void main() {
  test('Windows channels use distinct settings and recent project paths', () {
    expect(windowsConfigDirectory('root', beta: false), r'root\ProjectorGrid');
    expect(
      windowsConfigDirectory('root', beta: true),
      r'root\ProjectorGridBeta',
    );
    if (!Platform.isWindows) return;
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() => root.deleteSync(recursive: true));
    ensureBetaConfigDirectory(root.path);
    final prefs = File('${root.path}\\ProjectorGridBeta\\window_prefs.json');
    prefs.writeAsStringSync('saved');
    ensureBetaConfigDirectory(root.path);
    expect(prefs.readAsStringSync(), 'saved');
    expect(Directory('${root.path}\\ProjectorGrid').existsSync(), isFalse);
    for (final name in [
      'recent.json',
      'window_prefs.json',
      'app_settings.json',
    ]) {
      final folder = isBeta ? 'ProjectorGridBeta' : 'ProjectorGrid';
      expect(
        appConfigFilePath(name),
        '${Platform.environment['APPDATA']}\\$folder\\$name',
      );
    }
  });

  test('Beta shows version and never offers Stable updates', () {
    expect(const WindowsUpdates('owner/releases').enabled, !isBeta);
    expect(
      appTitle,
      isBeta ? 'Projector Grid Beta $betaVersion' : 'Projector Grid',
    );
  });
}

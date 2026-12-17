// Run by CMake and the Xcode embed phase before signing.
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final env = Platform.environment;
  // Xcode exports build settings. CMake passes the same inputs as arguments.
  final mac = args.isEmpty;
  final defines = mac ? env['DART_DEFINES'] ?? '' : args[0];
  const key = 'PROJECTOR_GRID_BETA=';
  final values = defines
      .split(',')
      .map((item) => utf8.decode(base64.decode(item)))
      .where((item) => item.startsWith(key));
  final beta = values.isEmpty ? '' : values.single.substring(key.length);
  final version = mac ? env['FLUTTER_BUILD_NAME'] : args[1];
  final number = mac ? env['FLUTTER_BUILD_NUMBER'] : args[2];
  if (beta.isNotEmpty &&
      (!RegExp(r'^\d+\.\d+\.\d+-beta\.[1-9]\d*$').hasMatch(beta) ||
          beta != '$version-beta.$number')) {
    throw StateError('PROJECTOR_GRID_BETA must match $version-beta.$number');
  }

  if (mac) {
    final expected = <String, String>{
      'PRODUCT_NAME': beta.isEmpty
          ? 'Projector Control'
          : 'Projector Control Beta',
      'PRODUCT_BUNDLE_IDENTIFIER': beta.isEmpty
          ? 'io.github.staspopov.projectorcontrol'
          : 'io.github.staspopov.projectorcontrol.beta',
      'ASSETCATALOG_COMPILER_APPICON_NAME': beta.isEmpty
          ? 'AppIcon'
          : 'AppIconBeta',
    };
    expected.forEach((key, value) {
      if (env[key] != value) throw StateError('Expected $key=$value');
    });
  } else {
    stdout.write(beta.isEmpty ? 'Stable' : 'Beta');
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

enum UpdatePlatform { windows, macosArm64 }

class DesktopUpdate {
  const DesktopUpdate(this.version, this.download, this.platform);

  final String version;
  final Uri download;
  final UpdatePlatform platform;

  Future<void> openDownload() async {
    final result = switch (platform) {
      UpdatePlatform.windows => await Process.run('rundll32.exe', [
        'url.dll,FileProtocolHandler',
        download.toString(),
      ]),
      UpdatePlatform.macosArm64 => await Process.run('/usr/bin/open', [
        download.toString(),
      ]),
    };
    if (result.exitCode != 0) throw StateError('Could not open download');
  }
}

class DesktopUpdates {
  const DesktopUpdates(
    this.repository, {
    this.platform = UpdatePlatform.windows,
  });

  static final configured = DesktopUpdates(
    String.fromEnvironment('PROJECTOR_GRID_UPDATE_REPOSITORY'),
    platform: Platform.isMacOS
        ? UpdatePlatform.macosArm64
        : UpdatePlatform.windows,
  );
  final String repository;
  final UpdatePlatform platform;
  bool get enabled => repository.isNotEmpty;
  static final _version = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$');

  Future<DesktopUpdate?> check() async {
    if (!enabled) return null;
    final info = await PackageInfo.fromPlatform();
    final client = HttpClient()
      ..findProxy = HttpClient.findProxyFromEnvironment;
    try {
      return await (() async {
        final endpoint = Uri.https(
          'api.github.com',
          '/repos/$repository/releases/latest',
        );
        final request = await client.getUrl(endpoint);
        request.followRedirects = false;
        request.headers.set('Accept', 'application/vnd.github+json');
        request.headers.set('User-Agent', 'ProjectorGrid');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) return null;
        final release = jsonDecode(await utf8.decoder.bind(response).join());
        return fromRelease(info.version, release);
      })().timeout(const Duration(seconds: 8));
    } finally {
      client.close(force: true);
    }
  }

  DesktopUpdate? fromRelease(String installed, Object? release) {
    if (!enabled ||
        release is! Map ||
        release['draft'] != false ||
        release['prerelease'] != false ||
        release['tag_name'] is! String) {
      return null;
    }
    final tag = release['tag_name'] as String;
    final newer = _version.firstMatch(tag);
    final current = _version.firstMatch(installed.split('+').first);
    if (newer == null || current == null) return null;
    var order = 0;
    for (var index = 1; index <= 3 && order == 0; index++) {
      order = int.parse(newer[index]!).compareTo(int.parse(current[index]!));
    }
    if (order <= 0) return null;

    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    final file = switch (platform) {
      UpdatePlatform.windows => 'ProjectorGrid_Setup_$version.exe',
      UpdatePlatform.macosArm64 => 'ProjectorGrid-macOS-arm64-$version.dmg',
    };
    final url = Uri.https(
      'github.com',
      '/$repository/releases/download/$tag/$file',
    );
    final assets = release['assets'];
    if (assets is! List ||
        !assets.whereType<Map>().any(
          (asset) =>
              asset['name'] == file &&
              asset['state'] == 'uploaded' &&
              asset['browser_download_url'] == url.toString(),
        )) {
      return null;
    }
    return DesktopUpdate(version, url, platform);
  }
}

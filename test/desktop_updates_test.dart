import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/desktop_updates.dart';

void main() {
  const updates = DesktopUpdates('example-owner/projector-grid');
  const file = 'ProjectorGrid_Setup_1.10.0.exe';
  const url =
      'https://github.com/example-owner/projector-grid/releases/download/v1.10.0/$file';
  final release = {
    'tag_name': 'v1.10.0',
    'draft': false,
    'prerelease': false,
    'assets': [
      {'name': file, 'state': 'uploaded', 'browser_download_url': url},
    ],
  };

  test('an unconfigured build skips update checks', () async {
    const disabled = DesktopUpdates('');
    expect(disabled.enabled, isFalse);
    expect(await disabled.check(), isNull);
    expect(disabled.fromRelease('1.4.1', release), isNull);
  });

  test(
    'only newer Windows installers from the configured repository qualify',
    () {
      expect(
        updates.fromRelease('1.9.9+10', release)?.download.toString(),
        url,
      );
      expect(updates.fromRelease('1.10.0', release), isNull);
      expect(updates.fromRelease('2.0.0', release), isNull);
      expect(updates.fromRelease('1.4.1', {...release, 'draft': true}), isNull);
      expect(
        updates.fromRelease('1.4.1', {...release, 'prerelease': true}),
        isNull,
      );
      expect(updates.fromRelease('1.4.1', {...release, 'assets': []}), isNull);
      expect(
        updates.fromRelease('1.4.1', {
          ...release,
          'assets': [
            {
              'name': file,
              'state': 'uploaded',
              'browser_download_url': 'https://example.com/$file',
            },
          ],
        }),
        isNull,
      );
    },
  );

  test('macOS only offers its matching ARM64 DMG', () {
    const macUpdates = DesktopUpdates(
      'example-owner/projector-grid',
      platform: UpdatePlatform.macosArm64,
    );
    const dmg = 'ProjectorGrid-macOS-arm64-1.10.0.dmg';
    const dmgUrl =
        'https://github.com/example-owner/projector-grid/releases/download/v1.10.0/$dmg';
    final macRelease = {
      ...release,
      'assets': [
        {'name': dmg, 'state': 'uploaded', 'browser_download_url': dmgUrl},
      ],
    };
    expect(macUpdates.fromRelease('1.9.9', release), isNull);
    expect(updates.fromRelease('1.9.9', macRelease), isNull);
    expect(
      macUpdates.fromRelease('1.9.9', macRelease)?.download.toString(),
      dmgUrl,
    );
  });
}

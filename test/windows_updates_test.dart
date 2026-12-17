import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/services/release_channel.dart';
import 'package:projector_grid/core/services/windows_updates.dart';

void main() {
  const updates = WindowsUpdates('example-owner/projector-grid');
  const file = 'ProjectorControl_Setup_1.10.0.exe';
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

  test('a legacy installer never qualifies, even with a newer version', () {
    const old = 'ProjectorGrid_Setup_1.10.0.exe';
    expect(
      updates.fromRelease('1.9.9', {
        ...release,
        'assets': [
          {
            'name': old,
            'state': 'uploaded',
            'browser_download_url': url.replaceFirst(file, old),
          },
        ],
      }),
      isNull,
    );
  });

  test('an unconfigured build skips update checks', () async {
    const disabled = WindowsUpdates('');
    expect(disabled.enabled, isFalse);
    expect(await disabled.check(), isNull);
    expect(disabled.fromRelease('1.4.1', release), isNull);
  });

  test(
    'only newer Windows installers from the configured repository qualify',
    () {
      expect(
        updates.fromRelease('1.9.9+10', release)?.download.toString(),
        isBeta ? isNull : equals(url),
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
}

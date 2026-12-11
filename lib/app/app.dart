import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/desktop_updates.dart';
import '../core/theme/app_theme.dart';
import '../features/workspace/presentation/providers/app_settings_provider.dart';
import '../features/workspace/presentation/screens/main_workspace_screen.dart';

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  Timer? _updateTimer;
  String? _announcedVersion;

  @override
  void initState() {
    super.initState();
    if ((Platform.isWindows || Abi.current() == Abi.macosArm64) &&
        const bool.fromEnvironment('dart.vm.product') &&
        DesktopUpdates.configured.enabled) {
      _updateTimer = Timer(const Duration(seconds: 3), _checkForUpdates);
    }
  }

  Future<void> _checkForUpdates() async {
    DesktopUpdate? update;
    try {
      update = await DesktopUpdates.configured.check();
    } on Exception {
      // Offline operation does not depend on the update server.
    } finally {
      if (mounted) {
        _updateTimer = Timer(const Duration(minutes: 10), _checkForUpdates);
      }
    }
    if (!mounted || update == null || update.version == _announcedVersion) {
      return;
    }
    final release = update;
    final messenger = _messenger.currentState;
    if (messenger == null) return;
    _announcedVersion = release.version;
    messenger.showSnackBar(
      SnackBar(
        content: Text('Projector Grid ${release.version} is available'),
        action: SnackBarAction(
          label: 'Download',
          onPressed: () async {
            try {
              await release.openDownload();
            } catch (_) {
              if (mounted) {
                _announcedVersion = null;
                _messenger.currentState?.showSnackBar(
                  const SnackBar(
                    content: Text('Could not open update download'),
                  ),
                );
              }
            }
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(appSettingsProvider.select((s) => s.themeMode));
    return MaterialApp(
      title: 'Projector Grid',
      scaffoldMessengerKey: _messenger,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      home: const MainWorkspaceScreen(),
    );
  }
}

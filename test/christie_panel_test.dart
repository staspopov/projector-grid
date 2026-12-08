import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/core/theme/app_theme.dart';
import 'package:projector_grid/features/workspace/domain/christie_english.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/christie_control_panel.dart';

const node = ProjectorNode(
  id: 'm',
  name: 'Christie M 4K25 RGB',
  ipAddress: '192.168.0.143',
  brand: ProjectorBrand.christie,
  port: 80,
  x: 0,
  y: 0,
  connectionStatus: ConnectionStatus.connected,
  powerStatus: PowerStatus.on,
  shutterStatus: ShutterStatus.open,
);

class PanelWorkspace extends WorkspaceNotifier {
  PanelWorkspace() {
    controls['LCB'] = {
      'code': 'LCB',
      'label': 'Lens calibration',
      'enabled': true,
      'access': 2,
      'type': 500,
    };
    controls['LCB+LOCK'] = {
      'code': 'LCB+LOCK',
      'label': 'Lock lens motors',
      'enabled': true,
      'access': 2,
      'type': 100,
      'value': false,
    };
  }
  final Map<String, dynamic> controls = jsonDecode(
    File('test/fixtures/christie/m_4k25_controls.json').readAsStringSync(),
  );
  final List<(String, Object?)> writes = [];
  @override
  List<ProjectorNode> build() => [node];
  @override
  Future<Map<String, dynamic>> readChristieControl(
    ProjectorNode node,
    String code,
  ) async => englishChristieData(Map<String, dynamic>.from(controls[code]));
  @override
  Future<bool> setChristieControl(
    ProjectorNode node,
    String code,
    Object? value,
  ) async {
    writes.add((code, value));
    controls[code]['value'] = value;
    return true;
  }
}

class GroupPanelWorkspace extends PanelWorkspace {
  final requests = <(String, String, Object?)>[];
  final pending = <String, Completer<bool>>{};
  @override
  Future<Map<String, dynamic>> readChristieControl(
    ProjectorNode node,
    String code,
  ) async {
    final control = await super.readChristieControl(node, code);
    if (code == 'LHO') {
      control['value'] = switch (node.id) {
        'g' => -800,
        'third' => 2047,
        _ => 216,
      };
    }
    return control;
  }

  @override
  List<ProjectorNode> build() => [
    node,
    node.copyWith(id: 'g', ipAddress: '192.168.0.131'),
    node.copyWith(id: 'third', ipAddress: '192.168.0.144'),
  ];
  @override
  Future<bool> setChristieControl(
    ProjectorNode node,
    String code,
    Object? value,
  ) {
    requests.add((node.id, code, value));
    return (pending[node.id] = Completer<bool>()).future;
  }
}

void main() {
  testWidgets(
    'dedicated lock and calibration buttons target the entire group',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = GroupPanelWorkspace();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [workspaceProvider.overrideWith(() => workspace)],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: ChristieControlBar(nodes: ref.watch(workspaceProvider)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lens'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Lock'));
      await tester.tap(find.text('Lock'));
      await tester.pump();
      expect(workspace.requests, [
        ('m', 'LCB+LOCK', true),
        ('g', 'LCB+LOCK', true),
        ('third', 'LCB+LOCK', true),
      ]);
      for (final completion in workspace.pending.values) {
        completion.complete(true);
      }
      await tester.pumpAndSettle();
      workspace.requests.clear();
      workspace.pending.clear();
      await tester.tap(find.text('Calibration'));
      await tester.pumpAndSettle();
      expect(workspace.requests, isEmpty);
      await tester.tap(find.text('Calibrate'));
      await tester.pump();
      expect(workspace.requests, [
        ('m', 'LCB', null),
        ('g', 'LCB', null),
        ('third', 'LCB', null),
      ]);
      for (final completion in workspace.pending.values) {
        completion.complete(true);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'group lens step starts on all projectors using each own position and limits',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = GroupPanelWorkspace();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [workspaceProvider.overrideWith(() => workspace)],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: ChristieControlBar(nodes: ref.watch(workspaceProvider)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lens'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Right'));
      await tester.pump();
      expect(workspace.requests, [
        ('m', 'LHO', 226),
        ('g', 'LHO', -790),
        ('third', 'LHO', 2050),
      ]);
      for (final completion in workspace.pending.values) {
        completion.complete(true);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  for (final partialFailure in [false, true]) {
    testWidgets(
      'test pattern off reaches all three selected Christie concurrently; failure=$partialFailure',
      (tester) async {
        tester.view.physicalSize = const Size(400, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final workspace = GroupPanelWorkspace();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [workspaceProvider.overrideWith(() => workspace)],
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: ChristieControlBar(nodes: ref.watch(workspaceProvider)),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Off'));
        await tester.tap(find.text('Off'));
        await tester.pump();
        // All three must have started before any response has completed.
        expect(workspace.requests, [
          ('m', 'ITP', 0),
          ('g', 'ITP', 0),
          ('third', 'ITP', 0),
        ]);
        workspace.pending['m']!.complete(true);
        workspace.pending['g']!.complete(true);
        if (partialFailure) {
          workspace.pending['third']!.completeError(
            StateError('Simulated unavailable device'),
          );
        } else {
          workspace.pending['third']!.complete(true);
        }
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Accepted: 2/3'),
          partialFailure ? findsOneWidget : findsNothing,
        );
        if (partialFailure) {
          expect(
            find.textContaining('Not confirmed: 192.168.0.144'),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'compact panel uses firmware choices, applies laser explicitly and moves from fresh bounded lens position',
    (tester) async {
      tester.view.physicalSize = const Size(320, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = PanelWorkspace();
      final capture = Platform.environment['CHRISTIE_PANEL_CAPTURE'] == '1';
      if (capture) {
        final font = FontLoader('PanelPreview')
          ..addFont(
            Future.value(
              ByteData.sublistView(
                File('C:/Windows/Fonts/segoeui.ttf').readAsBytesSync(),
              ),
            ),
          );
        await font.load();
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
      }
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [workspaceProvider.overrideWith(() => workspace)],
          child: MaterialApp(
            theme: capture
                ? AppTheme.darkTheme.copyWith(
                    textTheme: AppTheme.darkTheme.textTheme.apply(
                      fontFamily: 'PanelPreview',
                    ),
                  )
                : AppTheme.darkTheme,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: RepaintBoundary(
                  key: boundary,
                  child: ChristieControlBar(
                    nodes: ref.watch(workspaceProvider),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('General'), findsOneWidget);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(find.text('75.0 %'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (capture) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('diagnostics/christie-panel-main.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(625);
      await tester.pump();
      expect(workspace.writes, isEmpty);
      await tester.tap(find.byTooltip('Apply master brightness'));
      await tester.pumpAndSettle();
      expect(workspace.writes, [('LAS+POWR', 625)]);
      workspace.setNodes([node.copyWith(lensThrowRatio: '2.6–4.1:1')]);
      await tester.tap(find.text('Lens'));
      await tester.pumpAndSettle();
      expect(find.text('Throw ratio'), findsOneWidget);
      expect(find.text('2.6–4.1:1'), findsOneWidget);
      if (capture) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('diagnostics/christie-panel-lens.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      // Another operator moved the lens since the panel loaded. Read again, then
      // apply the step and clamp against this model's current maximum.
      workspace.controls['LHO']['value'] = 2047;
      await tester.tap(find.byTooltip('Right'));
      await tester.pumpAndSettle();
      expect(workspace.writes.last, ('LHO', 2050));
      expect(find.textContaining('H: 2050'), findsOneWidget);
      workspace.setNodes([node]);
      await tester.pumpAndSettle();
      expect(find.text('Throw ratio'), findsNothing);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Geometry'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (capture) {
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('diagnostics/christie-panel-settings.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    },
  );
}

import 'package:flutter/material.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:projector_grid/core/theme/app_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';

import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/christie_control_panel.dart';

import 'christie_panel_test.dart' show PanelWorkspace, node;

class LightWorkspace extends PanelWorkspace {
  final modes = {'m': 3, 'g': 3, 'third': 3};
  final requests = <(String, String, Object?)>[];
  String? failModeFor;
  @override
  List<ProjectorNode> build() => [
    node,
    node.copyWith(id: 'g'),
    node.copyWith(id: 'third'),
  ];
  @override
  Future<Map<String, dynamic>> readChristieControl(
    ProjectorNode node,
    String code,
  ) async {
    if (code == 'LAS+MODE' || code == 'LAS+STAT') {
      return {
        'code': code,
        'access': 2,
        'enabled': code == 'LAS+MODE',
        'type': 400,
        'value': modes[node.id],
        'list': [
          {'idx': 1},
          {'idx': 3},
        ],
      };
    }
    if (['LAS+REDP', 'LAS+GRNP', 'LAS+BLUP'].contains(code)) {
      return {
        'code': code,
        'access': 2,
        'enabled': modes[node.id] == 1,
        'type': 203,
        'value': 600,
        'min': 0,
        'max': 1000,
        'decimals': 1,
      };
    }
    return super.readChristieControl(node, code);
  }

  @override
  Future<bool> setChristieControl(
    ProjectorNode node,
    String code,
    Object? value,
  ) async {
    requests.add((node.id, code, value));
    if (code == 'LAS+MODE') {
      if (node.id == failModeFor) return false;
      modes[node.id] = value as int;
    }
    return true;
  }
}

void main() {
  for (final partialFailure in [false, true]) {
    testWidgets(
      'manual RGB applies to group; partial failure=$partialFailure',
      (tester) async {
        tester.view.physicalSize = const Size(320, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final workspace = LightWorkspace()
          ..failModeFor = partialFailure ? 'third' : null;
        final capture =
            !partialFailure &&
            Platform.environment['CHRISTIE_LIGHT_CAPTURE'] == '1';
        final boundary = GlobalKey();
        if (capture) {
          await (FontLoader('PanelPreview')..addFont(
                Future.value(
                  ByteData.sublistView(
                    File('C:/Windows/Fonts/segoeui.ttf').readAsBytesSync(),
                  ),
                ),
              ))
              .load();
          await (FontLoader('MaterialIcons')
                ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
              .load();
        }
        await tester.pumpWidget(
          ProviderScope(
            overrides: [workspaceProvider.overrideWith(() => workspace)],
            child: MaterialApp(
              theme: AppTheme.darkTheme.copyWith(
                textTheme: AppTheme.darkTheme.textTheme.apply(
                  fontFamily: capture ? 'PanelPreview' : null,
                ),
              ),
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
        await tester.tap(find.text('Light'));
        await tester.pumpAndSettle();
        final red = find.byKey(const ValueKey('rgb-LAS+REDP'));
        expect(tester.widget<Slider>(red).onChanged, isNull);
        expect(workspace.requests, isEmpty);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Manual RGB'));
        await tester.pumpAndSettle();
        expect(workspace.requests, [
          ('m', 'LAS+MODE', 1),
          ('g', 'LAS+MODE', 1),
          ('third', 'LAS+MODE', 1),
        ]);
        if (partialFailure) {
          expect(tester.widget<Slider>(red).onChanged, isNull);
          expect(find.text('Mixed modes'), findsOneWidget);
        } else {
          if (capture) {
            await tester.runAsync(() async {
              final image =
                  await (boundary.currentContext!.findRenderObject()
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 2);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File('diagnostics/christie-panel-light.png')
                  .writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
          workspace.requests.clear();
          tester.widget<Slider>(red).onChanged!(625);
          await tester.pump();
          expect(workspace.requests, isEmpty);
          await tester.ensureVisible(find.byTooltip('Apply Red'));
          await tester.tap(find.byTooltip('Apply Red'));
          await tester.pumpAndSettle();
          expect(workspace.requests, [
            ('m', 'LAS+REDP', 625),
            ('g', 'LAS+REDP', 625),
            ('third', 'LAS+REDP', 625),
          ]);
          workspace.requests.clear();
          await tester.ensureVisible(find.text('LiteLOC on'));
          await tester.tap(find.text('LiteLOC on'));
          await tester.pumpAndSettle();
          expect(workspace.modes.values, everyElement(3));
          expect(tester.widget<Slider>(red).onChanged, isNull);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}

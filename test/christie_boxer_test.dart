import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/christie_control_panel.dart';
import 'christie_panel_test.dart' show PanelWorkspace, node;

void main() {
  testWidgets('Boxer displays lamp percent instead of laser RGB controls', (tester) async {
    final workspace = PanelWorkspace();
    workspace.controls['LPP'] = {'code': 'LPP', 'label': 'Lamp Power', 'type': 201,
      'access': 2, 'enabled': true, 'min': 80, 'max': 100, 'value': 100};
    workspace.controls.remove('LAS+POWR');
    await tester.pumpWidget(ProviderScope(overrides: [workspaceProvider.overrideWith(() => workspace)],
      child: MaterialApp(home: Scaffold(body: ChristieControlBar(nodes: [node])))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(find.text('Lamp power'), findsOneWidget);
    expect(find.text('100.0 %'), findsOneWidget);
    expect(find.text('Manual RGB'), findsNothing);
    expect(find.text('Lamp settings / BrightSelect'), findsOneWidget);
  });
}

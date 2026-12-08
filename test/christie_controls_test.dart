import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:projector_grid/core/services/panasonic_inputs.dart';
import 'package:projector_grid/core/services/panasonic_controls.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/infrastructure/drivers/christie_driver.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/selection_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/control_bar.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/christie_controls.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/christie_control_panel.dart';

const christie = ProjectorNode(
  id: 'c',
  name: 'Griffyn',
  ipAddress: '127.0.0.1',
  brand: ProjectorBrand.christie,
  x: 0,
  y: 0,
);
const panasonic = ProjectorNode(
  id: 'p',
  name: 'Panasonic',
  ipAddress: '127.0.0.2',
  x: 0,
  y: 0,
);

class TestWorkspace extends WorkspaceNotifier {
  final writes = <Object?>[];
  @override
  List<ProjectorNode> build() => [christie, panasonic];
  @override
  Future<Map<String, dynamic>> readChristieMenu(
    ProjectorNode node,
    String code,
  ) async => {
    'items': [brightness],
  };
  @override
  Future<Map<String, dynamic>> readChristieControl(
    ProjectorNode node,
    String code,
  ) async => brightness;
  @override
  Future<bool> setChristieControl(
    ProjectorNode node,
    String code,
    Object? value,
  ) async {
    writes.add(value);
    return true;
  }
}

const brightness = <String, dynamic>{
  'code': 'LAS+POWR',
  'label': 'Laser power',
  'type': 204,
  'access': 2,
  'enabled': true,
  'min': 0,
  'max': 1000,
  'decimals': 1,
  'value': 750,
};

void main() {
  test('Panasonic Back Color and patterns use model-specific codes', () {
    expect(panasonicBackColors('PT-HTQ20E')['11'], 'User Image 1');
    expect(panasonicBackColors('PT-HTQ20E').containsKey('2'), isFalse);
    expect(panasonicBackColors('PT-RZ21K')['2'], 'User Logo');
    expect(panasonicBackColors('PT-VZ580')['2'], 'Default Logo');
    expect(documentedPanasonicPatterns('PT-HTQ20'), contains('59'));
    expect(documentedPanasonicPatterns('PT-RZ21K'), isNot(contains('59')));
    expect(panasonicLensTypes('PT-HTQ20').values, ['ET-D75LE95']);
    expect(panasonicLensTypes('PT-RZ21K').values, contains('ET-D75LE10'));
  });

  testWidgets(
    'Panasonic settings and test patterns follow the selected projector',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final workspace = TestPanasonicWorkspace();
      final container = ProviderContainer(
        overrides: [workspaceProvider.overrideWith(() => workspace)],
      );
      addTearDown(container.dispose);
      container.read(selectionProvider.notifier).set({'a'});
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ControlBar())),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('White'));
      await tester.pumpAndSettle();
      expect(workspace.settingsSent, [('a', 'OTS:01')]);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      final menu = find.byType(DropdownButton<String>).first;
      String? displayed() => tester.widget<DropdownButton<String>>(menu).value;
      expect(displayed(), 'User Image 1');
      expect(find.text('Current: User Image 1'), findsNothing);
      workspace.backColors['a'] = '3';
      await tester.tap(find.byTooltip('Refresh settings'));
      await tester.pumpAndSettle();
      expect(displayed(), 'Default Logo');

      container.read(selectionProvider.notifier).set({'b'});
      await tester.pumpAndSettle();
      expect(displayed(), 'Black');

      container.read(selectionProvider.notifier).set({'a'});
      await tester.tap(find.text('Lens'));
      await tester.pumpAndSettle();
      expect(find.text('Set Lens Type'), findsOneWidget);
      expect(find.text('Lens information'), findsNothing);
      expect(find.text('Unavailable'), findsNothing);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byTooltip('Up fine')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));
      expect(workspace.lensSteps, [
        ('a', 'VXX:LNSI3=+00000'),
        ('a', 'VXX:LNSI3=+00000'),
      ]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Panasonic controls display reported inputs and use each projector ID',
    (tester) async {
      final workspace = TestPanasonicWorkspace();
      final container = ProviderContainer(
        overrides: [workspaceProvider.overrideWith(() => workspace)],
      );
      addTearDown(container.dispose);
      container.read(selectionProvider.notifier).set({'a'});
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ControlBar())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('HDMI 1'), findsOneWidget);
      expect(find.text('HDMI 2'), findsOneWidget);
      expect(find.text('SDI'), findsOneWidget);
      expect(find.text('DVI-D'), findsNothing);
      expect(find.text('Lens'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      container.read(selectionProvider.notifier).set({'a', 'b'});
      await tester.pumpAndSettle();
      expect(find.text('HDMI 1'), findsOneWidget);
      expect(find.text('HDMI 2'), findsNothing);
      expect(find.text('SDI'), findsNothing);
      await tester.tap(find.text('HDMI 1'));
      await tester.pumpAndSettle();
      expect(workspace.inputsSent, unorderedEquals([('a', '31'), ('b', '33')]));
    },
  );

  test('device capability bounds, disabled choices and read-only values are enforced', () {
    expect(validChristieValue(brightness, 751), true);
    expect(validChristieValue(brightness, 1001), false);
    expect(validChristieValue(brightness, double.nan), false);
    expect(validChristieValue({...brightness, 'enabled': false}, 700), false);
    expect(validChristieValue({...brightness, 'access': 1}, 700), false);
    expect(validChristieValue({...brightness, 'type': 700}, 700), false);
    final power = {
      'access': 2,
      'enabled': true,
      'type': 400,
      'list': [
        {'idx': 1},
        {'idx': 11, 'enabled': false},
      ],
    };
    expect(validChristieValue(power, 1), true);
    expect(validChristieValue(power, 11), false);
    expect(validChristieValue(power, 9), false);
  });

  testWidgets(
    'selection routes Christie and mixed brands to their own controls',
    (tester) async {
      final container = ProviderContainer(
        overrides: [workspaceProvider.overrideWith(TestWorkspace.new)],
      );
      addTearDown(container.dispose);
      container.read(selectionProvider.notifier).set({'c'});
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ControlBar())),
        ),
      );
      expect(find.text('Christie'), findsOneWidget);
      expect(find.text('On'), findsOneWidget);
      expect(find.text('Start 4 lamps'), findsNothing);
      container.read(selectionProvider.notifier).set({'c', 'p'});
      await tester.pump();
      expect(find.text('Panasonic + Christie'), findsOneWidget);
      expect(find.text('Settings конкретного проектора'), findsNothing);
      expect(find.text('On'), findsOneWidget);
      container.read(selectionProvider.notifier).set({'p'});
      await tester.pump();
      expect(find.byType(ChristieControlBar), findsNothing);
      expect(find.text('General'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'laser editor scales percentage to firmware units and rejects out-of-range input',
    (tester) async {
      final notifier = TestWorkspace();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [workspaceProvider.overrideWith(() => notifier)],
          child: const MaterialApp(
            home: Scaffold(
              body: ChristieMenuDialog(
                node: christie,
                code: 'MMM+LGHT',
                title: 'Laser',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Laser power'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('75.0'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '101');
      await tester.tap(find.text('Apply'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(notifier.writes, isEmpty);
      expect(
        find.text('Enter a number within the specified range'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '72,5');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(notifier.writes, [725]);
    },
  );
}

class TestPanasonicWorkspace extends WorkspaceNotifier {
  final inputsSent = <(String, String)>[];
  final settingsSent = <(String, String)>[];
  final lensSteps = <(String, String)>[];
  final backColors = {'a': '11', 'b': '1'};
  final patterns = {'a': '59', 'b': '00'};

  @override
  Future<String?> readPanasonicSetting(
    ProjectorNode target,
    String query,
  ) async => switch (query) {
    'QBC' => backColors[target.id],
    'QTS' => patterns[target.id],
    _ => null,
  };

  @override
  Future<bool> movePanasonicLens(
    List<ProjectorNode> nodes,
    String command,
  ) async {
    lensSteps.addAll(nodes.map((node) => (node.id, command)));
    return true;
  }

  @override
  Future<void> sendCommandToConfirmedNodes(
    List<ProjectorNode> confirmed,
    String command,
  ) async {
    for (final node in confirmed) {
      settingsSent.add((node.id, command));
      if (command.startsWith('OTS:')) patterns[node.id] = command.substring(4);
    }
  }

  @override
  List<ProjectorNode> build() => [
    panasonic.copyWith(
      id: 'a',
      name: 'PT-HTQ20',
      connectionStatus: ConnectionStatus.connected,
    ),
    panasonic.copyWith(
      id: 'b',
      name: 'PT-MZ20K',
      connectionStatus: ConnectionStatus.connected,
    ),
  ];

  @override
  Future<PanasonicInputs?> readPanasonicInputs(ProjectorNode target) async =>
      PanasonicInputs(
        protocolClass: 2,
        inputs: target.id == 'a'
            ? const [
                PanasonicInput('31', 'HDMI 1', named: true),
                PanasonicInput('32', 'HDMI 2', named: true),
                PanasonicInput('34', 'SDI', named: true),
              ]
            : const [
                PanasonicInput('33', 'HDMI1', named: true),
                PanasonicInput('35', 'Digital Link', named: true),
              ],
        current: null,
      );

  @override
  Future<({bool accepted, String? current})> selectPanasonicInput(
    ProjectorNode target,
    int protocolClass,
    PanasonicInput input,
  ) async {
    inputsSent.add((target.id, input.id));
    return (accepted: true, current: input.id);
  }
}

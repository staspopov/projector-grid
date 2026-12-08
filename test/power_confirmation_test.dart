import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/presentation/providers/selection_provider.dart';
import 'package:projector_grid/features/workspace/presentation/providers/workspace_provider.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/confirm_projector_command.dart';

class ConfirmWorkspace extends WorkspaceNotifier {
  final calls = <(List<String>, String)>[];
  @override
  List<ProjectorNode> build() => [
    for (var i = 1; i <= 3; i++)
      ProjectorNode(
        id: '$i',
        name: 'Projector $i',
        ipAddress: '192.168.0.$i',
        x: 0,
        y: 0,
        connectionStatus: ConnectionStatus.connected,
        brand: i == 1 ? ProjectorBrand.panasonic : ProjectorBrand.christie,
      ),
  ];
  @override
  Future<void> sendCommandToConfirmedNodes(
    List<ProjectorNode> nodes,
    String command,
  ) async {
    calls.add((nodes.map((n) => n.id).toList(), command));
  }

  @override
  Future<void> sendCommandToSelected(String command) async {
    calls.add((ref.read(selectionProvider).toList(), command));
  }
}

class ConfirmSelection extends SelectionNotifier {
  @override
  Set<String> build() => {'1', '2'};
}

void main() {
  for (final confirm in [false, true]) {
    testWidgets('power off requires explicit confirmation; confirm=$confirm', (
      tester,
    ) async {
      final workspace = ConfirmWorkspace();
      late WidgetRef active;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            workspaceProvider.overrideWith(() => workspace),
            selectionProvider.overrideWith(ConfirmSelection.new),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                active = ref;
                ref.watch(workspaceProvider);
                ref.watch(selectionProvider);
                return Scaffold(
                  body: TextButton(
                    onPressed: () => sendSelectedCommand(context, ref, 'POF'),
                    child: const Text('Standby'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Standby'));
      await tester.pumpAndSettle();
      expect(find.text('Turn off 2 projectors?'), findsOneWidget);
      expect(find.textContaining('192.168.0.1'), findsOneWidget);
      expect(find.textContaining('192.168.0.2'), findsOneWidget);
      expect(workspace.calls, isEmpty);
      active.read(selectionProvider.notifier).set({'3'});
      await tester.pump();
      await tester.tap(find.text(confirm ? 'Turn off' : 'Cancel'));
      await tester.pumpAndSettle();
      if (confirm) {
        expect(workspace.calls.single.$1, ['1', '2']);
        expect(workspace.calls.single.$2, 'POF');
      } else {
        expect(workspace.calls, isEmpty);
      }
    });
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/domain/projector_node.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/projector_card.dart';

void main() {
  testWidgets('projector card updates the signal row below the IP', (
    tester,
  ) async {
    final theme = ThemeData.dark();
    const node = ProjectorNode(
      id: 'test',
      name: 'PT-HTQ20',
      ipAddress: '192.168.0.41',
      x: 0,
      y: 0,
      connectionStatus: ConnectionStatus.unprotected,
      powerStatus: PowerStatus.on,
      input: 'HDMI 1',
      signal: '1920x1080 59.94Hz',
    );

    Future<void> show(ProjectorNode reading) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Stack(
              children: [
                ProjectorCard(
                  node: reading,
                  isDragging: false,
                  zoom: 1,
                  onTap: () {},
                  onPanDown: (_) {},
                  onPanUpdate: (_) {},
                  onPanEnd: (_) {},
                  onEdit: () {},
                  onDelete: () {},
                  onColorCorrection: () {},
                  onBrightnessControl: () {},
                  onGeometryCorrection: () {},
                  onSelectGroup: null,
                  buildGroupMenuItems: () => [],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await show(node);
    final format = find.text('1920×1080 · 59.94 Hz');
    expect(
      tester.getTopLeft(format).dy,
      greaterThan(tester.getTopLeft(find.text(node.ipAddress)).dy),
    );

    await show(node.copyWith(signal: 'NO SIGNAL'));
    expect(format, findsNothing);
    expect(
      tester.widget<Text>(find.text('NO SIGNAL')).style?.color,
      theme.colorScheme.error,
    );

    await show(
      node.copyWith(
        connectionStatus: ConnectionStatus.offline,
        signal: 'NO SIGNAL',
      ),
    );
    expect(find.text('NO SIGNAL'), findsNothing);
    expect(find.text('SIGNAL UNKNOWN'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

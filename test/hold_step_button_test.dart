import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/hold_step_button.dart';

Widget button(Future<bool> Function() step) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 40,
        height: 40,
        child: HoldStepButton(
          label: 'Move',
          enabled: true,
          onStep: step,
          child: const Icon(Icons.arrow_right),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('holding repeats; release stops further steps', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      button(() async {
        count++;
        return true;
      }),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldStepButton)),
    );
    await tester.pump();
    expect(count, 1);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 100));
    expect(count, 3);
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    expect(count, 3);
  });

  testWidgets('release during request never queues another step', (
    tester,
  ) async {
    var count = 0;
    final pending = Completer<bool>();
    await tester.pumpWidget(
      button(() {
        count++;
        return pending.future;
      }),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldStepButton)),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(count, 1);
    await gesture.up();
    pending.complete(true);
    await tester.pump(const Duration(seconds: 1));
    expect(count, 1);
  });

  testWidgets('focus loss and disposal stop holding', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      button(() async {
        count++;
        return true;
      }),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldStepButton)),
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 1));
    expect(count, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await gesture.up();
    final next = await tester.startGesture(
      tester.getCenter(find.byType(HoldStepButton)),
    );
    await tester.pump();
    expect(count, 2);
    await tester.pumpWidget(const SizedBox());
    await next.up();
    await tester.pump(const Duration(seconds: 1));
    expect(count, 2);
  });
}

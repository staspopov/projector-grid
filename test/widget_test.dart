import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/app/app.dart';

void main() {
  testWidgets('App loads smoke test', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const ProviderScope(child: MyApp()));
    expect(find.text('Projector Grid'), findsNothing); // title is not rendered as a widget
    expect(find.text('Recent Projects'), findsOneWidget);
    expect(find.text('Available on LAN'), findsOneWidget);
    await tester.pump();
    expect(find.text('Discovery unavailable. Connect by IP.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

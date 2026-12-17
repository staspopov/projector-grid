import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projector_grid/app/app.dart';
import 'package:projector_grid/core/services/product_licenses.dart';
import 'package:projector_grid/core/services/release_channel.dart';
import 'package:projector_grid/features/workspace/presentation/widgets/about_dialog.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('About shows the channel and version once ($brightness)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(body: AppAboutDialog()),
        ),
      );
      expect(find.text(appName), findsOneWidget);
      expect(find.text('Published by Projector Control Team'), findsOneWidget);
      expect(find.textContaining('Vlasov'), findsNothing);
      if (appVersion.isNotEmpty) {
        expect(find.textContaining(appVersion), findsOneWidget);
      }
    });
  }

  testWidgets('product license includes attribution and the bundled GPL', (
    tester,
  ) async {
    final entry = await productLicenses().single;
    final text = entry.paragraphs.map((p) => p.text).join(' ');
    expect(text, contains('Aleksei Vlasov'));
    expect(text, contains('2026-12-17'));
    expect(text, contains('GNU GENERAL PUBLIC LICENSE'));
    expect(text, contains('END OF TERMS AND CONDITIONS'));
  });

  testWidgets('App loads smoke test', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const ProviderScope(child: MyApp()));
    expect(
      find.text('Projector Control'),
      findsNothing,
    ); // title is not rendered as a widget
    expect(find.byTooltip('About $appName'), findsOneWidget);
    expect(find.text('Projects'), findsOneWidget);
    expect(find.text('BETA'), isBeta ? findsOneWidget : findsNothing);
    expect(find.text('Recent Projects'), findsOneWidget);
    expect(find.text('Available on LAN'), findsOneWidget);
    await tester.pump();
    expect(find.text('Discovery unavailable. Connect by IP.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

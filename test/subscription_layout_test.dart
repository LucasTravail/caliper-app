import 'package:caliper_app/ui/premium.dart';
import 'package:caliper_app/ui/jetons_ui.dart';
import 'package:caliper_app/models/jetons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final plan in ['decouverte', 'maker', 'pro']) {
    for (final dev in [false, true]) {
      testWidgets('subscription page $plan dev=$dev at 360 wide', (tester) async {
        tester.view.physicalSize = const Size(1080, 2640);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({'jt_plan': plan, 'dev_mode': dev, 'jt_extra': 120, 'jt_used': 25});
        await tester.runAsync(() => Jetons.instance.load());
        await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: const PremiumPage()));
        await tester.pumpAndSettle();
        for (var i = 0; i < 12; i++) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: Builder(builder: (c) =>
            Scaffold(body: Center(child: TextButton(onPressed: () => showRechargeSheet(c, limit: true), child: const Text('go')))))));
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Moins cher avec un abonnement'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

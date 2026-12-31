import 'package:caliper_app/models/jetons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final j = Jetons.instance;
  var clock = DateTime(2027, 1, 10, 9);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    clock = DateTime(2027, 1, 10, 9);
    Jetons.now = () => clock;
    await j.load();
    await j.choose(planById('maker'));
    await j.setForTest(extra: 0);
  });

  test('a jeton is a cent of real cost, never 0 for an answer that cost something', () {
    expect(jetonsFor(0), 0);
    expect(jetonsFor(0.001), 1);
    expect(jetonsFor(0.071), 8);
    expect(jetonsFor(0.31), 31);
    expect(jetonsText(1), '1 jeton');
    expect(jetonsText(45), '45 jetons');
  });

  test('the month is used first, then the recharges; the balance stops at 0', () async {
    expect(j.left, 250);
    expect(j.gauge, 1);
    await j.recharge(recharges.first);
    expect(j.left, 350);
    await j.spend(240);
    expect((j.monthlyLeft, j.extra), (10, 100));
    await j.spend(30);
    expect((j.monthlyLeft, j.extra), (0, 80));
    await j.spend(500);
    expect(j.left, 0);
    expect(j.canSpend, isFalse);
  });

  test('a new month fills the gauge again, the recharges stay', () async {
    await j.recharge(recharges.first);
    await j.spend(300);
    expect((j.monthlyLeft, j.extra), (0, 50));
    clock = DateTime(2027, 2, 10, 9);
    await j.spend(0);
    await j.load();
    expect((j.monthlyLeft, j.extra), (250, 50));
    expect(j.renews, DateTime(2027, 3, 10, 9));
  });

  test('near the limit a recharge is offered; the developer can put the counter anywhere', () async {
    await j.setForTest(used: 200);
    expect(j.low, isFalse);
    await j.setForTest(used: 230);
    expect(j.low, isTrue);
    await j.setForTest(used: 9999);
    expect(j.used, 250, reason: 'kept within the month');
    expect(j.canSpend, isFalse);
    await j.newMonthForTest();
    expect(j.left, 250);
  });

  test('the choice of a plan is kept', () async {
    await j.choose(planById('pro'));
    await j.load();
    expect(j.plan.name, 'Pro');
    expect(j.left, 800);
  });

  test('recharges are dear without a plan, cheaper with one', () {
    final hundred = recharges.first;
    expect(rechargePrice(hundred, planById('decouverte')), 4.99);
    expect(rechargePrice(hundred, planById('maker')), 4.49);
    expect(rechargePrice(hundred, planById('pro')), 3.99);
    // per jeton, any recharge without a plan costs more than the plans themselves
    for (final r in recharges) {
      for (final p in plans.where((p) => !p.free)) {
        expect(r.priceEur / r.jetons, greaterThan(p.priceEur / p.monthly));
      }
    }
    expect(plans.map((p) => p.id), ['decouverte', 'maker', 'pro']);
  });
}

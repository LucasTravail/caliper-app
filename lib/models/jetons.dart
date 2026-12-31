import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The AI is paid in "jetons", the app's own unit: 1 jeton = 1 US cent of real AI cost. A simple part costs 10 to 40
/// jetons, a part worked on at length up to 200; a subscription gives a number of them each month, a recharge adds more.
/// For now everything is on the phone and nothing is paid: a plan is chosen, a recharge is validated, to see the limits.
const double usdPerJeton = 0.01;

/// What an answer of the AI costs, in jetons: never 0 for an answer that cost something.
int jetonsFor(double usd) => usd <= 0 ? 0 : math.max(1, (usd / usdPerJeton).ceil());

/// "1 jeton", "45 jetons".
String jetonsText(int n) => '$n jeton${n > 1 ? 's' : ''}';

/// A subscription.
class Plan {
  const Plan(this.id, this.name, this.priceEur, this.monthly, this.pitch,
      this.perks,
      {this.best = false, this.rechargeOff = 0});

  /// Discount on the recharges, percent (a subscription makes them cheaper).
  final int rechargeOff;
  final String id, name, pitch;

  /// Price per month, euros (0: free).
  final double priceEur;

  /// Jetons given each month.
  final int monthly;
  final List<String> perks;
  final bool best;

  bool get free => priceEur == 0;
}

const plans = [
  // 100 jetons = 1 USD of real AI cost a month: enough to try it for real, each month, and see that the plan is worth it
  Plan('decouverte', 'Decouverte', 0, 100, 'Essayer la CAO par IA.', [
    'Mesure en direct, references normalisees',
    '100 jetons par mois : 2 a 4 pieces simples',
  ]),
  Plan('maker', 'Maker', 6.99, 250, 'Quelques pieces par mois.', [
    '250 jetons par mois : 6 a 10 pieces',
    '-10 % sur les recharges',
    'Export STL et STEP',
    'Impression directe sur Bambu Lab',
  ], rechargeOff: 10),
  Plan('pro', 'Pro', 19.99, 800, 'Concevoir sans compter.', [
    '800 jetons par mois : 20 a 30 pieces',
    '-20 % sur les recharges',
    'Tout Maker',
    'Recherche internet des references',
    'Les nouvelles versions de l\'IA en avant-premiere',
  ], best: true, rechargeOff: 20),
];

Plan planById(String? id) =>
    plans.firstWhere((p) => p.id == id, orElse: () => plans.first);

/// A recharge: jetons added once, kept until used (they do not expire at the end of the month).
class Recharge {
  const Recharge(this.jetons, this.priceEur, [this.tag]);
  final int jetons;
  final double priceEur;

  /// A ribbon on the offer ("Populaire"), or null.
  final String? tag;
}

/// Dearer per jeton than a subscription on purpose (100 jetons: 5 cents each, the biggest 3,5; Maker: 2,8, Pro: 2,5):
/// buying recharges without a plan must look worse than taking the plan, even for one month.
const recharges = [
  Recharge(100, 4.99),
  Recharge(300, 12.99),
  Recharge(500, 19.99, 'Populaire'),
  Recharge(1000, 34.99, 'Meilleur prix'),
];

/// The price of a recharge with the discount of [plan], to the cent.
double rechargePrice(Recharge r, Plan plan) =>
    (r.priceEur * (100 - plan.rechargeOff)).round() / 100;

/// "6,99 €".
String eur(double v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} \u20AC';

/// The jetons of this phone: the plan, what was used this month, the recharges left. The month starts again on the day
/// the plan was chosen; the monthly jetons are used first, then the recharges.
class Jetons extends ChangeNotifier {
  Jetons._();
  static final instance = Jetons._();

  static const _kPlan = 'jt_plan', _kStart = 'jt_start', _kUsed = 'jt_used', _kExtra = 'jt_extra';

  Plan plan = plans.first;
  DateTime start = DateTime.now();

  /// Monthly jetons used since [start], and recharge jetons left.
  int used = 0, extra = 0;
  bool _loaded = false;

  /// The clock, for the tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  int get monthlyLeft => math.max(0, plan.monthly - used);
  int get left => monthlyLeft + extra;
  bool get canSpend => left > 0;

  /// Share of the monthly jetons still there (1: full gauge).
  double get gauge => plan.monthly == 0 ? 0 : monthlyLeft / plan.monthly;

  /// Low: a recharge is offered (a tenth of the month or less, and no recharge left).
  bool get low => extra == 0 && monthlyLeft <= plan.monthly / 10;

  /// When the monthly jetons come back.
  DateTime get renews => _addMonth(start);

  static DateTime _addMonth(DateTime d) {
    final y = d.month == 12 ? d.year + 1 : d.year;
    final m = d.month == 12 ? 1 : d.month + 1;
    final last = DateTime(y, m + 1, 0).day;
    return DateTime(y, m, math.min(d.day, last), d.hour, d.minute);
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    plan = planById(p.getString(_kPlan));
    start = DateTime.tryParse(p.getString(_kStart) ?? '') ?? now();
    used = p.getInt(_kUsed) ?? 0;
    extra = p.getInt(_kExtra) ?? 0;
    _loaded = true;
    await _roll();
    notifyListeners();
  }

  Future<void> _ensure() async {
    if (!_loaded) await load();
    await _roll();
  }

  /// A new month: the monthly jetons are full again (the recharges stay).
  Future<void> _roll() async {
    var changed = false;
    while (!now().isBefore(renews)) {
      start = renews;
      used = 0;
      changed = true;
    }
    if (changed) await _save();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kPlan, plan.id);
    await p.setString(_kStart, start.toIso8601String());
    await p.setInt(_kUsed, used);
    await p.setInt(_kExtra, extra);
  }

  /// Takes [n] jetons: the monthly ones first, then the recharges. The answer that crosses the limit is still given:
  /// the balance stops at 0.
  Future<void> spend(int n) async {
    if (n <= 0) return;
    await _ensure();
    final fromMonth = math.min(n, monthlyLeft);
    used += fromMonth;
    extra = math.max(0, extra - (n - fromMonth));
    await _save();
    notifyListeners();
  }

  /// Chooses a plan (nothing is paid for now): its month starts today, full.
  Future<void> choose(Plan p) async {
    await _ensure();
    plan = p;
    start = now();
    used = 0;
    await _save();
    notifyListeners();
  }

  /// Adds a recharge (nothing is paid for now).
  Future<void> recharge(Recharge r) async {
    await _ensure();
    extra += r.jetons;
    await _save();
    notifyListeners();
  }

  /// Developer mode, to see what the user sees near the limit: the monthly jetons used, the recharges left.
  Future<void> setForTest({int? used, int? extra}) async {
    await _ensure();
    if (used != null) this.used = used.clamp(0, plan.monthly);
    if (extra != null) this.extra = math.max(0, extra);
    await _save();
    notifyListeners();
  }

  /// Developer mode: as if a new month had started.
  Future<void> newMonthForTest() async {
    await _ensure();
    start = now();
    used = 0;
    await _save();
    notifyListeners();
  }
}

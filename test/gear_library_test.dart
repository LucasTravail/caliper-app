import 'package:caliper_app/models/gear.dart';
import 'package:caliper_app/models/gear_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _helical = GearSpec(
    z: 25,
    mn: 2,
    beta: 20,
    faceWidth: 22,
    bore: 12,
    hubDia: 28,
    hubLen: 14,
    keyWidth: 4,
    keyTotal: 13.8);
const _spur = GearSpec(z: 18, mn: 2.5, faceWidth: 18, bore: 14);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
      'a gear survives being turned into JSON and back, keyway and hub included',
      () {
    final back = GearSpec.fromJson(_helical.toJson());
    expect(back.z, 25);
    expect(back.mn, 2);
    expect(back.beta, 20);
    expect(back.hasHub, isTrue);
    expect(back.hasKey, isTrue);
    expect(back.keyTotal, 13.8);
    expect(GearSpec.fromJson(_spur.toJson()).hubDia, isNull);
  });

  test('automatic names', () {
    expect(SavedGear.autoName(_helical), 'Helicoidal Z25 m2');
    expect(SavedGear.autoName(_spur), 'Droit Z18 m2.5');
  });

  test('save, list (newest first), rename, delete', () async {
    expect(await GearStore.load(), isEmpty);
    final a = await GearStore.save('Pignon moteur', _helical, source: 'photo');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final b = await GearStore.save('', _spur,
        source: 'classification'); // no name: made from the gear

    var all = await GearStore.load();
    expect(all.map((g) => g.name), ['Droit Z18 m2.5', 'Pignon moteur']);
    expect(all.last.source, 'photo');
    expect(all.last.spec.hasKey, isTrue);

    await GearStore.rename(a.id, '  Pignon de la perceuse ');
    await GearStore.rename(b.id, '   '); // an empty name changes nothing
    all = await GearStore.load();
    expect(all.map((g) => g.name),
        containsAll(['Pignon de la perceuse', 'Droit Z18 m2.5']));

    await GearStore.delete(a.id);
    all = await GearStore.load();
    expect(all.length, 1);
    expect(all.single.id, b.id);
  });

  test('a damaged entry is skipped instead of breaking the list', () async {
    SharedPreferences.setMockInitialValues({
      'saved_gears': ['pas du json', '{"id":"1"}'],
    });
    expect(await GearStore.load(), isEmpty);
    await GearStore.save('ok', _spur);
    expect((await GearStore.load()).length, 1);
  });
}

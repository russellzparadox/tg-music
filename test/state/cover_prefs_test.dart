import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/state/cover_prefs.dart';

void main() {
  test('auto-load covers is on by default', () async {
    SharedPreferences.setMockInitialValues({});
    await CoverAutoLoadPrefs.load();

    expect(CoverAutoLoadPrefs.current, isTrue);
  });

  test('a saved value is loaded back and changes are emitted', () async {
    SharedPreferences.setMockInitialValues({});
    await CoverAutoLoadPrefs.load();

    final changes = expectLater(CoverAutoLoadPrefs.changes, emits(false));
    await CoverAutoLoadPrefs.set(false);
    await changes;
    expect(CoverAutoLoadPrefs.current, isFalse);

    final saved = await SharedPreferences.getInstance();
    expect(saved.getBool('auto_load_covers'), isFalse);

    // A new session starts from the saved value.
    SharedPreferences.setMockInitialValues({'auto_load_covers': false});
    CoverAutoLoadPrefs.current = true;
    await CoverAutoLoadPrefs.load();
    expect(CoverAutoLoadPrefs.current, isFalse);
  });
}

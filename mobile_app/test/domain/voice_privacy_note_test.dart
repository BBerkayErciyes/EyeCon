import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/domain/localization/app_language.dart';
import 'package:mobile_app/domain/services/help_text.dart';

void main() {
  tearDown(() => L10n.current = AppLanguage.tr);

  test('voice privacy note says the audio may go to the cloud (TR and EN)', () {
    expect(voicePrivacyNote, contains('buluta'));

    L10n.current = AppLanguage.en;
    expect(voicePrivacyNote, contains('cloud'));
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rave_mobile/core/api.dart';
import 'package:rave_mobile/core/app_state.dart';
import 'package:rave_mobile/core/settings.dart';
import 'package:rave_mobile/core/theme.dart';
import 'package:rave_mobile/player/player.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rave_mobile/core/models.dart';
import 'package:rave_mobile/core/social_login.dart';
import 'package:rave_mobile/core/terms.dart';
import 'package:rave_mobile/widgets/terms.dart';

void main() {
  test('versi aktif: kosong/hilang = tanpa gerbang', () {
    expect(activeTermsVersion(null), isNull);
    expect(activeTermsVersion(const {}), isNull);
    expect(activeTermsVersion(const {'legal.terms_version': ''}), isNull);
    expect(activeTermsVersion(const {'legal.terms_version': '  '}), isNull);
    expect(activeTermsVersion(const {'legal.terms_version': 2}), isNull);
    expect(activeTermsVersion(const {'legal.terms_version': '2026-12'}), '2026-12');
  });

  test('gerbang: versi kosong tidak memblokir & tidak mengirim field; terisi wajib centang', () {
    expect(termsAllowSignIn(null, false), isTrue);
    expect(termsToSend(null, true), isNull);
    expect(termsAllowSignIn('v1', false), isFalse);
    expect(termsAllowSignIn('v1', true), isTrue);
    expect(termsToSend('v1', false), isNull);
    expect(termsToSend('v1', true), 'v1');
  });

  test('kode galat S&K dikenali; ApiError.code dari problem', () {
    expect(isTermsCode('TERMS_REQUIRED'), isTrue);
    expect(isTermsCode('TERMS_NOT_ACCEPTED'), isTrue);
    expect(isTermsCode('OTHER'), isFalse);
    expect(isTermsCode(null), isFalse);
    expect(ApiError(403, 'x', const {'code': 'TERMS_NOT_ACCEPTED'}).code, 'TERMS_NOT_ACCEPTED');
    expect(ApiError(400, 'x').code, isNull);
    expect(ApiError(400, 'x', const {'code': 'TERMS_REQUIRED', 'terms_version': 'v9'}).termsVersion, 'v9');
    expect(ApiError(400, 'x').termsVersion, isNull);
  });

  test('polling: 400 TERMS_REQUIRED membawa kode', () {
    final r = socialPollFromResponse(400, {'detail': 'Setujui S&K.', 'code': 'TERMS_REQUIRED'});
    expect((r.state, r.code), (SocialPollState.error, 'TERMS_REQUIRED'));
    expect(socialPollFromResponse(400, {'code': 'TERMS_REQUIRED', 'terms_version': 'v9'}).termsVersion, 'v9');
  });

  test('Me: kolom S&K dibaca; server lama = bawaan', () {
    final m = Me.fromJson({'id': 'u', 'terms_version': 'v2', 'terms_accepted_version': 'v1', 'terms_reaccept_required': true});
    expect((m.termsVersion, m.termsAcceptedVersion, m.termsReacceptRequired), ('v2', 'v1', true));
    expect(Me.fromJson(m.toJson()).termsReacceptRequired, isTrue);
    expect(Me.fromJson({'id': 'u'}).termsReacceptRequired, isFalse);
  });

  testWidgets('TermsCheckbox: ketuk mengubah nilai', (t) async {
    SharedPreferences.setMockInitialValues({'locale': 'id'});
    final settings = await Settings.load();
    final api = Api(settings);
    final app = AppState(settings, api, Player(api, settings), Likes(api));
    var v = false;
    await t.pumpWidget(App(
      state: app,
      child: MaterialApp(
        theme: Rave.dark,
        home: Scaffold(body: StatefulBuilder(builder: (c, set) => TermsCheckbox(value: v, version: '2026-12', server: 'https://x.test', onChanged: (x) => set(() => v = x)))),
      ),
    ));
    expect(find.textContaining('Ketentuan Layanan'), findsOneWidget);
    expect(find.textContaining('versi 2026-12', findRichText: true), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('terms-check')));
    await t.pump();
    expect(v, isTrue);
  });
}

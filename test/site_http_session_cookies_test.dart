import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streamred_android/services/site_http.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // Reset static cookie state between tests via clear + re-init.
    await SiteHttp.clearSessionCookies();
  });

  test('ingestSetCookieHeaders stores and clears session cookies', () async {
    await SiteHttp.ingestSetCookieHeaders([
      '.AspNetCore.Identity.Application=abc123; path=/; secure; httponly',
      '_basedflare_pow=should_ignore; path=/',
      'other=value; path=/',
    ]);

    expect(SiteHttp.hasSessionCookies, isTrue);
    final headers = SiteHttp.hubHeaders(accessToken: 'tok');
    expect(headers['Authorization'], 'Bearer tok');
    final cookie = headers['Cookie'] ?? '';
    expect(cookie.contains('.AspNetCore.Identity.Application=abc123'), isTrue);
    expect(cookie.contains('other=value'), isTrue);
    expect(cookie.contains('_basedflare_pow=should_ignore'), isFalse);

    await SiteHttp.ingestSetCookieHeaders([
      '.AspNetCore.Identity.Application=; path=/; max-age=0',
    ]);
    final after = SiteHttp.hubHeaders();
    final afterCookie = after['Cookie'] ?? '';
    expect(afterCookie.contains('.AspNetCore.Identity.Application='), isFalse);
    expect(afterCookie.contains('other=value'), isTrue);
  });
}

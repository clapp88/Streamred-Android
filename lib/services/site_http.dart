import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:argon2/argon2.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';

/// Handles the BasedFlare proof-of-work gate in front of 88streams.st.
///
/// Without a valid `_basedflare_pow` cookie every API call comes back empty,
/// which is why live streams, VOD, categories and messages all looked broken.
class SiteHttp {
  static const _prefsKey = 'basedflare_pow_cookie';
  static const _userAgent = '88Streams-Android/1.62';

  static String? _cookie;
  static bool _loaded = false;
  static Future<void>? _inflight;

  /// True after a cookie is available (may still be expired until refreshed).
  static bool get hasCookie => _cookie != null && _cookie!.isNotEmpty;

  static Future<void> init() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    _cookie = prefs.getString(_prefsKey);
    _loaded = true;
  }

  /// Solve the challenge up front so the first home-screen load succeeds.
  static Future<void> ensureAccess({bool force = false}) async {
    await init();
    if (!force && hasCookie) return;
    _inflight ??= _solveAndStore();
    try {
      await _inflight;
    } finally {
      _inflight = null;
    }
  }

  static Map<String, String> headers([Map<String, String>? base]) {
    final h = <String, String>{
      'Accept': 'application/json',
      'User-Agent': _userAgent,
      ...?base,
    };
    if (hasCookie) {
      final existing = h['Cookie'];
      h['Cookie'] = (existing == null || existing.isEmpty)
          ? _cookie!
          : '$existing; $_cookie';
    }
    return h;
  }

  /// Headers for thumbnails, avatars, and same-host media on 88streams.st.
  /// HLS mirrors (hls*.88streams.st) do not need the BasedFlare cookie.
  static Map<String, String> mediaHeaders(String url) {
    final h = <String, String>{'User-Agent': _userAgent};
    final host = Uri.tryParse(url)?.host ?? '';
    if (hasCookie && (host == '88streams.st' || host == 'www.88streams.st')) {
      h['Cookie'] = _cookie!;
    }
    return h;
  }

  /// Headers for SignalR negotiate + WebSocket upgrade. Omits Accept/JSON so
  /// the hub handshake is not treated like a REST call. [extraCookies] is
  /// merged into the Cookie header (e.g. chat_visitor_id).
  static Map<String, String> hubHeaders({Map<String, String>? extraCookies}) {
    final h = <String, String>{'User-Agent': _userAgent};
    final parts = <String>[];
    if (hasCookie) parts.add(_cookie!);
    if (extraCookies != null) {
      for (final e in extraCookies.entries) {
        if (e.key.isEmpty || e.value.isEmpty) continue;
        parts.add('${e.key}=${Uri.encodeComponent(e.value)}');
      }
    }
    if (parts.isNotEmpty) h['Cookie'] = parts.join('; ');
    return h;
  }

  static bool looksLikeChallenge(http.Response res) {
    if (res.statusCode == 403 || res.statusCode == 429 || res.statusCode == 503) {
      final body = res.body;
      return body.contains('"pow"') ||
          body.contains('"ch"') ||
          body.toLowerCase().contains('basedflare');
    }
    final loc = res.headers['location'] ?? '';
    return loc.contains('basedflare');
  }

  static Future<http.Response> get(
    Uri uri, {
    Map<String, String>? headers,
  }) =>
      _send('GET', uri, headers: headers);

  static Future<http.Response> post(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) =>
      _send('POST', uri, headers: headers, body: body);

  static Future<http.Response> put(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) =>
      _send('PUT', uri, headers: headers, body: body);

  static Future<http.Response> delete(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) =>
      _send('DELETE', uri, headers: headers, body: body);

  static Future<http.Response> send(http.BaseRequest request) async {
    await init();
    final merged = headers(Map<String, String>.from(request.headers));
    request.headers
      ..clear()
      ..addAll(merged);
    final client = http.Client();
    try {
      var streamed = await client.send(request).timeout(const Duration(seconds: 25));
      var res = await http.Response.fromStream(streamed);
      if (looksLikeChallenge(res)) {
        await ensureAccess(force: true);
        final retry = http.Request(request.method, request.url)
          ..headers.addAll(headers(Map<String, String>.from(request.headers)));
        if (request is http.Request && request.bodyBytes.isNotEmpty) {
          retry.bodyBytes = request.bodyBytes;
        }
        streamed = await client.send(retry).timeout(const Duration(seconds: 25));
        res = await http.Response.fromStream(streamed);
      }
      return res;
    } finally {
      client.close();
    }
  }

  static Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    await init();
    Future<http.Response> once() {
      final h = SiteHttp.headers(headers);
      switch (method) {
        case 'POST':
          return http.post(uri, headers: h, body: body);
        case 'PUT':
          return http.put(uri, headers: h, body: body);
        case 'DELETE':
          return http.delete(uri, headers: h, body: body);
        default:
          return http.get(uri, headers: h);
      }
    }

    var res = await once().timeout(const Duration(seconds: 25));
    if (looksLikeChallenge(res)) {
      await ensureAccess(force: true);
      res = await once().timeout(const Duration(seconds: 25));
    }
    return res;
  }

  static Future<void> _solveAndStore() async {
    final challenge = await _fetchChallenge();
    if (challenge.captcha) {
      throw StateError(
          '88streams.st is asking for a captcha right now. Open the website once in a browser, then reopen the app.');
    }
    final solution = await compute(_solvePowIsolate, challenge.toMap());
    final cookie = await _submitSolution(solution);
    if (cookie == null || cookie.isEmpty) {
      throw StateError('Could not verify the connection to 88streams.st.');
    }
    _cookie = cookie;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, cookie);
    debugPrint('BasedFlare cookie stored');
  }

  static Future<_Challenge> _fetchChallenge() async {
    final client = HttpClient();
    try {
      final req = await client
          .getUrl(Uri.parse('${ApiService.baseUrl}/.basedflare/bot-check'));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await res.transform(utf8.decoder).join();
      final data = jsonDecode(body);
      if (data is! Map) {
        throw StateError('Unexpected challenge response from 88streams.st.');
      }
      final ch = data['ch']?.toString() ?? '';
      final pow = data['pow']?.toString() ?? '';
      final captcha = data['ca'] == true;
      if (ch.isEmpty || pow.isEmpty) {
        throw StateError('Missing proof-of-work challenge from 88streams.st.');
      }
      final parts = pow.split('#');
      if (parts.length < 4) {
        throw StateError('Unsupported proof-of-work format: $pow');
      }
      return _Challenge(
        ch: ch,
        algorithm: parts[0],
        difficulty: int.parse(parts[1]),
        timeCost: int.parse(parts[2]),
        memoryKb: int.parse(parts[3]),
        captcha: captcha,
      );
    } finally {
      client.close();
    }
  }

  static Future<String?> _submitSolution(String solution) async {
    final client = HttpClient();
    try {
      final req = await client
          .postUrl(Uri.parse('${ApiService.baseUrl}/.basedflare/bot-check'));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.contentTypeHeader,
          'application/x-www-form-urlencoded');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      req.write('pow_response=${Uri.encodeQueryComponent(solution)}');
      final res = await req.close().timeout(const Duration(seconds: 20));
      // BasedFlare sends "Secure=true", which Dart's Cookie parser rejects, so
      // read the raw Set-Cookie header instead of response.cookies.
      final raw = res.headers['set-cookie'];
      if (raw != null) {
        for (final line in raw) {
          final match = RegExp(r'_basedflare_pow=([^;]+)').firstMatch(line);
          if (match != null) {
            await res.drain();
            return '_basedflare_pow=${match.group(1)}';
          }
        }
      }
      final body = await res.transform(utf8.decoder).join();
      debugPrint('BasedFlare submit failed (${res.statusCode}): $body');
      return null;
    } finally {
      client.close();
    }
  }
}

class _Challenge {
  _Challenge({
    required this.ch,
    required this.algorithm,
    required this.difficulty,
    required this.timeCost,
    required this.memoryKb,
    required this.captcha,
  });

  final String ch;
  final String algorithm;
  final int difficulty;
  final int timeCost;
  final int memoryKb;
  final bool captcha;

  Map<String, dynamic> toMap() => {
        'ch': ch,
        'algorithm': algorithm,
        'difficulty': difficulty,
        'timeCost': timeCost,
        'memoryKb': memoryKb,
      };
}

/// Runs on a background isolate via [compute].
String _solvePowIsolate(Map<String, dynamic> raw) {
  final ch = raw['ch'] as String;
  final algorithm = raw['algorithm'] as String;
  final difficulty = raw['difficulty'] as int;
  final timeCost = raw['timeCost'] as int;
  final memoryKb = raw['memoryKb'] as int;

  if (!algorithm.toLowerCase().startsWith('argon2')) {
    throw StateError('Unsupported proof-of-work algorithm: $algorithm');
  }

  final parts = ch.split('#');
  if (parts.length < 4) {
    throw StateError('Invalid challenge: $ch');
  }
  final h1 = parts[0];
  final h2 = parts[1];
  final ts = parts[2];
  final h3 = parts[3];
  final prefix = '0' * difficulty;
  final salt = Uint8List.fromList(h1.codeUnits);

  final params = Argon2Parameters(
    Argon2Parameters.ARGON2_id,
    salt,
    iterations: timeCost,
    memory: memoryKb,
    lanes: 1,
    version: Argon2Parameters.ARGON2_VERSION_13,
  );
  final gen = Argon2BytesGenerator()..init(params);
  final out = Uint8List(32);

  var nonce = 0;
  while (true) {
    final password = Uint8List.fromList('$h2$nonce'.codeUnits);
    gen.generateBytes(password, out, 0, out.length);
    final hex = out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    if (hex.startsWith(prefix)) {
      return '$h1#$h2#$ts#$h3#$nonce';
    }
    nonce++;
  }
}

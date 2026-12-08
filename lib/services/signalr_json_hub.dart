import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api_service.dart';
import 'site_http.dart';

typedef HubHandler = void Function(List<Object?>? args);

/// Minimal SignalR JSON protocol client that negotiates and upgrades through
/// [SiteHttp] / `dart:io`, so BasedFlare cookies survive the handshake.
///
/// `signalr_netcore`'s built-in HTTP client surfaces BasedFlare `302 Found`
/// bot-check redirects as failures and does not reuse SiteHttp's cookie
/// refresh path — which is why live chat stayed broken after REST was fixed.
class SignalRJsonHub {
  SignalRJsonHub({
    this.hubPath = '/ws/chat',
    this.userAgent,
  });

  final String hubPath;
  final String? userAgent;

  WebSocket? _ws;
  StreamSubscription? _sub;
  final StringBuffer _buffer = StringBuffer();
  final Map<String, List<HubHandler>> _handlers = {};
  final Map<String, Completer<Object?>> _pending = {};
  int _nextId = 1;
  bool _stopping = false;
  bool _handshaken = false;
  Completer<void>? _handshakeDone;

  bool get isConnected =>
      _handshaken && _ws != null && _ws!.readyState == WebSocket.open;

  void on(String method, HubHandler handler) {
    _handlers.putIfAbsent(method, () => []).add(handler);
    // Website/app event names vary in casing.
    if (method.isNotEmpty) {
      final alt = method.substring(0, 1).toLowerCase() + method.substring(1);
      if (alt != method) {
        _handlers.putIfAbsent(alt, () => []).add(handler);
      }
    }
  }

  Future<void> start({
    String? accessToken,
    Map<String, String>? extraCookies,
  }) async {
    await stop();
    _stopping = false;

    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await SiteHttp.ensureAccess(force: attempt > 0);
        final token = await _negotiate(
          accessToken: accessToken,
          extraCookies: extraCookies,
        );
        await _openSocket(
          connectionToken: token,
          accessToken: accessToken,
          extraCookies: extraCookies,
        );
        await _handshake();
        lastError = null;
        break;
      } catch (e) {
        lastError = e;
        debugPrint('SignalRJsonHub start attempt ${attempt + 1} failed: $e');
        await stop();
      }
    }
    if (lastError != null) throw lastError;
  }

  Future<Object?> invoke(String target, {List<Object?>? args}) async {
    final ws = _ws;
    if (!isConnected || ws == null) {
      throw StateError('Chat hub is not connected.');
    }
    final id = '${_nextId++}';
    final completer = Completer<Object?>();
    _pending[id] = completer;
    final payload = <String, dynamic>{
      'type': 1,
      'invocationId': id,
      'target': target,
      'arguments': args ?? const <Object?>[],
    };
    ws.add('${jsonEncode(payload)}\x1e');
    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _pending.remove(id);
        throw TimeoutException('Hub invoke timed out: $target');
      },
    );
  }

  Future<void> stop() async {
    _stopping = true;
    _handshaken = false;
    final ws = _ws;
    _ws = null;
    await _sub?.cancel();
    _sub = null;
    _buffer.clear();
    final handshake = _handshakeDone;
    _handshakeDone = null;
    if (handshake != null && !handshake.isCompleted) {
      handshake.completeError(StateError('Hub disconnected'));
    }
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('Hub disconnected'));
    }
    _pending.clear();
    try {
      await ws?.close();
    } catch (_) {}
  }

  Future<String> _negotiate({
    String? accessToken,
    Map<String, String>? extraCookies,
  }) async {
    final query = <String, String>{'negotiateVersion': '1'};
    if (accessToken != null && accessToken.isNotEmpty) {
      query['access_token'] = accessToken;
    }
    final uri = Uri.parse('${ApiService.baseUrl}$hubPath/negotiate')
        .replace(queryParameters: query);

    Future<HttpClientResponse> once() async {
      final client = HttpClient();
      try {
        final req = await client.postUrl(uri);
        req.followRedirects = false;
        final headers = SiteHttp.hubHeaders(
          extraCookies: extraCookies,
          accessToken: accessToken,
        );
        if (userAgent != null) headers['User-Agent'] = userAgent!;
        headers.forEach(req.headers.set);
        return await req.close().timeout(const Duration(seconds: 20));
      } finally {
        client.close(force: true);
      }
    }

    var res = await once();
    if (_responseLooksLikeChallenge(res)) {
      await res.drain();
      await SiteHttp.ensureAccess(force: true);
      res = await once();
    }

    final status = res.statusCode;
    final body = await res.transform(utf8.decoder).join();
    if (status < 200 || status >= 300) {
      final loc = res.headers.value(HttpHeaders.locationHeader);
      throw HttpException(
        'Negotiate failed ($status${loc != null ? ': $loc' : ''}): '
        '${body.isEmpty ? res.reasonPhrase : body}',
        uri: uri,
      );
    }

    final decoded = jsonDecode(body);
    if (decoded is! Map) {
      throw StateError('Unexpected negotiate response: $body');
    }
    final token = decoded['connectionToken']?.toString() ??
        decoded['connectionId']?.toString();
    if (token == null || token.isEmpty) {
      throw StateError('Negotiate response missing connection token.');
    }
    return token;
  }

  Future<void> _openSocket({
    required String connectionToken,
    String? accessToken,
    Map<String, String>? extraCookies,
  }) async {
    final query = <String, String>{'id': connectionToken};
    if (accessToken != null && accessToken.isNotEmpty) {
      query['access_token'] = accessToken;
    }
    final uri = Uri.parse('${ApiService.baseUrl}$hubPath')
        .replace(scheme: 'wss', queryParameters: query);

    final headers = SiteHttp.hubHeaders(
      extraCookies: extraCookies,
      accessToken: accessToken,
    );
    if (userAgent != null) headers['User-Agent'] = userAgent!;

    try {
      final ws = await WebSocket.connect(uri.toString(), headers: headers)
          .timeout(const Duration(seconds: 20));
      _ws = ws;
      _handshaken = false;
      _handshakeDone = Completer<void>();
      _sub = ws.listen(
        _onData,
        onError: (Object e) {
          debugPrint('SignalRJsonHub socket error: $e');
          final hs = _handshakeDone;
          if (hs != null && !hs.isCompleted) hs.completeError(e);
          _failPending(e);
        },
        onDone: () {
          if (!_stopping) debugPrint('SignalRJsonHub socket closed');
          final hs = _handshakeDone;
          if (hs != null && !hs.isCompleted) {
            hs.completeError(StateError('Socket closed during handshake'));
          }
          _failPending(StateError('Hub socket closed'));
        },
        cancelOnError: true,
      );
    } on WebSocketException catch (e) {
      throw HttpException('WebSocket upgrade failed: $e', uri: uri);
    }
  }

  Future<void> _handshake() async {
    final ws = _ws;
    final done = _handshakeDone;
    if (ws == null || done == null) {
      throw StateError('No websocket for handshake');
    }
    ws.add('{"protocol":"json","version":1}\x1e');
    await done.future.timeout(const Duration(seconds: 15));
    _handshaken = true;
  }

  void _onData(dynamic data) {
    final chunk = data is String ? data : utf8.decode(data as List<int>);
    _buffer.write(chunk);
    var text = _buffer.toString();
    var sep = text.indexOf('\x1e');
    while (sep >= 0) {
      final record = text.substring(0, sep);
      text = text.substring(sep + 1);
      if (record.isNotEmpty) _handleRecord(record);
      sep = text.indexOf('\x1e');
    }
    _buffer
      ..clear()
      ..write(text);
  }

  void _handleRecord(String record) {
    // Handshake response is `{}` (optionally with error).
    if (!_handshaken) {
      final hs = _handshakeDone;
      try {
        final decoded = jsonDecode(record);
        if (decoded is Map && decoded['error'] != null) {
          hs?.completeError(StateError('Handshake error: ${decoded['error']}'));
          return;
        }
      } catch (_) {
        // Non-JSON handshake failure — still complete and let callers decide.
      }
      if (hs != null && !hs.isCompleted) hs.complete();
      // If the server already pipelined hub frames after handshake in the same
      // TCP read, they arrive as later records in this buffer loop.
      if (_handshakeDone != null) {
        // Mark handshaken early so subsequent records in this same chunk are
        // dispatched as hub messages.
        _handshaken = true;
      }
      return;
    }

    Map<String, dynamic>? obj;
    try {
      final decoded = jsonDecode(record);
      if (decoded is Map<String, dynamic>) {
        obj = decoded;
      } else if (decoded is Map) {
        obj = Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      debugPrint('SignalRJsonHub bad record: $e');
      return;
    }
    if (obj == null) return;

    final type = obj['type'];
    if (type == 6) {
      _ws?.add('{"type":6}\x1e');
      return;
    }
    if (type == 7) {
      final err = obj['error']?.toString();
      _failPending(StateError(err ?? 'Hub closed'));
      return;
    }
    if (type == 3) {
      final id = obj['invocationId']?.toString();
      if (id != null) {
        final c = _pending.remove(id);
        if (c != null && !c.isCompleted) {
          if (obj['error'] != null) {
            c.completeError(StateError(obj['error'].toString()));
          } else {
            c.complete(obj['result']);
          }
        }
      }
      return;
    }
    if (type == 1) {
      final target = obj['target']?.toString();
      if (target == null || target.isEmpty) return;
      final rawArgs = obj['arguments'];
      final args = rawArgs is List ? rawArgs.cast<Object?>() : null;
      final lower = target.substring(0, 1).toLowerCase() + target.substring(1);
      final handlers = _handlers[target] ?? _handlers[lower];
      if (handlers == null) return;
      for (final h in List<HubHandler>.from(handlers)) {
        try {
          h(args);
        } catch (e) {
          debugPrint('SignalRJsonHub handler error ($target): $e');
        }
      }
    }
  }

  void _failPending(Object error) {
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(error);
    }
    _pending.clear();
  }

  static bool _responseLooksLikeChallenge(HttpClientResponse res) {
    if (res.statusCode == 302 ||
        res.statusCode == 403 ||
        res.statusCode == 429 ||
        res.statusCode == 503) {
      final loc = res.headers.value(HttpHeaders.locationHeader) ?? '';
      if (loc.contains('basedflare') || res.statusCode == 302) return true;
    }
    return false;
  }
}

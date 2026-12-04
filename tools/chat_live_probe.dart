// Live chat probe: BasedFlare PoW + SignalR JSON over dart:io.
// Run: dart run tools/chat_live_probe.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:argon2/argon2.dart';

const base = 'https://88streams.st';
const ua = '88Streams-Android/1.63-probe';

Future<String> solvePow() async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse('$base/.basedflare/bot-check'));
    req.followRedirects = false;
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    req.headers.set(HttpHeaders.userAgentHeader, ua);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    final data = jsonDecode(body) as Map;
    if (data['ca'] == true) throw StateError('captcha required');
    final ch = data['ch'] as String;
    final pow = (data['pow'] as String).split('#');
    final difficulty = int.parse(pow[1]);
    final timeCost = int.parse(pow[2]);
    final memoryKb = int.parse(pow[3]);
    final parts = ch.split('#');
    final h1 = parts[0], h2 = parts[1], ts = parts[2], h3 = parts[3];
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
      gen.generateBytes(Uint8List.fromList('$h2$nonce'.codeUnits), out, 0, out.length);
      final hex = out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      if (hex.startsWith(prefix)) {
        final solution = '$h1#$h2#$ts#$h3#$nonce';
        final post = await client.postUrl(Uri.parse('$base/.basedflare/bot-check'));
        post.followRedirects = false;
        post.headers.set(HttpHeaders.contentTypeHeader, 'application/x-www-form-urlencoded');
        post.headers.set(HttpHeaders.acceptHeader, 'application/json');
        post.headers.set(HttpHeaders.userAgentHeader, ua);
        post.write('pow_response=${Uri.encodeQueryComponent(solution)}');
        final submitted = await post.close();
        for (final line in submitted.headers['set-cookie'] ?? const <String>[]) {
          final m = RegExp(r'_basedflare_pow=([^;]+)').firstMatch(line);
          if (m != null) {
            await submitted.drain();
            return '_basedflare_pow=${m.group(1)}';
          }
        }
        final err = await submitted.transform(utf8.decoder).join();
        throw StateError('submit failed ${submitted.statusCode}: $err');
      }
      nonce++;
    }
  } finally {
    client.close();
  }
}

Future<void> main() async {
  stdout.writeln('Solving BasedFlare…');
  final cookie = await solvePow();
  stdout.writeln('Cookie OK');

  final client = HttpClient();
  try {
    final streamsReq = await client.getUrl(Uri.parse('$base/api/streams?live=true'));
    streamsReq.headers.set(HttpHeaders.userAgentHeader, ua);
    streamsReq.headers.set(HttpHeaders.cookieHeader, cookie);
    streamsReq.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final streamsRes = await streamsReq.close();
    final streamsBody = await streamsRes.transform(utf8.decoder).join();
    final data = (jsonDecode(streamsBody) as Map)['data'] as List;
    if (data.isEmpty) throw StateError('no live streams');
    final nanoId = (data.first as Map)['nanoId'] as String;
    stdout.writeln('Live stream $nanoId');

    // Negotiate WITHOUT following redirects — same as app transport.
    final negUri = Uri.parse('$base/ws/chat/negotiate?negotiateVersion=1');
    final negReq = await client.postUrl(negUri);
    negReq.followRedirects = false;
    negReq.headers.set(HttpHeaders.userAgentHeader, ua);
    negReq.headers.set(HttpHeaders.cookieHeader, '$cookie; chat_visitor_id=v_probe');
    final negRes = await negReq.close();
    final negBody = await negRes.transform(utf8.decoder).join();
    stdout.writeln('Negotiate ${negRes.statusCode}');
    if (negRes.statusCode != 200) {
      throw StateError('negotiate failed: ${negRes.statusCode} ${negRes.headers.value('location')} $negBody');
    }
    final token = (jsonDecode(negBody) as Map)['connectionToken'] as String;

    final wsUri = Uri.parse('$base/ws/chat').replace(scheme: 'wss', queryParameters: {'id': token});
    final ws = await WebSocket.connect(wsUri.toString(), headers: {
      'User-Agent': ua,
      'Cookie': '$cookie; chat_visitor_id=v_probe',
    });
    stdout.writeln('WS connected');

    String? room;
    int? historyLen;
    final handshake = Completer<void>();
    var handshaken = false;
    final buf = StringBuffer();

    ws.listen((data) {
      buf.write(data is String ? data : utf8.decode(data as List<int>));
      var text = buf.toString();
      var sep = text.indexOf('\x1e');
      while (sep >= 0) {
        final record = text.substring(0, sep);
        text = text.substring(sep + 1);
        if (record.isEmpty) {
          sep = text.indexOf('\x1e');
          continue;
        }
        if (!handshaken) {
          handshaken = true;
          if (!handshake.isCompleted) handshake.complete();
        } else {
          final obj = jsonDecode(record) as Map;
          if (obj['type'] == 6) {
            ws.add('{"type":6}\x1e');
          } else if (obj['type'] == 1) {
            final target = obj['target'];
            final args = obj['arguments'] as List?;
            stdout.writeln('event $target');
            if (target == 'RoomInfo' && args != null && args.isNotEmpty) {
              room = (args[0] as Map)['streamNanoId']?.toString();
            }
            if (target == 'ChatHistory' && args != null && args.isNotEmpty) {
              historyLen = (args[0] as List).length;
            }
          } else if (obj['type'] == 3) {
            stdout.writeln('completion ${obj['invocationId']} error=${obj['error']}');
          }
        }
        sep = text.indexOf('\x1e');
      }
      buf
        ..clear()
        ..write(text);
    });

    ws.add('{"protocol":"json","version":1}\x1e');
    await handshake.future.timeout(const Duration(seconds: 10));
    stdout.writeln('Handshake OK');
    ws.add('${jsonEncode({
      'type': 1,
      'invocationId': '1',
      'target': 'JoinChat',
      'arguments': [nanoId],
    })}\x1e');

    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(deadline) && (room == null || historyLen == null)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await ws.close();

    stdout.writeln('room=$room historyLen=$historyLen');
    if (room != nanoId) {
      stderr.writeln('FAIL: RoomInfo mismatch');
      exit(2);
    }
    if (historyLen == null) {
      stderr.writeln('FAIL: no ChatHistory');
      exit(3);
    }
    stdout.writeln('PASS');
  } finally {
    client.close();
  }
}

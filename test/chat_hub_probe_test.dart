import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streamred_android/services/api_service.dart';
import 'package:streamred_android/services/signalr_json_hub.dart';
import 'package:streamred_android/services/site_http.dart';

/// Live probe against 88streams.st using the app's custom SignalR transport.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Flutter's test binding mocks HttpClient (always 400). Restore real IO
  // without recursing through HttpOverrides.
  HttpOverrides.global = _RealHttpOverrides();

  test('custom SignalR transport joins live chat over BasedFlare', () async {
    SharedPreferences.setMockInitialValues({});
    await SiteHttp.ensureAccess(force: true);
    expect(SiteHttp.hasCookie, isTrue, reason: 'BasedFlare cookie required');

    final liveRes = await SiteHttp.get(
      Uri.parse('${ApiService.baseUrl}/api/streams?live=true'),
    );
    expect(liveRes.statusCode, 200);
    final decoded = jsonDecode(liveRes.body);
    final list = decoded is Map ? decoded['data'] : decoded;
    expect(list, isA<List>());
    expect((list as List).isNotEmpty, isTrue, reason: 'need a live stream');
    final nanoId = (list.first as Map)['nanoId']?.toString();
    expect(nanoId, isNotNull);

    String? roomStream;
    int historyCount = -1;
    Map<String, dynamic>? sendError;
    final hub = SignalRJsonHub(hubPath: '/ws/chat');
    hub.on('RoomInfo', (args) {
      final info = args != null && args.isNotEmpty ? args[0] : null;
      if (info is Map) {
        roomStream = info['streamNanoId']?.toString();
      }
    });
    hub.on('ChatHistory', (args) {
      final raw = args != null && args.isNotEmpty ? args[0] : null;
      if (raw is List) historyCount = raw.length;
    });
    hub.on('Error', (args) {
      final raw = args != null && args.isNotEmpty ? args[0] : null;
      if (raw is Map) sendError = Map<String, dynamic>.from(raw);
    });

    await hub.start(extraCookies: {'chat_visitor_id': 'v_probe_test'});
    await hub.invoke('JoinChat', args: [nanoId]);

    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(deadline) &&
        (roomStream == null || historyCount < 0)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    expect(hub.isConnected, isTrue);
    expect(roomStream, nanoId);
    expect(historyCount >= 0, isTrue,
        reason: 'expected ChatHistory (even if empty)');

    // Anonymous SendMessage completes the invoke, then pushes Error.
    // The app must treat that Error as a failed send (not clear the input).
    await hub.invoke('SendMessage', args: [nanoId, 'probe should not post']);
    final errDeadline = DateTime.now().add(const Duration(seconds: 2));
    while (DateTime.now().isBefore(errDeadline) && sendError == null) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(sendError, isNotNull,
        reason: 'anonymous SendMessage should emit hub Error');
    expect(sendError!['code']?.toString(), 'NOT_AUTHENTICATED');

    await hub.stop();
  }, timeout: const Timeout(Duration(minutes: 2)));
}

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      return HttpClient(context: context);
    } finally {
      HttpOverrides.global = previous is HttpOverrides ? previous : this;
    }
  }
}

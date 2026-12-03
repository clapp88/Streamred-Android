import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signalr_netcore/ihub_protocol.dart';
import 'package:signalr_netcore/signalr_client.dart';

import 'site_http.dart';

class ChatService extends ChangeNotifier {
  HubConnection? connection;
  List<Map<String, dynamic>> messages = [];
  final Set<String> _seen = {};
  bool connected = false;
  bool connecting = false;
  String? error;
  int viewerCount = 0;
  String ticker = '';
  String? _streamId;
  String? _accessToken;

  // Keeps messages per stream while the app is running
  static final Map<String, List<Map<String, dynamic>>> _cache = {};
  static const _visitorKey = 'chat_visitor_id';

  /// Connect to live chat. [accessToken] is optional for reading history and
  /// live messages; sending still requires a logged-in token.
  Future<void> connect(String streamNanoId, {String? accessToken}) async {
    await disconnect();
    error = null;
    connected = false;
    connecting = true;
    _streamId = streamNanoId;
    _accessToken = accessToken;
    notifyListeners();

    messages = List<Map<String, dynamic>>.from(_cache[streamNanoId] ?? []);
    _seen
      ..clear()
      ..addAll(messages.map((m) => m['key']?.toString() ?? '').where((k) => k.isNotEmpty));
    notifyListeners();

    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await SiteHttp.ensureAccess(force: attempt > 0);
        await _startHub(streamNanoId, accessToken);
        lastError = null;
        break;
      } catch (e) {
        lastError = e;
        debugPrint('Chat connect attempt ${attempt + 1} failed: $e');
        await disconnect();
      }
    }

    connecting = false;
    if (lastError != null) {
      error = 'Could not connect to chat. Pull to refresh or reopen the stream.';
      connected = false;
      notifyListeners();
      return;
    }
    error = null;
    connected = true;
    notifyListeners();
  }

  Future<void> _startHub(String streamNanoId, String? accessToken) async {
    final visitor = await _visitorId();
    final hubUrl = accessToken != null && accessToken.isNotEmpty
        ? 'https://88streams.st/ws/chat?access_token=${Uri.encodeComponent(accessToken)}'
        : 'https://88streams.st/ws/chat';

    final cookieHeaders = MessageHeaders();
    for (final e in SiteHttp.hubHeaders(extraCookies: {
      'chat_visitor_id': visitor,
    }).entries) {
      cookieHeaders.setHeaderValue(e.key, e.value);
    }

    connection = HubConnectionBuilder()
        .withUrl(
          hubUrl,
          options: HttpConnectionOptions(
            headers: cookieHeaders,
            accessTokenFactory: accessToken != null && accessToken.isNotEmpty
                ? () async => accessToken
                : null,
            // Negotiate must succeed; default 2s is tight on mobile.
            requestTimeout: 15000,
          ),
        )
        .withAutomaticReconnect(retryDelays: [0, 2000, 5000, 10000])
        .build();

    connection!.on('ReceiveMessage', (args) => _handlePayload(args, streamNanoId));
    connection!.on('receiveMessage', (args) => _handlePayload(args, streamNanoId));
    connection!.on('ChatHistory', (args) => _handleHistory(args, streamNanoId));
    connection!.on('chatHistory', (args) => _handleHistory(args, streamNanoId));

    connection!.on('ViewerCountUpdated', (args) {
      if (args != null && args.isNotEmpty) {
        final v = args[0];
        viewerCount = v is num ? v.toInt() : int.tryParse('$v') ?? viewerCount;
        notifyListeners();
      }
    });

    connection!.on('TickerUpdated', (args) {
      if (args != null && args.isNotEmpty) {
        final data = args[0];
        if (data is Map) {
          ticker = (data['message'] ?? data['tickerMessage'])?.toString() ?? '';
        } else if (data != null) {
          ticker = data.toString();
        }
        notifyListeners();
      }
    });

    connection!.on('RoomInfo', (args) {
      if (args != null && args.isNotEmpty) {
        final info = args[0];
        if (info is Map) {
          ticker = info['tickerMessage']?.toString() ?? ticker;
          final vc = info['viewerCount'];
          if (vc is num) viewerCount = vc.toInt();
        }
        notifyListeners();
      }
    });

    connection!.on('Error', (args) {
      if (args != null && args.isNotEmpty) {
        final data = args[0];
        if (data is Map) {
          error = (data['message'] ?? data['code'])?.toString() ?? 'Chat error';
        } else {
          error = data?.toString();
        }
        notifyListeners();
      }
    });

    connection!.onreconnected(({connectionId}) async {
      final id = _streamId;
      if (id == null) return;
      try {
        await connection?.invoke('JoinChat', args: [id]);
        connected = true;
        error = null;
        notifyListeners();
      } catch (e) {
        debugPrint('Chat rejoin failed: $e');
      }
    });

    await connection!.start();
    await connection!.invoke('JoinChat', args: [streamNanoId]);
  }

  static Future<String> _visitorId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_visitorKey);
    if (id == null || id.isEmpty) {
      id = 'v${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
          '${DateTime.now().microsecond.toRadixString(36)}';
      await prefs.setString(_visitorKey, id);
    }
    return id;
  }

  void _handleHistory(List<Object?>? args, String streamNanoId) {
    if (args == null || args.isEmpty) return;
    final raw = args[0];
    if (raw is! List) {
      _handlePayload(args, streamNanoId);
      return;
    }
    messages = [];
    _seen.clear();
    for (final item in raw) {
      if (item is Map) {
        _addMessage(Map<String, dynamic>.from(item), streamNanoId, notify: false);
      }
    }
    _cache[streamNanoId] = List<Map<String, dynamic>>.from(messages);
    notifyListeners();
  }

  void _handlePayload(List<Object?>? args, String streamNanoId) {
    if (args == null || args.isEmpty) return;
    final raw = args[0];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          _addMessage(Map<String, dynamic>.from(item), streamNanoId, notify: false);
        }
      }
      _cache[streamNanoId] = List<Map<String, dynamic>>.from(messages);
      notifyListeners();
      return;
    }
    if (raw is Map) {
      _addMessage(Map<String, dynamic>.from(raw), streamNanoId);
    }
  }

  void _addMessage(Map<String, dynamic> msg, String streamNanoId, {bool notify = true}) {
    if (msg.isEmpty) return;

    final username =
        (msg['displayName'] ?? msg['username'] ?? msg['user'] ?? 'User').toString();
    final content = (msg['content'] ?? msg['message'] ?? '').toString();
    if (content.isEmpty && msg['stickerUrl'] == null) return;
    final id = (msg['id'] ?? msg['messageId'] ?? '').toString();
    final sticker = msg['stickerUrl']?.toString();

    final key = id.isNotEmpty
        ? id
        : '$username|${content.isNotEmpty ? content : sticker}|${msg['timestamp'] ?? ''}';
    if (_seen.contains(key)) return;
    _seen.add(key);
    if (_seen.length > 400) _seen.remove(_seen.first);

    DateTime? ts;
    final rawTs = msg['timestamp'];
    if (rawTs is String) ts = DateTime.tryParse(rawTs)?.toLocal();
    if (rawTs is num) {
      ts = DateTime.fromMillisecondsSinceEpoch(rawTs.toInt(), isUtc: true).toLocal();
    }

    final entry = {
      'key': key,
      'username': username,
      'content': content.isNotEmpty ? content : (sticker != null ? '[sticker]' : ''),
      'isBroadcaster': msg['isBroadcaster'] == true,
      'isModerator': msg['isModerator'] == true,
      'isVip': msg['isVip'] == true || msg['vip'] == true || msg['isVIP'] == true,
      'timestamp': (ts ?? DateTime.now()).millisecondsSinceEpoch,
    };

    messages.add(entry);
    if (messages.length > 200) messages.removeAt(0);
    _cache[streamNanoId] = List<Map<String, dynamic>>.from(messages);
    if (notify) notifyListeners();
  }

  Future<bool> send(String streamNanoId, String message) async {
    final text = message.trim();
    if (text.isEmpty) return false;
    if (_accessToken == null || _accessToken!.isEmpty) {
      error = 'Log in to send chat messages.';
      notifyListeners();
      return false;
    }
    if (connection == null || !connected) {
      error = 'Chat is not connected yet.';
      notifyListeners();
      return false;
    }
    try {
      await connection!.invoke('SendMessage', args: [streamNanoId, text]);
      error = null;
      notifyListeners();
      return true;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('NOT_AUTHENTICATED')) {
        error = 'Log in to send chat messages.';
      } else {
        error = 'Could not send message.';
      }
      notifyListeners();
      return false;
    }
  }

  Future<void> disconnect() async {
    final id = _streamId;
    final hub = connection;
    connection = null;
    connected = false;
    connecting = false;
    try {
      if (hub != null && id != null) {
        try {
          await hub.invoke('LeaveChat', args: [id]);
        } catch (_) {}
      }
      await hub?.stop();
    } catch (_) {}
  }
}

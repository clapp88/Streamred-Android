import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'signalr_json_hub.dart';
import 'site_http.dart';

class ChatService extends ChangeNotifier {
  SignalRJsonHub? connection;
  List<Map<String, dynamic>> messages = [];
  final Set<String> _seen = {};
  bool connected = false;
  bool connecting = false;
  String? error;
  /// Temporary detail for debugging BasedFlare / SignalR failures in UI.
  String? errorDetail;
  int viewerCount = 0;
  String ticker = '';
  String? _streamId;
  String? _accessToken;
  /// Completes when a hub `Error` arrives during an in-flight SendMessage.
  /// The server often finishes the invoke successfully and then pushes
  /// `NOT_AUTHENTICATED` as a separate event — without this gate the input
  /// clears even though nothing was broadcast.
  Completer<Map<String, dynamic>?>? _sendErrorGate;

  // Keeps messages per stream while the app is running
  static final Map<String, List<Map<String, dynamic>>> _cache = {};
  static const _visitorKey = 'chat_visitor_id';

  /// Connect to live chat. [accessToken] is optional for reading history and
  /// live messages; sending still requires a logged-in token.
  Future<void> connect(String streamNanoId, {String? accessToken}) async {
    await disconnect();
    error = null;
    errorDetail = null;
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

    try {
      await SiteHttp.ensureAccess();
      await _startHub(streamNanoId, accessToken);
      connecting = false;
      error = null;
      errorDetail = null;
      connected = true;
      notifyListeners();
    } catch (e) {
      debugPrint('Chat connect failed: $e');
      await disconnect();
      connecting = false;
      error =
          'Could not connect to chat. Pull to refresh or reopen the stream.';
      errorDetail = e.toString();
      connected = false;
      notifyListeners();
    }
  }

  Future<void> retry() async {
    final id = _streamId;
    if (id == null) return;
    await connect(id, accessToken: _accessToken);
  }

  Future<void> _startHub(String streamNanoId, String? accessToken) async {
    final visitor = await _visitorId();
    final hub = SignalRJsonHub(hubPath: '/ws/chat');

    hub.on('ReceiveMessage', (args) => _handlePayload(args, streamNanoId));
    hub.on('ChatHistory', (args) => _handleHistory(args, streamNanoId));
    hub.on('ViewerCountUpdated', (args) {
      if (args != null && args.isNotEmpty) {
        final v = args[0];
        viewerCount = v is num ? v.toInt() : int.tryParse('$v') ?? viewerCount;
        notifyListeners();
      }
    });
    hub.on('TickerUpdated', (args) {
      if (args != null && args.isNotEmpty) {
        final data = args[0];
        if (data is Map) {
          ticker =
              (data['message'] ?? data['tickerMessage'])?.toString() ?? '';
        } else if (data != null) {
          ticker = data.toString();
        }
        notifyListeners();
      }
    });
    hub.on('RoomInfo', (args) {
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
    hub.on('Error', (args) {
      if (args != null && args.isNotEmpty) {
        final data = args[0];
        Map<String, dynamic>? map;
        if (data is Map) {
          map = Map<String, dynamic>.from(data);
          error = (map['message'] ?? map['code'])?.toString() ?? 'Chat error';
        } else {
          error = data?.toString();
        }
        final gate = _sendErrorGate;
        if (gate != null && !gate.isCompleted) {
          gate.complete(map ?? {'message': error});
        }
        notifyListeners();
      }
    });

    connection = hub;
    await hub.start(
      accessToken: accessToken,
      extraCookies: {'chat_visitor_id': visitor},
    );
    await hub.invoke('JoinChat', args: [streamNanoId]);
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
          _addMessage(Map<String, dynamic>.from(item), streamNanoId,
              notify: false);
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

  void _addMessage(Map<String, dynamic> msg, String streamNanoId,
      {bool notify = true}) {
    if (msg.isEmpty) return;

    final username =
        (msg['displayName'] ?? msg['username'] ?? msg['user'] ?? 'User')
            .toString();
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
      ts = DateTime.fromMillisecondsSinceEpoch(rawTs.toInt(), isUtc: true)
          .toLocal();
    }

    final entry = {
      'key': key,
      'username': username,
      'content':
          content.isNotEmpty ? content : (sticker != null ? '[sticker]' : ''),
      'isBroadcaster': msg['isBroadcaster'] == true,
      'isModerator': msg['isModerator'] == true,
      'isVip':
          msg['isVip'] == true || msg['vip'] == true || msg['isVIP'] == true,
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
      errorDetail = null;
      notifyListeners();
      return false;
    }
    final hub = connection;
    if (hub == null || !connected || !hub.isConnected) {
      error = 'Chat is not connected yet.';
      errorDetail = null;
      notifyListeners();
      return false;
    }
    final gate = Completer<Map<String, dynamic>?>();
    _sendErrorGate = gate;
    try {
      await hub.invoke('SendMessage', args: [streamNanoId, text]);
      // Hub completes the invoke even when it rejects auth via Error event.
      final hubError = await gate.future.timeout(
        const Duration(milliseconds: 500),
        onTimeout: () => null,
      );
      if (hubError != null) {
        final code = hubError['code']?.toString() ?? '';
        final msg = hubError['message']?.toString() ?? '';
        if (code.contains('NOT_AUTHENTICATED') ||
            msg.toLowerCase().contains('logged in')) {
          error = 'Log in to send chat messages.';
          errorDetail =
              'Chat session expired. Log out and log in again, then retry.';
        } else {
          error = msg.isNotEmpty ? msg : 'Could not send message.';
          errorDetail = code.isNotEmpty ? code : null;
        }
        notifyListeners();
        return false;
      }
      error = null;
      errorDetail = null;
      notifyListeners();
      return true;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('NOT_AUTHENTICATED')) {
        error = 'Log in to send chat messages.';
        errorDetail =
            'Chat session expired. Log out and log in again, then retry.';
      } else {
        error = 'Could not send message.';
        errorDetail = msg;
      }
      notifyListeners();
      return false;
    } finally {
      if (identical(_sendErrorGate, gate)) _sendErrorGate = null;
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

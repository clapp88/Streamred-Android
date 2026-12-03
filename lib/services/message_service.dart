import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:signalr_netcore/ihub_protocol.dart';
import 'package:signalr_netcore/signalr_client.dart';

import 'api_service.dart';
import 'site_http.dart';
import '../widgets/user_avatar.dart';

class DmException implements Exception {
  DmException(this.message);
  final String message;

  @override
  String toString() => message;
}

String? _asString(dynamic v) {
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

String? dmAvatarUrl(String? avatar) {
  return UserAvatar.resolve(avatar);
}

String dmTimeLabel(DateTime? t) {
  if (t == null) return '';
  final local = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  if (local.year == now.year &&
      local.month == now.month &&
      local.day == now.day) {
    return '${two(local.hour)}:${two(local.minute)}';
  }
  return '${two(local.day)}/${two(local.month)}/${local.year}';
}

class DmMessage {
  DmMessage({
    required this.id,
    this.threadId,
    this.subject = '',
    this.body = '',
    this.senderUsername,
    this.senderAvatar,
    this.recipientUsername,
    this.recipientAvatar,
    this.isRead = false,
    this.isTrashed = false,
    this.timestamp,
    this.category,
  });

  final String id;
  final String? threadId;
  final String subject;
  final String body;
  final String? senderUsername;
  final String? senderAvatar;
  final String? recipientUsername;
  final String? recipientAvatar;
  final bool isRead;
  final bool isTrashed;
  final DateTime? timestamp;
  final String? category;

  factory DmMessage.fromJson(Map json, {String? fallbackCategory}) {
    return DmMessage(
      id: _asString(json['id']) ?? '',
      threadId: _asString(json['threadId']),
      subject: _asString(json['subject']) ?? '',
      body: _asString(json['body']) ?? _asString(json['preview']) ?? '',
      senderUsername:
          _asString(json['senderUsername']) ?? _asString(json['senderName']),
      senderAvatar: _asString(json['senderAvatar']),
      recipientUsername: _asString(json['recipientUsername']),
      recipientAvatar: _asString(json['recipientAvatar']),
      isRead: json['isRead'] == true,
      isTrashed: json['isTrashed'] == true,
      timestamp: DateTime.tryParse(_asString(json['timestamp']) ?? ''),
      category: _asString(json['category']) ?? fallbackCategory,
    );
  }

  bool isMine(String? me) {
    if (category == 'sent') return true;
    if (me == null || senderUsername == null) return false;
    return senderUsername!.toLowerCase() == me.toLowerCase();
  }
}

class DmThread {
  DmThread({
    required this.key,
    required this.threadId,
    required this.messages,
    required this.counterpartUsername,
    required this.counterpartAvatar,
    required this.unreadCount,
    required this.subject,
    required this.preview,
    required this.timestamp,
  });

  final String key;
  final String? threadId;
  final List<DmMessage> messages;
  final String counterpartUsername;
  final String? counterpartAvatar;
  final int unreadCount;
  final String subject;
  final String preview;
  final DateTime? timestamp;

  bool get hasUnread => unreadCount > 0;
}

class DmUser {
  DmUser({required this.id, required this.username, this.avatar});
  final String? id;
  final String username;
  final String? avatar;
}

int _byTime(DmMessage a, DmMessage b) {
  final at = a.timestamp?.millisecondsSinceEpoch ?? 0;
  final bt = b.timestamp?.millisecondsSinceEpoch ?? 0;
  return at.compareTo(bt);
}

List<DmThread> buildDmThreads(List<DmMessage> all) {
  final groups = <String, List<DmMessage>>{};
  for (final m in all) {
    if (m.isTrashed) continue;
    final key = m.threadId != null ? 't${m.threadId}' : 'm${m.id}';
    groups.putIfAbsent(key, () => []).add(m);
  }
  final threads = <DmThread>[];
  groups.forEach((key, list) {
    list.sort(_byTime);
    final last = list.last;
    final received = list.where((m) => m.category != 'sent').toList();
    final String counterpart;
    final String? avatar;
    if (received.isNotEmpty) {
      counterpart = received.last.senderUsername ?? 'Unknown';
      avatar = received.last.senderAvatar;
    } else {
      counterpart = last.recipientUsername ?? 'Unknown';
      avatar = last.recipientAvatar;
    }
    threads.add(DmThread(
      key: key,
      threadId: last.threadId,
      messages: list,
      counterpartUsername: counterpart,
      counterpartAvatar: avatar,
      unreadCount: received.where((m) => !m.isRead).length,
      subject: list.first.subject,
      preview: last.body,
      timestamp: last.timestamp,
    ));
  });
  threads.sort((a, b) => (b.timestamp?.millisecondsSinceEpoch ?? 0)
      .compareTo(a.timestamp?.millisecondsSinceEpoch ?? 0));
  return threads;
}

class MessageService {
  MessageService._();

  static const _pollInterval = Duration(seconds: 20);

  static final unread = ValueNotifier<int>(0);
  static final activity = ValueNotifier<int>(0);

  static ApiService? _api;
  static Timer? _timer;
  static HubConnection? _hub;

  static void start(ApiService api) {
    _api = api;
    _timer?.cancel();
    unread.value = 0;
    refreshUnread();
    _timer = Timer.periodic(_pollInterval, (_) => refreshUnread());
    _connectHub(api);
  }

  static Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    final hub = _hub;
    _hub = null;
    _api = null;
    try {
      await hub?.stop();
    } catch (_) {}
  }

  static Future<void> _connectHub(ApiService api) async {
    final token = api.token;
    if (token == null || token.isEmpty) return;
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _hub?.stop();
        await SiteHttp.ensureAccess(force: attempt > 0);
        final cookieHeaders = MessageHeaders();
        for (final e in SiteHttp.hubHeaders().entries) {
          cookieHeaders.setHeaderValue(e.key, e.value);
        }
        final hub = HubConnectionBuilder()
            .withUrl(
              '${ApiService.baseUrl}/ws/messages?access_token=${Uri.encodeComponent(token)}',
              options: HttpConnectionOptions(
                headers: cookieHeaders,
                accessTokenFactory: () async => token,
                requestTimeout: 15000,
              ),
            )
            .withAutomaticReconnect(retryDelays: [0, 2000, 5000, 10000, 30000])
            .build();
        hub.on('MessageActivity', (_) {
          refreshUnread(notifyScreens: true);
        });
        _hub = hub;
        await hub.start();
        lastError = null;
        break;
      } catch (e) {
        lastError = e;
        debugPrint('Message hub attempt ${attempt + 1} failed: $e');
      }
    }
    if (lastError != null) {
      debugPrint('Message hub unavailable, using polling: $lastError');
    }
  }

  static Future<void> refreshUnread({bool notifyScreens = false}) async {
    final api = _api;
    if (api == null || !api.isLoggedIn) return;
    try {
      final data = await _request(api, 'GET', '/api/messages/unread-count');
      final count = data is Map ? (data['unreadCount'] as num?)?.toInt() : null;
      if (count == null) return;
      final changed = count != unread.value;
      unread.value = count;
      if (changed || notifyScreens) activity.value++;
    } catch (_) {}
  }

  static Future<List<DmThread>> loadThreads(ApiService api) async {
    final inbox = await _request(api, 'GET', '/api/messages?category=inbox');
    final sent = await _request(api, 'GET', '/api/messages?category=sent');
    final byId = <String, DmMessage>{};
    for (final entry in [('inbox', inbox), ('sent', sent)]) {
      for (final raw in _asList(entry.$2)) {
        if (raw is! Map) continue;
        final m = DmMessage.fromJson(raw, fallbackCategory: entry.$1);
        if (m.id.isNotEmpty) byId[m.id] = m;
      }
    }
    return buildDmThreads(byId.values.toList());
  }

  static Future<List<DmMessage>> loadThread(
      ApiService api, DmThread thread) async {
    if (thread.threadId == null) {
      final knownIds = thread.messages.map((m) => m.id).toSet();
      final all = await loadThreads(api);
      for (final t in all) {
        if (t.messages.any((m) => knownIds.contains(m.id))) return t.messages;
      }
      return thread.messages;
    }
    final data = await _request(
        api, 'GET', '/api/messages/thread/${thread.threadId}');
    final me = _myUsername(api);
    final result = <DmMessage>[];
    for (final raw in _asList(data)) {
      if (raw is! Map) continue;
      var m = DmMessage.fromJson(raw);
      if (m.category == null) {
        m = DmMessage.fromJson(raw,
            fallbackCategory: m.isMine(me) ? 'sent' : 'inbox');
      }
      if (!m.isTrashed) result.add(m);
    }
    if (result.isEmpty) return thread.messages;
    result.sort(_byTime);
    return result;
  }

  static Future<void> markThreadRead(ApiService api, DmThread thread) async {
    try {
      if (thread.threadId != null) {
        await _request(
            api, 'PUT', '/api/messages/thread/${thread.threadId}/read');
      } else {
        for (final m in thread.messages) {
          if (m.category != 'sent' && !m.isRead) {
            await _request(api, 'PUT', '/api/messages/${m.id}/read');
          }
        }
      }
    } catch (_) {}
    await refreshUnread();
  }

  static Future<List<DmUser>> searchUsers(ApiService api, String query) async {
    final data = await _request(
        api, 'GET', '/api/messages/users?q=${Uri.encodeComponent(query)}');
    final users = <DmUser>[];
    for (final raw in _asList(data)) {
      if (raw is! Map) continue;
      final name = _asString(raw['username']);
      if (name == null) continue;
      users.add(DmUser(
          id: _asString(raw['id']),
          username: name,
          avatar: _asString(raw['avatar']) ?? _asString(raw['avatarUrl'])));
    }
    return users;
  }

  static Future<void> send(
    ApiService api, {
    required String recipientUsername,
    String? recipientId,
    required String subject,
    required String body,
    String? replyToId,
    String? threadId,
  }) async {
    final payload = <String, dynamic>{
      'subject': subject,
      'body': body,
    };
    if (recipientId != null) {
      payload['recipientId'] = int.tryParse(recipientId) ?? recipientId;
    } else {
      payload['recipientUsername'] = recipientUsername;
    }
    if (replyToId != null) {
      payload['replyToId'] = int.tryParse(replyToId) ?? replyToId;
    }
    if (threadId != null) {
      payload['threadId'] = int.tryParse(threadId) ?? threadId;
    }
    await _request(api, 'POST', '/api/messages', body: payload);
    activity.value++;
    refreshUnread();
  }

  static String? _myUsername(ApiService api) =>
      _asString(api.user?['username']) ?? _asString(api.user?['name']);

  static List _asList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final inner = data['data'] ?? data['messages'] ?? data['items'];
      if (inner is List) return inner;
    }
    return const [];
  }

  static Future<dynamic> _request(
    ApiService api,
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('${ApiService.baseUrl}$path');
    final headers = api.headers;
    http.Response res;
    try {
      switch (method) {
        case 'POST':
          res = await SiteHttp
              .post(uri, headers: headers, body: jsonEncode(body ?? {}))
              .timeout(const Duration(seconds: 20));
        case 'PUT':
          res = await SiteHttp
              .put(uri, headers: headers, body: body == null ? null : jsonEncode(body))
              .timeout(const Duration(seconds: 20));
        default:
          res = await SiteHttp
              .get(uri, headers: headers)
              .timeout(const Duration(seconds: 20));
      }
    } on TimeoutException {
      throw DmException('The server took too long to respond. Try again.');
    } catch (_) {
      throw DmException('Could not reach the server. Check your connection.');
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.isEmpty) return null;
      try {
        return jsonDecode(res.body);
      } catch (_) {
        return null;
      }
    }

    String? serverMessage;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        serverMessage = _asString(decoded['error']) ?? _asString(decoded['message']);
      }
    } catch (_) {}

    if (res.statusCode == 401) {
      throw DmException('Your session expired. Log out and log in again.');
    }
    if (res.statusCode == 429) {
      throw DmException(serverMessage ?? 'You are sending messages too fast. Wait a moment and try again.');
    }
    if (res.statusCode == 403 || res.statusCode == 404) {
      throw DmException(serverMessage ?? 'Direct messages are not available right now.');
    }
    throw DmException(serverMessage ?? 'Something went wrong (${res.statusCode}).');
  }
}

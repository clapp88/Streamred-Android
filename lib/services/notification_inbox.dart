import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InboxItem {
  const InboxItem({
    required this.id,
    required this.title,
    required this.body,
    required this.receivedAtMs,
    this.read = false,
  });

  final String id;
  final String title;
  final String body;
  final int receivedAtMs;
  final bool read;

  DateTime get receivedAt => DateTime.fromMillisecondsSinceEpoch(receivedAtMs);

  factory InboxItem.fromJson(Map<String, dynamic> json) => InboxItem(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        body: json['body'] as String? ?? '',
        receivedAtMs: json['receivedAtMs'] as int? ?? 0,
        read: json['read'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'receivedAtMs': receivedAtMs,
        'read': read,
      };
}

class NotificationInbox {
  NotificationInbox._();

  static const _storageKey = 'notification_inbox_v1';
  static const _maxItems = 100;

  static final items = ValueNotifier<List<InboxItem>>(const []);

  static int unreadCount(List<InboxItem> list) =>
      list.where((item) => !item.read).length;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    items.value = _decode(prefs);
  }

  static Future<void> add({
    required String id,
    required String title,
    required String body,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final list = _decode(prefs);
    if (list.any((item) => item.id == id)) {
      items.value = list;
      return;
    }
    list.insert(
      0,
      InboxItem(
        id: id,
        title: title,
        body: body,
        receivedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    final trimmed = list.take(_maxItems).toList();
    await _save(prefs, trimmed);
    items.value = trimmed;
  }

  static Future<void> markAllRead() async {
    final prefs = await SharedPreferences.getInstance();
    final list = _decode(prefs);
    if (unreadCount(list) == 0) {
      items.value = list;
      return;
    }
    final updated = [
      for (final item in list)
        InboxItem(
          id: item.id,
          title: item.title,
          body: item.body,
          receivedAtMs: item.receivedAtMs,
          read: true,
        ),
    ];
    await _save(prefs, updated);
    items.value = updated;
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
    items.value = const [];
  }

  static List<InboxItem> _decode(SharedPreferences prefs) {
    final raw = prefs.getString(_storageKey);
    if (raw == null) return <InboxItem>[];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => InboxItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return <InboxItem>[];
    }
  }

  static Future<void> _save(
      SharedPreferences prefs, List<InboxItem> list) async {
    await prefs.setString(
        _storageKey, jsonEncode(list.map((e) => e.toJson()).toList()));
  }
}

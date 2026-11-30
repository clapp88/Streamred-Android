import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'api_service.dart';
import 'notification_inbox.dart';

const String pushChannelId = 'streamred_default';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class PushDestination {
  static final tab = ValueNotifier<int?>(null);

  static void open(Map data) {
    final type = data['type']?.toString();
    final int? next = switch (type) {
      'live' => 0,
      'dm' => 2,
      _ => null,
    };
    if (next == null) return;
    appNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    tab.value = next;
  }
}

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await PushService.recordMessage(message);
}

class PushService {
  static final token = ValueNotifier<String?>(null);
  static final status = ValueNotifier<String>('Waiting to register');
  static final linkStatus = ValueNotifier<String>('Not linked to your account yet');
  static ApiService? _api;
  static String? _linkedKey;
  static final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  static bool _started = false;

  static Future<void> _opened(RemoteMessage message) async {
    await recordMessage(message);
    PushDestination.open(message.data);
  }

  static void _onLocalNotificationTap(NotificationResponse response) {
    final raw = response.payload;
    if (raw == null || raw.isEmpty) return;
    try {
      final data = jsonDecode(raw);
      if (data is Map) PushDestination.open(data);
    } catch (_) {}
  }

  static Future<void> recordMessage(RemoteMessage message) async {
    final title =
        message.notification?.title ?? message.data['title']?.toString() ?? '';
    final body =
        message.notification?.body ?? message.data['body']?.toString() ?? '';
    if (title.isEmpty && body.isEmpty) return;
    await NotificationInbox.add(
      id: message.messageId ??
          'local-${DateTime.now().microsecondsSinceEpoch}-$title',
      title: title,
      body: body,
    );
  }

  static void attach(ApiService api) {
    _api = api;
    registerWithServer();
  }

  static Future<void> registerWithServer() async {
    final api = _api;
    final deviceToken = token.value;
    if (api == null || !api.isLoggedIn || deviceToken == null || deviceToken.isEmpty) {
      return;
    }
    final key = '${api.token}|$deviceToken';
    if (_linkedKey == key) return;
    try {
      final res = await http
          .post(
            Uri.parse('${ApiService.baseUrl}/api/device-tokens'),
            headers: api.headers,
            body: jsonEncode({
              'token': deviceToken,
              'provider': 'fcm',
              'platform': 'android',
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        _linkedKey = key;
        linkStatus.value = 'Linked to your account';
      } else {
        linkStatus.value = 'Could not link to your account (${res.statusCode})';
      }
    } catch (e) {
      linkStatus.value = 'Could not link to your account';
      debugPrint('Device token registration failed: $e');
    }
  }

  static Future<void> unregisterFromServer(ApiService api) async {
    final deviceToken = token.value;
    _api = null;
    _linkedKey = null;
    linkStatus.value = 'Not linked to your account yet';
    if (!api.isLoggedIn || deviceToken == null || deviceToken.isEmpty) return;
    try {
      final request = http.Request(
          'DELETE', Uri.parse('${ApiService.baseUrl}/api/device-tokens'))
        ..headers.addAll(api.headers)
        ..body = jsonEncode({
          'token': deviceToken,
          'provider': 'fcm',
          'platform': 'android',
        });
      await http.Client()
          .send(request)
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Device token removal failed: $e');
    }
  }

  static Future<void> start() async {
    if (_started) return;
    _started = true;
    status.value = 'Registering this phone...';
    await NotificationInbox.load();
    try {
      const channel = AndroidNotificationChannel(
        pushChannelId,
        '88 Streams',
        description: 'Alerts from 88 Streams',
        importance: Importance.high,
      );
      await _local.initialize(
        settings: const InitializationSettings(
            android: AndroidInitializationSettings('@mipmap/ic_launcher')),
        onDidReceiveNotificationResponse: _onLocalNotificationTap,
      );
      final android = _local.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(channel);
      await android?.requestNotificationsPermission();
      await FirebaseMessaging.instance
          .requestPermission(alert: true, badge: true, sound: true);

      FirebaseMessaging.onMessage.listen((message) async {
        await recordMessage(message);
        final notification = message.notification;
        if (notification == null) return;
        await _local.show(
          id: notification.hashCode.abs() % 100000,
          title: notification.title,
          body: notification.body,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              pushChannelId,
              '88 Streams',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
          payload: jsonEncode(message.data),
        );
      });

      FirebaseMessaging.onMessageOpenedApp.listen(_opened);
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) await _opened(initial);

      FirebaseMessaging.instance.onTokenRefresh.listen((value) {
        token.value = value;
        status.value = 'Ready';
        registerWithServer();
      });
      token.value = await FirebaseMessaging.instance.getToken();
      status.value = token.value == null
          ? 'No token yet. Allow notifications and reopen the app.'
          : 'Ready';
      registerWithServer();
    } catch (e) {
      status.value = 'Could not register this phone.';
      debugPrint('Push registration failed: $e');
    }
  }
}

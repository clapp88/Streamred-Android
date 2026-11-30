import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'notification_inbox.dart';

const String pushChannelId = 'streamred_default';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await PushService.recordMessage(message);
}

class PushService {
  static final token = ValueNotifier<String?>(null);
  static final status = ValueNotifier<String>('Waiting to register');
  static final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  static bool _started = false;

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
              android: AndroidInitializationSettings('@mipmap/ic_launcher')));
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
        );
      });

      FirebaseMessaging.onMessageOpenedApp.listen(recordMessage);
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) await recordMessage(initial);

      FirebaseMessaging.instance.onTokenRefresh.listen((value) {
        token.value = value;
        status.value = 'Ready';
      });
      token.value = await FirebaseMessaging.instance.getToken();
      status.value = token.value == null
          ? 'No token yet. Allow notifications and reopen the app.'
          : 'Ready';
    } catch (e) {
      status.value = 'Could not register this phone.';
      debugPrint('Push registration failed: $e');
    }
  }
}

class PushTokenSection extends StatelessWidget {
  const PushTokenSection({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Notifications',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        ValueListenableBuilder<String>(
          valueListenable: PushService.status,
          builder: (_, value, __) =>
              Text(value, style: TextStyle(color: Colors.grey[400])),
        ),
        const SizedBox(height: 8),
        ValueListenableBuilder<String?>(
          valueListenable: PushService.token,
          builder: (context, value, _) {
            if (value == null || value.isEmpty) {
              return const Text(
                  'Allow notifications, then the device token appears here. Copy it into the chat so a test can be sent.');
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Device token',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                SelectableText(value),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: value));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Device token copied')));
                    }
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy token'),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

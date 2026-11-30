import 'package:flutter/material.dart';
import '../services/notification_inbox.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late final Set<String> _newIds;

  @override
  void initState() {
    super.initState();
    _newIds = NotificationInbox.items.value
        .where((item) => !item.read)
        .map((item) => item.id)
        .toSet();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationInbox.markAllRead();
    });
  }

  String _formatTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          ValueListenableBuilder<List<InboxItem>>(
            valueListenable: NotificationInbox.items,
            builder: (context, list, _) => list.isEmpty
                ? const SizedBox.shrink()
                : TextButton(
                    onPressed: () => NotificationInbox.clear(),
                    child: const Text('Clear all'),
                  ),
          ),
        ],
      ),
      body: ValueListenableBuilder<List<InboxItem>>(
        valueListenable: NotificationInbox.items,
        builder: (context, list, _) {
          if (list.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No notifications yet. Alerts from 88 Streams will appear here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16),
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: list.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final item = list[i];
              final isNew = _newIds.contains(item.id);
              return ListTile(
                leading: SizedBox(
                  width: 12,
                  child: isNew
                      ? Container(
                          width: 10,
                          height: 10,
                          decoration: const BoxDecoration(
                            color: Colors.red,
                            shape: BoxShape.circle,
                          ),
                        )
                      : null,
                ),
                title: Text(
                  item.title.isEmpty ? '88 Streams' : item.title,
                  style: TextStyle(
                    fontWeight: isNew ? FontWeight.bold : FontWeight.w500,
                  ),
                ),
                subtitle: Text(
                  item.body.isEmpty
                      ? _formatTime(item.receivedAt)
                      : '${item.body}\n${_formatTime(item.receivedAt)}',
                  style: TextStyle(color: Colors.grey[400]),
                ),
                isThreeLine: item.body.isNotEmpty,
              );
            },
          );
        },
      ),
    );
  }
}

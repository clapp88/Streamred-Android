import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/message_service.dart';
import 'compose_message_screen.dart';
import 'message_thread_screen.dart';
import '../widgets/user_avatar.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  List<DmThread> threads = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    MessageService.activity.addListener(_onActivity);
    load();
  }

  @override
  void dispose() {
    MessageService.activity.removeListener(_onActivity);
    super.dispose();
  }

  void _onActivity() {
    if (mounted) load(silent: true);
  }

  Future<void> load({bool silent = false}) async {
    final api = context.read<ApiService>();
    if (!api.isLoggedIn) {
      if (!mounted) return;
      setState(() {
        threads = [];
        error = 'Log in to read and send direct messages.';
        loading = false;
      });
      return;
    }
    if (!silent) setState(() => loading = true);
    try {
      final result = await MessageService.loadThreads(api);
      if (!mounted) return;
      setState(() {
        threads = result;
        error = null;
        loading = false;
      });
    } on DmException catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent || threads.isEmpty) error = e.message;
        loading = false;
      });
    }
  }

  Future<void> _openThread(DmThread thread) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MessageThreadScreen(thread: thread)),
    );
    if (mounted) load(silent: true);
  }

  Future<void> _compose() async {
    final sent = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const ComposeMessageScreen()),
    );
    if (sent == true && mounted) load(silent: true);
  }

  Widget _avatar(DmThread t) {
    return UserAvatar(url: t.counterpartAvatar, name: t.counterpartUsername, radius: 22);
  }

  Widget _body() {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null && threads.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (threads.isEmpty) {
      return ListView(
        children: const [
          SizedBox(height: 120),
          Padding(
            padding: EdgeInsets.all(32),
            child: Text(
              'No messages yet. Tap the button below to message another 88 Streams user.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16),
            ),
          ),
        ],
      );
    }
    return ListView.separated(
      itemCount: threads.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final t = threads[i];
        final weight = t.hasUnread ? FontWeight.bold : FontWeight.w500;
        return ListTile(
          leading: _avatar(t),
          title: Text(t.counterpartUsername,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: weight)),
          subtitle: Text(
            t.subject.isEmpty ? t.preview : '${t.subject}\n${t.preview}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Colors.grey[400]),
          ),
          isThreeLine: t.subject.isNotEmpty,
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(dmTimeLabel(t.timestamp),
                  style: TextStyle(fontSize: 12, color: Colors.grey[500])),
              const SizedBox(height: 6),
              if (t.hasUnread)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.circular(10)),
                  child: Text('${t.unreadCount}',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.white)),
                ),
            ],
          ),
          onTap: () => _openThread(t),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Messages')),
      body: RefreshIndicator(onRefresh: load, child: _body()),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _compose,
        backgroundColor: Colors.red,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.edit),
        label: const Text('New message'),
      ),
    );
  }
}

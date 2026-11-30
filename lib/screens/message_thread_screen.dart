import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/message_service.dart';

class MessageThreadScreen extends StatefulWidget {
  const MessageThreadScreen({super.key, required this.thread});

  final DmThread thread;

  @override
  State<MessageThreadScreen> createState() => _MessageThreadScreenState();
}

class _MessageThreadScreenState extends State<MessageThreadScreen> {
  final replyCtrl = TextEditingController();
  final scrollCtrl = ScrollController();
  late List<DmMessage> messages = widget.thread.messages;
  Timer? _refresh;
  bool sending = false;
  String? error;

  @override
  void initState() {
    super.initState();
    MessageService.activity.addListener(_onActivity);
    _refresh = Timer.periodic(const Duration(seconds: 10), (_) => _reload());
    _reload(markRead: true);
  }

  @override
  void dispose() {
    _refresh?.cancel();
    MessageService.activity.removeListener(_onActivity);
    replyCtrl.dispose();
    scrollCtrl.dispose();
    super.dispose();
  }

  void _onActivity() {
    if (mounted) _reload();
  }

  Future<void> _reload({bool markRead = false}) async {
    final api = context.read<ApiService>();
    try {
      final fresh = await MessageService.loadThread(api, widget.thread);
      if (!mounted) return;
      final hadUnread = fresh.any((m) => m.category != 'sent' && !m.isRead);
      setState(() {
        messages = fresh;
        error = null;
      });
      if (markRead || hadUnread) {
        await MessageService.markThreadRead(api, widget.thread);
      }
    } on DmException catch (e) {
      if (mounted && messages.isEmpty) setState(() => error = e.message);
    }
  }

  Future<void> _send() async {
    final text = replyCtrl.text.trim();
    if (text.isEmpty || sending) return;
    final api = context.read<ApiService>();
    final last = messages.isNotEmpty ? messages.last : null;
    setState(() {
      sending = true;
      error = null;
    });
    try {
      await MessageService.send(
        api,
        recipientUsername: widget.thread.counterpartUsername,
        subject: widget.thread.subject.isEmpty ? 'Message' : widget.thread.subject,
        body: text,
        replyToId: last?.id,
        threadId: widget.thread.threadId ?? last?.threadId,
      );
      replyCtrl.clear();
      await _reload();
    } on DmException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<ApiService>().user;
    final myName = (me?['username'] ?? me?['name'])?.toString();
    final ordered = messages.reversed.toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.thread.counterpartUsername),
            if (widget.thread.subject.isNotEmpty)
              Text(widget.thread.subject,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.grey[400])),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: scrollCtrl,
              reverse: true,
              padding: const EdgeInsets.all(12),
              itemCount: ordered.length,
              itemBuilder: (context, i) {
                final m = ordered[i];
                final mine = m.isMine(myName);
                return Align(
                  alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    constraints: BoxConstraints(
                        maxWidth: MediaQuery.of(context).size.width * 0.78),
                    decoration: BoxDecoration(
                      color: mine ? Colors.red.shade700 : const Color(0xFF27272A),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(m.body,
                            style: const TextStyle(color: Colors.white)),
                        const SizedBox(height: 4),
                        Text(dmTimeLabel(m.timestamp),
                            style: const TextStyle(
                                fontSize: 11, color: Colors.white60)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(error!, style: const TextStyle(color: Colors.red)),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: replyCtrl,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Write a reply...',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  sending
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : IconButton(
                          icon: const Icon(Icons.send, color: Colors.red),
                          tooltip: 'Send reply',
                          onPressed: _send,
                        ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

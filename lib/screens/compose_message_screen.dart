import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/message_service.dart';

class ComposeMessageScreen extends StatefulWidget {
  const ComposeMessageScreen({super.key, this.recipientUsername});

  final String? recipientUsername;

  @override
  State<ComposeMessageScreen> createState() => _ComposeMessageScreenState();
}

class _ComposeMessageScreenState extends State<ComposeMessageScreen> {
  final toCtrl = TextEditingController();
  final subjectCtrl = TextEditingController();
  final bodyCtrl = TextEditingController();
  List<DmUser> suggestions = [];
  DmUser? selected;
  Timer? _debounce;
  bool sending = false;
  String? error;

  @override
  void initState() {
    super.initState();
    toCtrl.text = widget.recipientUsername ?? '';
  }

  @override
  void dispose() {
    _debounce?.cancel();
    toCtrl.dispose();
    subjectCtrl.dispose();
    bodyCtrl.dispose();
    super.dispose();
  }

  void _onToChanged(String value) {
    selected = null;
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      setState(() => suggestions = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final api = context.read<ApiService>();
      try {
        final result = await MessageService.searchUsers(api, query);
        if (mounted && toCtrl.text.trim() == query) {
          setState(() => suggestions = result.take(6).toList());
        }
      } on DmException {
        if (mounted) setState(() => suggestions = []);
      }
    });
  }

  void _pick(DmUser user) {
    setState(() {
      selected = user;
      toCtrl.text = user.username;
      suggestions = [];
    });
  }

  Future<void> _send() async {
    final to = toCtrl.text.trim().replaceFirst(RegExp(r'^@'), '');
    final subject = subjectCtrl.text.trim();
    final body = bodyCtrl.text.trim();
    if (to.isEmpty || body.isEmpty) {
      setState(() => error = 'Add a recipient and a message.');
      return;
    }
    final api = context.read<ApiService>();
    setState(() {
      sending = true;
      error = null;
    });
    try {
      await MessageService.send(
        api,
        recipientUsername: to,
        recipientId: selected?.id,
        subject: subject.isEmpty ? 'Message from the 88 Streams app' : subject,
        body: body,
      );
      if (mounted) Navigator.pop(context, true);
    } on DmException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New message')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: toCtrl,
            autocorrect: false,
            onChanged: _onToChanged,
            decoration: const InputDecoration(
              labelText: 'To (username)',
              prefixText: '@',
              border: OutlineInputBorder(),
            ),
          ),
          if (suggestions.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF27272A),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  for (final u in suggestions)
                    ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundImage: dmAvatarUrl(u.avatar) != null
                            ? NetworkImage(dmAvatarUrl(u.avatar)!)
                            : null,
                        child: dmAvatarUrl(u.avatar) == null
                            ? Text(u.username[0].toUpperCase(),
                                style: const TextStyle(fontSize: 12))
                            : null,
                      ),
                      title: Text(u.username),
                      onTap: () => _pick(u),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: subjectCtrl,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Subject',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: bodyCtrl,
            minLines: 5,
            maxLines: 10,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Message',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(error!, style: const TextStyle(color: Colors.red)),
            ),
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              onPressed: sending ? null : _send,
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              icon: sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.send),
              label: Text(sending ? 'Sending...' : 'Send message'),
            ),
          ),
        ],
      ),
    );
  }
}

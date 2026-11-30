import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import 'channel_screen.dart';
import '../widgets/user_avatar.dart';

class StreamersScreen extends StatefulWidget {
  const StreamersScreen({super.key});

  @override
  State<StreamersScreen> createState() => _StreamersScreenState();
}

class _StreamersScreenState extends State<StreamersScreen> {
  List channels = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final list = await context.read<ApiService>().getChannels(limit: 200);
    final filtered = list.where((c) {
      final isLive = c['isLive'] == true;
      final followers = (c['followerCount'] as num?)?.toInt() ?? 0;
      return isLive || followers > 0;
    }).toList();
    if (mounted) setState(() { channels = filtered; loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Streamers')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              itemCount: channels.length,
              itemBuilder: (_, i) {
                final c = channels[i];
                final name = c['channelName'] ?? c['username'] ?? c['name'] ?? 'Streamer';
                final isLive = c['isLive'] == true;

                return ListTile(
                  leading: UserAvatar.fromMap(c is Map ? c : null, name: name.toString(), radius: 20),
                  title: Text(name),
                  trailing: isLive ? const Chip(label: Text('LIVE', style: TextStyle(fontSize: 10)), backgroundColor: Colors.red, visualDensity: VisualDensity.compact) : null,
                  onTap: () {
                    Navigator.push(context, MaterialPageRoute(builder: (_) => ChannelScreen(name: name)));
                  },
                );
              },
            ),
    );
  }
}

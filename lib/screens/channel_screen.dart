import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/api_service.dart';
import 'vod_player_screen.dart';

class ChannelScreen extends StatefulWidget {
  final String name;
  const ChannelScreen({super.key, required this.name});

  @override
  State<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends State<ChannelScreen> {
  List videos = [];
  bool loading = true;
  String? channelNanoId;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final api = context.read<ApiService>();
    // Try to find the channel first to get nanoId
    final channels = await api.getChannels(limit: 200);
    final match = channels.cast<Map>().firstWhere(
      (c) => c['username'] == widget.name || c['name'] == widget.name || c['channelName'] == widget.name,
      orElse: () => {},
    );
    channelNanoId = match['nanoId']?.toString();

    List vids = [];
    if (channelNanoId != null) {
      vids = await api.getChannelVideos(channelNanoId!);
    } else {
      // Fallback: search videos by channel name
      final all = await api.getVideos(limit: 100);
      vids = all.where((v) => v['channelUsername'] == widget.name || v['channelName'] == widget.name).toList();
    }

    if (mounted) {
      setState(() {
        videos = vids;
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<ApiService>();
    final following = api.isFollowing(widget.name);

    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      const CircleAvatar(radius: 48, child: Icon(Icons.person, size: 48)),
                      const SizedBox(height: 16),
                      Text(widget.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () => api.toggleFollow(widget.name),
                        child: Text(following ? 'Following' : 'Follow'),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Videos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ),
                Expanded(
                  child: videos.isEmpty
                      ? const Center(child: Text('No videos found for this channel'))
                      : ListView.builder(
                          itemCount: videos.length,
                          itemBuilder: (_, i) {
                            final item = videos[i];
                            final thumb = item['thumbnail'] ?? item['thumb'];
                            final thumbUrl = thumb != null
                                ? (thumb.toString().startsWith('http') ? thumb : 'https://88streams.st$thumb')
                                : null;

                            return ListTile(
                              leading: thumbUrl != null
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: CachedNetworkImage(
                                        imageUrl: thumbUrl,
                                        width: 80,
                                        height: 45,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  : const Icon(Icons.videocam),
                              title: Text(item['title'] ?? 'Untitled', maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text(item['duration'] ?? ''),
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (_) => VodPlayerScreen(data: Map<String, dynamic>.from(item))),
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

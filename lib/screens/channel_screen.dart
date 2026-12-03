import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/api_service.dart';
import 'vod_player_screen.dart';
import '../widgets/user_avatar.dart';
import '../widgets/follow_action.dart';
import '../services/site_http.dart';

class ChannelScreen extends StatefulWidget {
  final String name;
  const ChannelScreen({super.key, required this.name});

  @override
  State<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends State<ChannelScreen> {
  List videos = [];
  String? avatar;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final api = context.read<ApiService>();
    try {
      // Preferred: look up channel by username
      final channel = await api.getChannelByUsername(widget.name);
      if (channel != null && channel['isFollowing'] is bool) {
        api.applyFollowState(widget.name, channel['isFollowing'] == true);
      }
      final avatarUrl = UserAvatar.urlFromMap(channel);
      final nanoId = channel?['nanoId']?.toString();

      List vids = [];
      if (nanoId != null && nanoId.isNotEmpty) {
        vids = await api.getChannelVideos(nanoId, limit: 100);
      }

      // Fallback if the above returns nothing
      if (vids.isEmpty) {
        final all = await api.getVideos(limit: 150);
        vids = all.where((v) {
          final u = v['channelUsername']?.toString() ?? '';
          final n = v['channelName']?.toString() ?? '';
          return u == widget.name || n == widget.name;
        }).toList();
      }

      if (mounted) {
        setState(() {
          avatar = avatarUrl;
          videos = vids;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e.toString();
          loading = false;
        });
      }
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
          : error != null
              ? Center(child: Text('Error: $error'))
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          UserAvatar(url: avatar, name: widget.name, radius: 48),
                          const SizedBox(height: 16),
                          Text(widget.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: () => followChannel(context, api, widget.name),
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
                                final thumb = item['thumbnail'] ?? item['thumb'] ?? item['playThumbnail'];
                                final thumbUrl = thumb != null && thumb.toString().isNotEmpty
                                    ? (thumb.toString().startsWith('http') ? thumb.toString() : 'https://88streams.st$thumb')
                                    : null;

                                return Card(
                                  margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  child: ListTile(
                                    leading: thumbUrl != null
                                        ? ClipRRect(
                                            borderRadius: BorderRadius.circular(4),
                                            child: CachedNetworkImage(
                                              imageUrl: thumbUrl,
                                                                    httpHeaders: SiteHttp.mediaHeaders(thumbUrl),
                                              width: 90,
                                              height: 50,
                                              fit: BoxFit.cover,
                                              placeholder: (_, __) => Container(width: 90, height: 50, color: Colors.grey[800]),
                                              errorWidget: (_, __, ___) => Container(width: 90, height: 50, color: Colors.grey[800], child: const Icon(Icons.image)),
                                            ),
                                          )
                                        : Container(width: 90, height: 50, color: Colors.grey[800], child: const Icon(Icons.videocam)),
                                    title: Text(item['title']?.toString() ?? 'Untitled', maxLines: 2, overflow: TextOverflow.ellipsis),
                                    subtitle: Text(item['duration']?.toString() ?? ''),
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => VodPlayerScreen(data: Map<String, dynamic>.from(item)),
                                        ),
                                      );
                                    },
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
    );
  }
}

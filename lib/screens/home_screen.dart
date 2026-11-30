import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import '../services/notification_inbox.dart';
import 'categories_screen.dart';
import 'notifications_screen.dart';
import 'shorts_viewer.dart';
import 'channel_screen.dart';
import 'stream_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List streams = [];
  List shorts = [];
  List categories = [];
  bool loading = true;
  bool loadingMoreShorts = false;
  bool hasMoreShorts = true;
  String? nextShortsCursor;
  final ScrollController _shortsScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    load();
    _shortsScrollController.addListener(_onShortsScroll);
  }

  @override
  void dispose() {
    _shortsScrollController.dispose();
    super.dispose();
  }

  void _onShortsScroll() {
    if (_shortsScrollController.position.pixels >= _shortsScrollController.position.maxScrollExtent - 100 &&
        !loadingMoreShorts && hasMoreShorts) {
      loadMoreShorts();
    }
  }

  Future<void> load() async {
    final api = context.read<ApiService>();
    final s = await api.getStreams(limit: 40);
    final cats = await api.getCategories();
    final shortsResult = await api.getShortsPaged(limit: 40);
    final sh = (shortsResult['data'] as List?) ?? [];
    sh.shuffle(Random());
    if (mounted) {
      setState(() {
        streams = s;
        shorts = sh;
        categories = cats;
        nextShortsCursor = shortsResult['nextCursor'] as String?;
        hasMoreShorts = shortsResult['hasMore'] == true;
        loading = false;
      });
    }
  }

  Future<void> loadMoreShorts() async {
    if (loadingMoreShorts || !hasMoreShorts) return;
    setState(() => loadingMoreShorts = true);
    final api = context.read<ApiService>();
    final result = await api.getShortsPaged(limit: 30, cursor: nextShortsCursor);
    final more = (result['data'] as List?) ?? [];
    more.shuffle(Random());
    if (mounted) {
      setState(() {
        shorts.addAll(more);
        nextShortsCursor = result['nextCursor'] as String?;
        hasMoreShorts = result['hasMore'] == true && more.isNotEmpty;
        loadingMoreShorts = false;
      });
    }
  }

  void openItem(dynamic item) {
    final id = item['nanoId']?.toString() ?? '';
    final isShort = item['isShort'] == true || item['videoType'] == 0;
    if (isShort) {
      final index = shorts.indexWhere((s) => s['nanoId'] == id);
      Navigator.push(context, MaterialPageRoute(builder: (_) => ShortsViewer(shorts: shorts, initialIndex: index >= 0 ? index : 0)));
    } else if (id.isNotEmpty) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => StreamScreen(nanoId: id, data: Map<String, dynamic>.from(item))));
    }
  }

  void openChannel(String? name) {
    if (name != null && name.isNotEmpty) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => ChannelScreen(name: name)));
    }
  }

  Future<void> openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> openEmail() async {
    final uri = Uri.parse('mailto:contact@88streams.st?subject=Support%20Request');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> openFlyers() async {
    final uri = Uri.parse('https://88flyers.st/');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> openMerch() async {
    final uri = Uri.parse('https://88merch.st/');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Widget _skeleton() {
    return ListView(
      children: [
        Container(height: 200, margin: const EdgeInsets.all(16), decoration: BoxDecoration(color: Colors.grey[900], borderRadius: BorderRadius.circular(12))),
        const SizedBox(height: 8),
        SizedBox(
          height: 160,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: 4,
            itemBuilder: (_, __) => Container(
              width: 220,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(color: Colors.grey[900], borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<ApiService>();
    final live = streams.where((s) => s['isLive'] == true).toList();
    final scheduled = streams.where((s) => s['isLive'] != true).toList();
    final followingLive = live.where((s) => api.isFollowing(s['channelName']?.toString() ?? '')).toList();

    return Scaffold(
      appBar: AppBar(
        title: Image.asset('assets/logo.jpg', height: 36),
        centerTitle: false,
        actions: [
          ValueListenableBuilder<List<InboxItem>>(
            valueListenable: NotificationInbox.items,
            builder: (context, list, _) {
              final unread = NotificationInbox.unreadCount(list);
              return IconButton(
                tooltip: 'Notifications',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const NotificationsScreen()),
                ),
                icon: Badge(
                  isLabelVisible: unread > 0,
                  label: Text(unread > 99 ? '99+' : '$unread'),
                  child: const Icon(Icons.notifications),
                ),
              );
            },
          ),
          IconButton(
            onPressed: openFlyers,
            icon: Image.network(
              'https://88flyers.st/wp-content/uploads/2026/10/88FLYERS-wide_dark.png',
              height: 36,
              width: 100,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(Icons.link),
            ),
            tooltip: '88 Flyers',
          ),
          IconButton(
            onPressed: openMerch,
            icon: Image.network(
              'https://88merch.st/wp-content/uploads/2025/04/88-MERCH-512px-scaled.png',
              height: 36,
              width: 100,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(Icons.shopping_bag),
            ),
            tooltip: '88 Merch',
          ),
        ],
      ),
      body: loading
          ? _skeleton()
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                children: [
                  if (categories.isNotEmpty)
                    SizedBox(
                      height: 48,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemCount: categories.length,
                        itemBuilder: (_, i) {
                          final c = categories[i];
                          final name = c['name'] ?? c['title'] ?? c['id']?.toString() ?? 'Category';
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              label: Text(name),
                              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CategoryBrowseScreen(name: name))),
                            ),
                          );
                        },
                      ),
                    ),
                  if (live.isNotEmpty) ...[
                    const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 8), child: Text('Featured', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
                    _HeroCard(data: live.first, onTap: () => openItem(live.first), onChannel: () => openChannel(live.first['channelName'])),
                  ],
                  if (followingLive.isNotEmpty) ...[
                    const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('Following', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
                    SizedBox(
                      height: 200,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        itemCount: followingLive.length,
                        itemBuilder: (_, i) => _SmallCard(data: followingLive[i], onTap: () => openItem(followingLive[i]), onChannel: () => openChannel(followingLive[i]['channelName'])),
                      ),
                    ),
                  ],
                  if (live.isNotEmpty) ...[
                    const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('Live Now', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
                    SizedBox(
                      height: 200,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        itemCount: live.length,
                        itemBuilder: (_, i) => _SmallCard(data: live[i], onTap: () => openItem(live[i]), onChannel: () => openChannel(live[i]['channelName'])),
                      ),
                    ),
                  ],
                  if (live.isEmpty)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.grey[900],
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Streamers are taking a break and will return soon',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                      ),
                    ),
                  if (scheduled.isNotEmpty) ...[
                    const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('Scheduled', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
                    SizedBox(
                      height: 180,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        itemCount: scheduled.length,
                        itemBuilder: (_, i) => _SmallCard(data: scheduled[i], isLive: false, onTap: () => openItem(scheduled[i]), onChannel: () => openChannel(scheduled[i]['channelName'])),
                      ),
                    ),
                  ],
                  if (shorts.isNotEmpty) ...[
                    const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('Shorts', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold))),
                    SizedBox(
                      height: 240,
                      child: ListView.builder(
                        controller: _shortsScrollController,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        itemCount: shorts.length + (hasMoreShorts ? 1 : 0),
                        itemBuilder: (_, i) {
                          if (i == shorts.length) {
                            return const SizedBox(
                              width: 80,
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }
                          return _SmallCard(data: shorts[i], isLive: false, isShort: true, onTap: () => openItem(shorts[i]), onChannel: () => openChannel(shorts[i]['channelName']));
                        },
                      ),
                    ),
                  ],
                  if (live.isEmpty && scheduled.isEmpty && shorts.isEmpty)
                    const Padding(padding: EdgeInsets.all(48), child: Center(child: Text('No content right now'))),
                  const SizedBox(height: 32),
                  const Divider(),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Follow Us', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(icon: const Icon(Icons.close, size: 28), tooltip: 'X', onPressed: () => openUrl('https://x.com/88streams_')),
                      IconButton(icon: const Icon(Icons.send, size: 28), tooltip: 'Telegram', onPressed: () => openUrl('https://t.me/Official88Streams')),
                      IconButton(icon: const Icon(Icons.camera_alt, size: 28), tooltip: 'Instagram', onPressed: () => openUrl('https://instagram.com/88streams.official')),
                      IconButton(icon: const Icon(Icons.music_note, size: 28), tooltip: 'TikTok', onPressed: () => openUrl('https://tiktok.com/@88streams')),
                      IconButton(icon: const Icon(Icons.email, size: 28), tooltip: 'Support', onPressed: openEmail),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  final Map data;
  final VoidCallback onTap;
  final VoidCallback onChannel;
  const _HeroCard({required this.data, required this.onTap, required this.onChannel});

  @override
  Widget build(BuildContext context) {
    final thumb = data['thumbnail'] ?? data['thumb'] ?? data['image'];
    final thumbUrl = thumb != null ? (thumb.toString().startsWith('http') ? thumb : 'https://88streams.st$thumb') : null;
    final viewers = data['viewerCount'] ?? data['viewers'] ?? data['watching'];

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                if (thumbUrl != null)
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: CachedNetworkImage(
                        imageUrl: thumbUrl,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(color: Colors.grey[900]),
                        errorWidget: (_, __, ___) => Container(color: Colors.grey[900], child: const Icon(Icons.image, size: 40)),
                      ),
                    ),
                  )
                else
                  Container(height: 180, color: Colors.grey[900], child: const Center(child: Icon(Icons.videocam, size: 40))),
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(4)),
                    child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ),
                if (viewers != null)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                      child: Text('$viewers viewers', style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: onChannel,
                    child: CircleAvatar(
                      radius: 20,
                      backgroundImage: data['avatar'] != null || data['channelAvatar'] != null
                          ? NetworkImage('https://88streams.st${data['avatar'] ?? data['channelAvatar']}')
                          : null,
                      child: (data['avatar'] == null && data['channelAvatar'] == null) ? const Icon(Icons.person, size: 20) : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (data['title'] ?? 'Untitled').toString().toUpperCase(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        GestureDetector(
                          onTap: onChannel,
                          child: Text(data['channelName'] ?? data['username'] ?? '', style: const TextStyle(color: Colors.purple, fontSize: 13)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallCard extends StatelessWidget {
  final Map data;
  final bool isLive;
  final bool isShort;
  final VoidCallback onTap;
  final VoidCallback onChannel;
  const _SmallCard({required this.data, this.isLive = true, this.isShort = false, required this.onTap, required this.onChannel});

  @override
  Widget build(BuildContext context) {
    final thumb = data['thumbnail'] ?? data['thumb'] ?? data['image'];
    final thumbUrl = thumb != null ? (thumb.toString().startsWith('http') ? thumb : 'https://88streams.st$thumb') : null;
    final viewers = data['viewerCount'] ?? data['viewers'] ?? data['watching'];

    return Container(
      width: isShort ? 140 : 220,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  if (thumbUrl != null)
                    ClipRRect(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                      child: AspectRatio(
                        aspectRatio: isShort ? 9 / 16 : 16 / 9,
                        child: CachedNetworkImage(
                          imageUrl: thumbUrl,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Container(color: Colors.grey[900]),
                          errorWidget: (_, __, ___) => Container(color: Colors.grey[900], child: const Icon(Icons.image, size: 40)),
                        ),
                      ),
                    )
                  else
                    Container(height: isShort ? 180 : 100, color: Colors.grey[900], child: const Center(child: Icon(Icons.videocam, size: 30))),
                  if (isLive)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(4)),
                        child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  if (isShort)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.purple, borderRadius: BorderRadius.circular(4)),
                        child: const Text('SHORT', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  if (viewers != null && isLive)
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                        child: Text('$viewers', style: const TextStyle(color: Colors.white, fontSize: 10)),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (data['title'] ?? 'Untitled').toString().toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    GestureDetector(
                      onTap: onChannel,
                      child: Text(data['channelName'] ?? data['username'] ?? '', style: const TextStyle(color: Colors.purple, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import '../services/api_service.dart';
import '../services/chat_service.dart';

class MiniPlayer {
  static const platform = MethodChannel('com.streamred.app/pip');
  static Map<String, dynamic>? currentData;
  static String? currentId;
  static VideoPlayerController? controller;
  static ChewieController? chewie;
  static bool isVisible = false;

  static Future<void> enterPip() async {
    try {
      await platform.invokeMethod('enterPip');
    } catch (_) {}
  }

  static void start(String id, Map<String, dynamic> data, String url) {
    stop();
    currentId = id;
    currentData = data;
    controller = VideoPlayerController.networkUrl(Uri.parse(url));
    final isLive = data['isLive'] == true || data['hlsUrl'] != null;
    chewie = ChewieController(
      videoPlayerController: controller!,
      autoPlay: true,
      aspectRatio: 16 / 9,
      showControls: true,
      allowFullScreen: true,
      allowMuting: true,
      showControlsOnInitialize: true,
      isLive: isLive,
    );
    isVisible = true;
  }

  static void stop() {
    controller?.dispose();
    chewie?.dispose();
    controller = null;
    chewie = null;
    currentData = null;
    currentId = null;
    isVisible = false;
  }
}

String _relativeTime(int? ms) {
  if (ms == null) return '';
  final diff = DateTime.now().millisecondsSinceEpoch - ms;
  if (diff < 60000) return 'now';
  if (diff < 3600000) return '${diff ~/ 60000}m';
  if (diff < 86400000) return '${diff ~/ 3600000}h';
  return '${diff ~/ 86400000}d';
}

class StreamScreen extends StatefulWidget {
  final String nanoId;
  final Map<String, dynamic> data;
  const StreamScreen({super.key, required this.nanoId, required this.data});

  @override
  State<StreamScreen> createState() => _StreamScreenState();
}

class _StreamScreenState extends State<StreamScreen> with WidgetsBindingObserver {
  bool inPip = false;
  bool chatOverlay = false;
  final chatCtrl = TextEditingController();
  late ChatService chatService;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    chatService = ChatService();
    final url = widget.data['hlsUrl'] ?? widget.data['videoUrl'] ?? widget.data['url'] ?? widget.data['playbackUrl'];
    if (url != null && url.toString().isNotEmpty && url.toString() != 'null') {
      final full = url.toString().startsWith('http') ? url.toString() : 'https://88streams.st$url';
      MiniPlayer.start(widget.nanoId, widget.data, full);
    }
    _startChat();
  }

  Future<void> _startChat() async {
    final api = context.read<ApiService>();
    if (api.isLoggedIn && api.token != null) {
      await chatService.connect(api.token!, widget.nanoId);
    }
  }

  Future<void> sendMessage() async {
    final text = chatCtrl.text.trim();
    if (text.isEmpty) return;
    await chatService.send(widget.nanoId, text);
    chatCtrl.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && MiniPlayer.isVisible) {
      MiniPlayer.enterPip();
      setState(() => inPip = true);
    } else if (state == AppLifecycleState.resumed) {
      setState(() => inPip = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    chatService.disconnect();
    chatCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<ApiService>();
    final channel = widget.data['channelName'] ?? widget.data['username'] ?? '';
    final following = api.isFollowing(channel);
    final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;

    return ChangeNotifierProvider.value(
      value: chatService,
      child: Scaffold(
        appBar: (inPip || isLandscape)
            ? null
            : AppBar(
                title: Text(widget.data['title'] ?? 'Watch', maxLines: 1, overflow: TextOverflow.ellipsis),
                actions: [
                  IconButton(
                    icon: Icon(chatOverlay ? Icons.chat : Icons.chat_bubble_outline),
                    onPressed: () => setState(() => chatOverlay = !chatOverlay),
                    tooltip: 'Toggle chat overlay',
                  ),
                  IconButton(
                    icon: const Icon(Icons.picture_in_picture_alt),
                    onPressed: () {
                      MiniPlayer.enterPip();
                      setState(() => inPip = true);
                    },
                  ),
                ],
              ),
        body: inPip
            ? (MiniPlayer.chewie != null ? Chewie(controller: MiniPlayer.chewie!) : const Center(child: Text('No video')))
            : isLandscape
                ? (MiniPlayer.chewie != null
                    ? Center(child: AspectRatio(aspectRatio: 16 / 9, child: Chewie(controller: MiniPlayer.chewie!)))
                    : const Center(child: Text('No video')))
                : Stack(
                    children: [
                      Column(
                        children: [
                          if (MiniPlayer.chewie != null)
                            AspectRatio(aspectRatio: 16 / 9, child: Chewie(controller: MiniPlayer.chewie!))
                          else
                            Container(height: 220, color: Colors.black, alignment: Alignment.center, child: const Text('No playback URL', style: TextStyle(color: Colors.white70))),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Row(
                              children: [
                                GestureDetector(
                                  onTap: () {},
                                  child: CircleAvatar(
                                    radius: 18,
                                    backgroundImage: widget.data['avatar'] != null || widget.data['channelAvatar'] != null
                                        ? NetworkImage('https://88streams.st${widget.data['avatar'] ?? widget.data['channelAvatar']}')
                                        : null,
                                    child: (widget.data['avatar'] == null && widget.data['channelAvatar'] == null) ? const Icon(Icons.person, size: 18) : null,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(child: Text(channel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500))),
                                Consumer<ChatService>(
                                  builder: (context, chat, _) {
                                    if (chat.viewerCount > 0) {
                                      return Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: Text('${chat.viewerCount} viewers', style: const TextStyle(fontSize: 13, color: Colors.grey)),
                                      );
                                    }
                                    return const SizedBox.shrink();
                                  },
                                ),
                                OutlinedButton(onPressed: () => api.toggleFollow(channel), child: Text(following ? 'Following' : 'Follow')),
                              ],
                            ),
                          ),
                          Consumer<ChatService>(
                            builder: (context, chat, _) {
                              if (chat.ticker.isNotEmpty) {
                                return Container(
                                  width: double.infinity,
                                  color: Colors.purple.withOpacity(0.2),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  child: Text(chat.ticker, style: const TextStyle(fontSize: 13)),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                          ),
                          if (!chatOverlay)
                            Expanded(
                              child: Consumer<ChatService>(
                                builder: (context, chat, _) {
                                  if (!chat.connected && chat.error != null) {
                                    return Center(child: Text('Chat error: ${chat.error}', style: const TextStyle(color: Colors.red)));
                                  }
                                  return ListView.builder(
                                    reverse: true,
                                    itemCount: chat.messages.length,
                                    itemBuilder: (_, i) {
                                      final m = chat.messages[chat.messages.length - 1 - i];
                                      final isBroadcaster = m['isBroadcaster'] == true;
                                      final isModerator = m['isModerator'] == true;
                                      final isVip = m['isVip'] == true || m['vip'] == true;
                                      Color nameColor = Colors.white;
                                      if (isBroadcaster) nameColor = Colors.red;
                                      else if (isModerator) nameColor = Colors.green;
                                      else if (isVip) nameColor = Colors.purple;

                                      return ListTile(
                                        dense: true,
                                        title: Row(
                                          children: [
                                            if (isBroadcaster) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.circle, color: Colors.red, size: 12)),
                                            if (isModerator) Padding(
                                              padding: const EdgeInsets.only(right: 4),
                                              child: Image.asset('assets/mod_badge.png', width: 16, height: 16),
                                            ),
                                            if (isVip) Padding(
                                              padding: const EdgeInsets.only(right: 4),
                                              child: Image.asset('assets/vip_badge.png', width: 16, height: 16),
                                            ),
                                            Flexible(
                                              child: Text(
                                                m['username'] ?? '',
                                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: nameColor),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(_relativeTime(m['timestamp'] as int?), style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                          ],
                                        ),
                                        subtitle: Text(m['content'] ?? ''),
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          if (!chatOverlay)
                            Padding(
                              padding: EdgeInsets.fromLTRB(8, 8, 8, MediaQuery.of(context).padding.bottom + 48),
                              child: Row(
                                children: [
                                  Expanded(child: TextField(controller: chatCtrl, decoration: const InputDecoration(hintText: 'Send a message...', border: OutlineInputBorder(), isDense: true))),
                                  IconButton(icon: const Icon(Icons.send), onPressed: sendMessage),
                                ],
                              ),
                            ),
                        ],
                      ),
                      if (chatOverlay)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: MediaQuery.of(context).size.height * 0.4,
                          child: Container(
                            color: Colors.black87,
                            child: Column(
                              children: [
                                Expanded(
                                  child: Consumer<ChatService>(
                                    builder: (context, chat, _) {
                                      return ListView.builder(
                                        reverse: true,
                                        itemCount: chat.messages.length,
                                        itemBuilder: (_, i) {
                                          final m = chat.messages[chat.messages.length - 1 - i];
                                          return Padding(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            child: Text(
                                              '${m['username']}: ${m['content']} (${_relativeTime(m['timestamp'] as int?)})',
                                              style: const TextStyle(color: Colors.white, fontSize: 13),
                                            ),
                                          );
                                        },
                                      );
                                    },
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Row(
                                    children: [
                                      Expanded(child: TextField(controller: chatCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(hintText: 'Send a message...', hintStyle: TextStyle(color: Colors.white54), border: OutlineInputBorder(), isDense: true))),
                                      IconButton(icon: const Icon(Icons.send, color: Colors.white), onPressed: sendMessage),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
      ),
    );
  }
}

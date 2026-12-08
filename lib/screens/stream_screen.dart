import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../services/site_http.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import '../services/api_service.dart';
import '../services/chat_service.dart';
import '../widgets/user_avatar.dart';
import '../widgets/follow_action.dart';
import '../widgets/live_controls.dart';

class MiniPlayer {
  static const platform = MethodChannel('com.streamred.app/pip');
  static Map<String, dynamic>? currentData;
  static String? currentId;
  static VideoPlayerController? controller;
  static ChewieController? chewie;
  static bool isVisible = false;
  static final ValueNotifier<bool> pip = ValueNotifier(false);
  static final ValueNotifier<bool> ended = ValueNotifier(false);
  static Timer? _liveWatch;
  static String? _sentKey;
  static String? _url;
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static bool get isLiveStream => currentData?['isLive'] == true || currentData?['hlsUrl'] != null;

  static bool get isMuted => (controller?.value.volume ?? 1) == 0;

  static Future<void> enterPip() async {
    _syncPipControls(force: true);
    final size = controller?.value.size;
    try {
      await platform.invokeMethod('enterPip', {
        'width': (size != null && size.width > 0) ? size.width.round() : 16,
        'height': (size != null && size.height > 0) ? size.height.round() : 9,
      });
    } catch (_) {}
  }

  static Future<void> togglePlay() async {
    final c = controller;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await _playFromHere(c);
    }
  }

  static Future<void> _playFromHere(VideoPlayerController c) async {
    final v = c.value;
    final atEnd = !isLiveStream && v.duration > Duration.zero && v.position >= v.duration;
    if (atEnd) await c.seekTo(Duration.zero);
    await c.play();
  }

  static void _startLiveWatch(String id) {
    _liveWatch?.cancel();
    _liveWatch = Timer.periodic(const Duration(seconds: 20), (_) => _checkLiveStatus(id));
  }

  static Future<void> _checkLiveStatus(String id) async {
    if (currentId != id || ended.value) {
      _liveWatch?.cancel();
      return;
    }
    try {
      final res = await SiteHttp
          .get(Uri.parse('${ApiService.baseUrl}/api/streams/$id'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 404) {
        _markEnded();
      } else if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['isLive'] == false) _markEnded();
      }
    } catch (_) {}
  }

  static void _markEnded() {
    _liveWatch?.cancel();
    _liveWatch = null;
    ended.value = true;
    controller?.pause();
    revision.value++;
  }

  static Future<void> toggleMute() async {
    final c = controller;
    if (c == null || !c.value.isInitialized) return;
    await c.setVolume(c.value.volume == 0 ? 1.0 : 0.0);
  }

  static Future<void> rewind() async {
    final c = controller;
    if (c == null || !c.value.isInitialized) return;
    final target = c.value.position - const Duration(seconds: kRewindSeconds);
    await c.seekTo(target < Duration.zero ? Duration.zero : target);
  }

  static Future<void> goLive() async {
    final c = controller;
    if (c == null) return;
    final v = c.value;
    if (!v.isInitialized || v.hasError || v.duration <= Duration.zero) {
      restart();
      return;
    }
    final target = v.duration - kLiveEdgeCushion;
    await c.seekTo(target > Duration.zero ? target : v.duration);
    await c.play();
    Future.delayed(const Duration(seconds: 4), () {
      if (controller == c && c.value.hasError) restart();
    });
  }

  static void restart() {
    final id = currentId, data = currentData, url = _url;
    if (id == null || data == null || url == null) return;
    final oldController = controller;
    final oldChewie = chewie;
    oldController?.removeListener(_syncPipControls);
    _build(id, data, url);
    revision.value++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldController?.dispose();
      oldChewie?.dispose();
    });
  }

  static Future<dynamic> _onPlatformCall(MethodCall call) async {
    if (call.method == 'pipAction') {
      switch (call.arguments) {
        case 'mute':
          await toggleMute();
        case 'rewind':
          await rewind();
        case 'live':
          await goLive();
        default:
          await togglePlay();
      }
    } else if (call.method == 'pipChanged') {
      pip.value = call.arguments == true;
    }
  }

  static void _syncPipControls({bool force = false}) {
    final c = controller;
    if (c == null) return;
    final v = c.value;
    final live = isLiveStream;
    final behind = live && isBehindLive(v);
    final key = '${v.isInitialized}|${v.isPlaying}|${v.volume == 0}|$behind';
    if (!force && key == _sentKey) return;
    _sentKey = key;
    platform.invokeMethod('setPipControls', {
      'enabled': v.isInitialized,
      'playing': v.isPlaying,
      'showMute': true,
      'muted': v.volume == 0,
      'showRewind': true,
      'rewindSeconds': kRewindSeconds,
      'showLive': behind,
    }).catchError((_) {});
  }

  static void start(String id, Map<String, dynamic> data, String url) {
    stop();
    _build(id, data, url);
    if (isLiveStream) _startLiveWatch(id);
  }

  static void _build(String id, Map<String, dynamic> data, String url) {
    currentId = id;
    currentData = data;
    _url = url;
    _sentKey = null;
    controller = VideoPlayerController.networkUrl(Uri.parse(url), httpHeaders: SiteHttp.mediaHeaders(url));
    controller!.addListener(_syncPipControls);
    platform.setMethodCallHandler(_onPlatformCall);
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
    _liveWatch?.cancel();
    _liveWatch = null;
    ended.value = false;
    if (controller != null) {
      controller!.removeListener(_syncPipControls);
      platform.setMethodCallHandler(null);
      platform.invokeMethod('setPipControls', {'enabled': false, 'playing': false}).catchError((_) {});
    }
    _sentKey = null;
    _url = null;
    pip.value = false;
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
  final chatFocus = FocusNode();
  late ChatService chatService;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    MiniPlayer.pip.addListener(_onPipChanged);
    MiniPlayer.revision.addListener(_onRevision);
    chatFocus.addListener(_onChatFocusChanged);
    chatService = ChatService();
    final url = widget.data['hlsUrl'] ?? widget.data['videoUrl'] ?? widget.data['url'] ?? widget.data['playbackUrl'];
    if (url != null && url.toString().isNotEmpty && url.toString() != 'null') {
      final full = url.toString().startsWith('http') ? url.toString() : 'https://88streams.st$url';
      MiniPlayer.start(widget.nanoId, widget.data, full);
    }
    _startChat();
  }

  void _onChatFocusChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _startChat() async {
    final api = context.read<ApiService>();
    // Always connect so history and live messages show. Sending still needs login.
    await chatService.connect(widget.nanoId, accessToken: api.token);
  }

  Future<void> sendMessage() async {
    final text = chatCtrl.text.trim();
    if (text.isEmpty) return;
    final api = context.read<ApiService>();
    if (!api.isLoggedIn) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Log in to send chat messages.')),
      );
      return;
    }
    final ok = await chatService.send(widget.nanoId, text);
    if (!mounted) return;
    if (ok) {
      chatCtrl.clear();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            chatService.error ?? 'Could not send message.',
          ),
        ),
      );
    }
  }

  Future<void> openDonateSite() async {
    final uri = Uri.parse('https://88streams.st/');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _onRevision() {
    if (mounted) setState(() {});
  }

  void _onPipChanged() {
    if (mounted) setState(() => inPip = MiniPlayer.pip.value);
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
    MiniPlayer.pip.removeListener(_onPipChanged);
    MiniPlayer.revision.removeListener(_onRevision);
    chatFocus.removeListener(_onChatFocusChanged);
    chatFocus.dispose();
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

    final title = (widget.data['title'] ?? 'Watch').toString();
    final typing = chatFocus.hasFocus;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 8;

    return ChangeNotifierProvider.value(
      value: chatService,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: (inPip || isLandscape)
            ? null
            : AppBar(
                title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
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
            ? (MiniPlayer.controller != null
                ? ColoredBox(
                    color: Colors.black,
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: MiniPlayer.controller!.value.isInitialized ? MiniPlayer.controller!.value.aspectRatio : 16 / 9,
                        child: VideoPlayer(MiniPlayer.controller!),
                      ),
                    ),
                  )
                : const Center(child: Text('No video')))
            : isLandscape
                ? (MiniPlayer.chewie != null
                    ? Stack(
                        children: [
                          Center(child: AspectRatio(aspectRatio: 16 / 9, child: Chewie(controller: MiniPlayer.chewie!))),
                          Positioned(
                            top: 8,
                            left: 8,
                            child: SafeArea(
                              child: Container(
                                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                                child: LiveControlsBar(
                                  controller: MiniPlayer.controller!,
                                  isLive: MiniPlayer.isLiveStream,
                                  compact: true,
                                  onRewind: MiniPlayer.rewind,
                                  onGoLive: MiniPlayer.goLive,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : const Center(child: Text('No video')))
                : Stack(
                    children: [
                      Column(
                        children: [
                          if (MiniPlayer.chewie != null)
                            typing
                                ? SizedBox(
                                    height: 120,
                                    width: double.infinity,
                                    child: ColoredBox(
                                      color: Colors.black,
                                      child: Chewie(controller: MiniPlayer.chewie!),
                                    ),
                                  )
                                : AspectRatio(
                                    aspectRatio: 16 / 9,
                                    child: Chewie(controller: MiniPlayer.chewie!),
                                  )
                          else
                            Container(
                              height: typing ? 80 : 220,
                              color: Colors.black,
                              alignment: Alignment.center,
                              child: const Text('No playback URL',
                                  style: TextStyle(color: Colors.white70)),
                            ),
                          ValueListenableBuilder<bool>(
                            valueListenable: MiniPlayer.ended,
                            builder: (_, isEnded, __) => isEnded
                                ? Container(
                                    width: double.infinity,
                                    color: Colors.grey[900],
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 8, horizontal: 12),
                                    child: const Text(
                                      'This stream has ended.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Colors.white70),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          if (MiniPlayer.controller != null && !typing)
                            LiveControlsBar(
                              controller: MiniPlayer.controller!,
                              isLive: MiniPlayer.isLiveStream,
                              onRewind: MiniPlayer.rewind,
                              onGoLive: MiniPlayer.goLive,
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    UserAvatar.fromMap(
                                      widget.data,
                                      name: channel,
                                      radius: 18,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            channel.isEmpty ? 'Streamer' : channel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Consumer<ChatService>(
                                      builder: (context, chat, _) {
                                        if (chat.viewerCount <= 0) {
                                          return const SizedBox.shrink();
                                        }
                                        return Padding(
                                          padding: const EdgeInsets.only(left: 8),
                                          child: Text(
                                            '${chat.viewerCount} viewers',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: openDonateSite,
                                        child: const Text('Donate'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () => followChannel(
                                            context, api, channel),
                                        child: Text(
                                            following ? 'Following' : 'Follow'),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Consumer<ChatService>(
                            builder: (context, chat, _) {
                              if (chat.ticker.isNotEmpty) {
                                return Container(
                                  width: double.infinity,
                                  color: Colors.purple.withValues(alpha: 0.2),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                  child: Text(chat.ticker,
                                      style: const TextStyle(fontSize: 13)),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                          ),
                          if (!chatOverlay)
                            Expanded(
                              child: Consumer<ChatService>(
                                builder: (context, chat, _) {
                                  if (chat.connecting &&
                                      chat.messages.isEmpty) {
                                    return const Center(
                                        child: CircularProgressIndicator());
                                  }
                                  if (!chat.connected &&
                                      chat.error != null &&
                                      chat.messages.isEmpty) {
                                    return Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              chat.error!,
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                  color: Colors.red),
                                            ),
                                            if (chat.errorDetail != null &&
                                                chat.errorDetail!
                                                    .isNotEmpty) ...[
                                              const SizedBox(height: 8),
                                              Text(
                                                chat.errorDetail!,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  color: Colors.orangeAccent,
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ],
                                            const SizedBox(height: 12),
                                            OutlinedButton(
                                              onPressed: chat.connecting
                                                  ? null
                                                  : () => chat.retry(),
                                              child: const Text('Retry'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }
                                  if (chat.messages.isEmpty) {
                                    return Center(
                                      child: Text(
                                        chat.connected
                                            ? 'No chat messages yet.'
                                            : 'Connecting to chat...',
                                        style: const TextStyle(
                                            color: Colors.grey),
                                      ),
                                    );
                                  }
                                  return ListView.builder(
                                    reverse: true,
                                    keyboardDismissBehavior:
                                        ScrollViewKeyboardDismissBehavior
                                            .onDrag,
                                    itemCount: chat.messages.length,
                                    itemBuilder: (_, i) {
                                      final m = chat.messages[
                                          chat.messages.length - 1 - i];
                                      final isBroadcaster =
                                          m['isBroadcaster'] == true;
                                      final isModerator =
                                          m['isModerator'] == true;
                                      final isVip = m['isVip'] == true ||
                                          m['vip'] == true;
                                      Color nameColor = Colors.white;
                                      if (isBroadcaster) {
                                        nameColor = Colors.red;
                                      } else if (isModerator) {
                                        nameColor = Colors.green;
                                      } else if (isVip) {
                                        nameColor = Colors.purple;
                                      }

                                      return ListTile(
                                        dense: true,
                                        title: Row(
                                          children: [
                                            if (isBroadcaster)
                                              const Padding(
                                                padding:
                                                    EdgeInsets.only(right: 4),
                                                child: Icon(Icons.circle,
                                                    color: Colors.red,
                                                    size: 12),
                                              ),
                                            if (isModerator)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    right: 4),
                                                child: Image.asset(
                                                  'assets/mod_badge.png',
                                                  width: 16,
                                                  height: 16,
                                                ),
                                              ),
                                            if (isVip)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    right: 4),
                                                child: Image.asset(
                                                  'assets/vip_badge.png',
                                                  width: 16,
                                                  height: 16,
                                                ),
                                              ),
                                            Flexible(
                                              child: Text(
                                                m['username'] ?? '',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 13,
                                                  color: nameColor,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              _relativeTime(
                                                  m['timestamp'] as int?),
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.grey),
                                            ),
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
                              padding: EdgeInsets.fromLTRB(8, 8, 8, bottomPad),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: chatCtrl,
                                      focusNode: chatFocus,
                                      textInputAction: TextInputAction.send,
                                      onSubmitted: (_) => sendMessage(),
                                      decoration: const InputDecoration(
                                        hintText: 'Send a message...',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.send),
                                    onPressed: sendMessage,
                                  ),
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
                          height: MediaQuery.sizeOf(context).height *
                              (typing ? 0.55 : 0.4),
                          child: Container(
                            color: Colors.black87,
                            child: Column(
                              children: [
                                Expanded(
                                  child: Consumer<ChatService>(
                                    builder: (context, chat, _) {
                                      return ListView.builder(
                                        reverse: true,
                                        keyboardDismissBehavior:
                                            ScrollViewKeyboardDismissBehavior
                                                .onDrag,
                                        itemCount: chat.messages.length,
                                        itemBuilder: (_, i) {
                                          final m = chat.messages[
                                              chat.messages.length - 1 - i];
                                          return Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 2),
                                            child: Text(
                                              '${m['username']}: ${m['content']} (${_relativeTime(m['timestamp'] as int?)})',
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 13),
                                            ),
                                          );
                                        },
                                      );
                                    },
                                  ),
                                ),
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                      8, 8, 8, bottomPad),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: chatCtrl,
                                          focusNode: chatFocus,
                                          style: const TextStyle(
                                              color: Colors.white),
                                          textInputAction:
                                              TextInputAction.send,
                                          onSubmitted: (_) => sendMessage(),
                                          decoration: const InputDecoration(
                                            hintText: 'Send a message...',
                                            hintStyle: TextStyle(
                                                color: Colors.white54),
                                            border: OutlineInputBorder(),
                                            isDense: true,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.send,
                                            color: Colors.white),
                                        onPressed: sendMessage,
                                      ),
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

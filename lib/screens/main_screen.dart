import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/message_service.dart';
import '../services/push_service.dart';
import 'home_screen.dart';
import 'messages_screen.dart';
import 'search_screen.dart';
import 'profile_screen.dart';
import 'stream_screen.dart';
import '../widgets/live_controls.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int index = 0;
  final screens = const [
    HomeScreen(),
    SearchScreen(),
    MessagesScreen(),
    ProfileScreen()
  ];

  void _applyPushTab() {
    final next = PushDestination.tab.value;
    if (next != null && mounted) setState(() => index = next);
  }

  @override
  void initState() {
    super.initState();
    final api = context.read<ApiService>();
    MessageService.start(api);
    PushService.attach(api);
    PushDestination.tab.addListener(_applyPushTab);
    MiniPlayer.revision.addListener(_onPlayerRevision);
    _applyPushTab();
  }

  void _onPlayerRevision() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    MiniPlayer.revision.removeListener(_onPlayerRevision);
    PushDestination.tab.removeListener(_applyPushTab);
    MessageService.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          screens[index],
          if (MiniPlayer.isVisible && MiniPlayer.controller != null && !MiniPlayer.ended.value)
            Positioned(
              right: 12,
              bottom: 80,
              child: _MiniPlayerCard(
                controller: MiniPlayer.controller!,
                title: MiniPlayer.currentData?['title']?.toString() ?? 'Playing',
                onOpen: () {
                  if (MiniPlayer.currentId != null && MiniPlayer.currentData != null) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => StreamScreen(nanoId: MiniPlayer.currentId!, data: MiniPlayer.currentData!),
                      ),
                    );
                  }
                },
                onClose: () => setState(() => MiniPlayer.stop()),
              ),
            ),
        ],
      ),
      bottomNavigationBar: ValueListenableBuilder<int>(
        valueListenable: MessageService.unread,
        builder: (context, unread, _) => BottomNavigationBar(
          type: BottomNavigationBarType.fixed,
          currentIndex: index,
          onTap: (i) => setState(() => index = i),
          items: [
            const BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
            const BottomNavigationBarItem(icon: Icon(Icons.search), label: 'Search'),
            BottomNavigationBarItem(
              icon: Badge(
                isLabelVisible: unread > 0,
                label: Text(unread > 99 ? '99+' : '$unread'),
                child: const Icon(Icons.mail),
              ),
              label: 'Messages',
            ),
            const BottomNavigationBarItem(icon: Icon(Icons.person), label: 'Profile'),
          ],
        ),
      ),
    );
  }
}

class _MiniPlayerCard extends StatelessWidget {
  final VideoPlayerController controller;
  final String title;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  const _MiniPlayerCard({
    required this.controller,
    required this.title,
    required this.onOpen,
    required this.onClose,
  });

  Widget _button(IconData icon, String tooltip, VoidCallback onPressed) {
    return IconButton(
      icon: Icon(icon, size: 20, color: Colors.white),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 240,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8)],
      ),
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: controller,
        builder: (context, v, _) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onOpen,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                    child: ColoredBox(
                      color: Colors.black,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (v.isInitialized)
                            AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(controller)),
                          if (!v.isInitialized || v.isBuffering)
                            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    _button(
                      v.isPlaying ? Icons.pause : Icons.play_arrow,
                      v.isPlaying ? 'Pause' : 'Play',
                      () => MiniPlayer.togglePlay(),
                    ),
                    _button(
                      v.volume == 0 ? Icons.volume_off : Icons.volume_up,
                      v.volume == 0 ? 'Unmute' : 'Mute',
                      () => MiniPlayer.toggleMute(),
                    ),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: LiveControlsBar(
                          controller: controller,
                          isLive: MiniPlayer.isLiveStream,
                          compact: true,
                          onRewind: MiniPlayer.rewind,
                          onGoLive: MiniPlayer.goLive,
                        ),
                      ),
                    ),
                    _button(Icons.close, 'Close', onClose),
                  ],
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

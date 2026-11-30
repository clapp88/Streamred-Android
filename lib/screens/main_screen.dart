import 'package:flutter/material.dart';
import 'package:chewie/chewie.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/message_service.dart';
import '../services/push_service.dart';
import 'home_screen.dart';
import 'messages_screen.dart';
import 'search_screen.dart';
import 'profile_screen.dart';
import 'stream_screen.dart';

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
    _applyPushTab();
  }

  @override
  void dispose() {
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
          if (MiniPlayer.isVisible && MiniPlayer.chewie != null)
            Positioned(
              right: 12,
              bottom: 80,
              child: GestureDetector(
                onTap: () {
                  if (MiniPlayer.currentId != null && MiniPlayer.currentData != null) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => StreamScreen(nanoId: MiniPlayer.currentId!, data: MiniPlayer.currentData!),
                      ),
                    );
                  }
                },
                child: Container(
                  width: 200,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8)],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: ClipRRect(
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                          child: Chewie(controller: MiniPlayer.chewie!),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                MiniPlayer.currentData?['title'] ?? 'Playing',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: Colors.white),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 18, color: Colors.white),
                              onPressed: () {
                                setState(() => MiniPlayer.stop());
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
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

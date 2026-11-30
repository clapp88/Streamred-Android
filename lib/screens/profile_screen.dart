import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import '../widgets/user_avatar.dart';
import 'channel_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String? _avatar;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAvatar());
  }

  Future<void> _loadAvatar() async {
    final api = context.read<ApiService>();
    var url = UserAvatar.urlFromMap(api.user);
    if (url == null) {
      final name = (api.user?['username'] ?? api.user?['name'])?.toString();
      if (name != null && name.isNotEmpty) {
        url = UserAvatar.urlFromMap(await api.getChannelByUsername(name));
      }
    }
    if (mounted && url != null) setState(() => _avatar = url);
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = context.watch<ApiService>();
    final user = api.user;
    final followed = api.followed.toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
              child: UserAvatar(
                  url: _avatar ?? UserAvatar.urlFromMap(user),
                  name: (user?['username'] ?? user?['name'])?.toString(),
                  radius: 48)),
          const SizedBox(height: 12),
          Center(
              child: Text(user?['username'] ?? user?['name'] ?? 'User',
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold))),
          const SizedBox(height: 4),
          Center(
              child: Text(user?['email'] ?? '',
                  style: TextStyle(color: Colors.grey[400]))),
          const SizedBox(height: 32),
          const Text('Following',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          if (followed.isEmpty)
            const Text('You are not following anyone yet',
                style: TextStyle(color: Colors.grey))
          else
            ...followed.map((c) => ListTile(
                  leading: UserAvatar(name: c, radius: 18),
                  title: Text(c),
                  trailing: const Icon(Icons.check),
                  onTap: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => ChannelScreen(name: c))),
                )),
          const SizedBox(height: 32),
          const Text('Legal',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.description),
            title: const Text('Terms of Service'),
            onTap: () => _openUrl('https://88streams.st/page/terms'),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip),
            title: const Text('Privacy Policy'),
            onTap: () => _openUrl('https://88streams.st/page/privacy-policy'),
          ),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: api.logout, child: const Text('Log Out')),
        ],
      ),
    );
  }
}

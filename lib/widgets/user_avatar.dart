import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../services/site_http.dart';

class UserAvatar extends StatelessWidget {
  final String? url;
  final String? name;
  final double radius;

  const UserAvatar({super.key, this.url, this.name, this.radius = 20});

  static const _keys = [
    'avatar',
    'channelAvatar',
    'avatarUrl',
    'profileImage',
    'profilePicture',
    'userAvatar',
    'senderAvatar',
    'image',
  ];

  static String? resolve(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty || s == 'null') return null;
    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    if (s.startsWith('//')) return 'https:$s';
    return 'https://88streams.st${s.startsWith('/') ? '' : '/'}$s';
  }

  static String? urlFromMap(Map? data) {
    if (data == null) return null;
    for (final k in _keys) {
      final v = resolve(data[k]);
      if (v != null) return v;
    }
    final nested = data['channel'] ?? data['user'];
    if (nested is Map) return urlFromMap(nested);
    return null;
  }

  factory UserAvatar.fromMap(Map? data, {String? name, double radius = 20, Key? key}) {
    return UserAvatar(key: key, url: urlFromMap(data), name: name, radius: radius);
  }

  @override
  Widget build(BuildContext context) {
    final resolved = resolve(url);
    final trimmed = (name ?? '').trim();
    final initial = trimmed.isNotEmpty ? trimmed.characters.first.toUpperCase() : null;
    final fallback = CircleAvatar(
      radius: radius,
      backgroundColor: Colors.grey[800],
      child: initial != null
          ? Text(initial, style: TextStyle(fontSize: radius * 0.9, fontWeight: FontWeight.bold, color: Colors.white))
          : Icon(Icons.person, size: radius * 1.1, color: Colors.white70),
    );
    if (resolved == null) return fallback;
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: resolved,
        httpHeaders: SiteHttp.mediaHeaders(resolved),
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
        placeholder: (_, __) => SizedBox(width: radius * 2, height: radius * 2, child: fallback),
        errorWidget: (_, __, ___) => SizedBox(width: radius * 2, height: radius * 2, child: fallback),
      ),
    );
  }
}

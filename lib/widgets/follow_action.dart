import 'package:flutter/material.dart';
import '../services/api_service.dart';

Future<void> followChannel(BuildContext context, ApiService api, String channel) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final wasFollowing = api.isFollowing(channel);
  final ok = await api.toggleFollow(channel);
  if (!ok) {
    messenger?.showSnackBar(SnackBar(
      content: Text(wasFollowing ? "Couldn't unfollow $channel. Try again." : "Couldn't follow $channel. Try again."),
    ));
  }
}

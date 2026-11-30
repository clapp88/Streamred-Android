import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

const Duration kLiveEdgeCushion = Duration(seconds: 6);
const Duration kBehindLiveThreshold = Duration(seconds: 14);
const int kRewindSeconds = 15;

bool isBehindLive(VideoPlayerValue v) {
  if (!v.isInitialized || v.duration <= Duration.zero) return false;
  return v.duration - v.position > kBehindLiveThreshold;
}

class Rewind15Icon extends StatelessWidget {
  final double size;
  final Color color;
  const Rewind15Icon({super.key, this.size = 24, this.color = Colors.white});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.replay, size: size, color: color),
          Padding(
            padding: EdgeInsets.only(top: size * 0.08),
            child: Text(
              '$kRewindSeconds',
              style: TextStyle(fontSize: size * 0.38, fontWeight: FontWeight.bold, color: color, height: 1),
            ),
          ),
        ],
      ),
    );
  }
}

class LiveControlsBar extends StatelessWidget {
  final VideoPlayerController controller;
  final bool isLive;
  final bool compact;
  final VoidCallback onRewind;
  final VoidCallback onGoLive;

  const LiveControlsBar({
    super.key,
    required this.controller,
    required this.isLive,
    required this.onRewind,
    required this.onGoLive,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, v, _) {
        final behind = isLive && isBehindLive(v);
        final rewind = compact
            ? IconButton(
                tooltip: 'Back $kRewindSeconds seconds',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                icon: const Rewind15Icon(size: 22),
                onPressed: onRewind,
              )
            : TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                icon: const Rewind15Icon(size: 22),
                label: const Text('Back 15s'),
                onPressed: onRewind,
              );

        Widget? live;
        if (isLive) {
          final fontSize = compact ? 11.0 : 13.0;
          live = behind
              ? Material(
                  color: Colors.red,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: onGoLive,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: compact ? 5 : 7),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.skip_next, size: fontSize + 4, color: Colors.white),
                          const SizedBox(width: 4),
                          Text('GO LIVE',
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: fontSize)),
                        ],
                      ),
                    ),
                  ),
                )
              : Padding(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: fontSize - 3, color: Colors.red),
                      const SizedBox(width: 5),
                      Text('LIVE',
                          style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: fontSize)),
                    ],
                  ),
                );
        }

        if (compact) {
          return Row(mainAxisSize: MainAxisSize.min, children: [rewind, if (live != null) live]);
        }
        return Container(
          color: Colors.black,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Row(
            children: [
              rewind,
              const Spacer(),
              if (live != null) live,
            ],
          ),
        );
      },
    );
  }
}

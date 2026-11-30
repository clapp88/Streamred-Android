import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

const String _finder = r'''
function __srVideos(doc, out) {
  try {
    var vs = doc.querySelectorAll('video');
    for (var i = 0; i < vs.length; i++) out.push(vs[i]);
    var fs = doc.querySelectorAll('iframe');
    for (var j = 0; j < fs.length; j++) {
      try { if (fs[j].contentDocument) __srVideos(fs[j].contentDocument, out); } catch (e) {}
    }
  } catch (e) {}
  return out;
}
function __srArea(v) {
  try { var r = v.getBoundingClientRect(); return Math.max(0, r.width) * Math.max(0, r.height); } catch (e) { return 0; }
}
function __srMain() {
  var all = __srVideos(document, []);
  var timed = [];
  var maxDur = 0;
  for (var i = 0; i < all.length; i++) {
    var d = all[i].duration;
    if (isFinite(d) && d > 0) { timed.push(all[i]); if (d > maxDur) maxDur = d; }
  }
  var main = null;
  var best = -1;
  for (var k = 0; k < timed.length; k++) {
    var v = timed[k];
    if (v.duration < maxDur * 0.5) continue;
    var score = __srArea(v) + ((v.currentSrc || v.src) ? 1 : 0) + (v.paused ? 0 : 0.5);
    if (score > best) { best = score; main = v; }
  }
  return { main: main, all: all };
}
''';

const String _statusScript = '''
(function() {
  $_finder
  var r = __srMain();
  var m = r.main;
  if (!m) return JSON.stringify({ ok: false });
  var ad = false;
  for (var i = 0; i < r.all.length; i++) {
    var v = r.all[i];
    if (v !== m && m.paused && !v.paused && v.readyState > 0 && __srArea(v) > 0) ad = true;
  }
  try {
    if (document.querySelector('.ad-showing, .ytp-ad-player-overlay')) ad = true;
  } catch (e) {}
  return JSON.stringify({
    ok: true,
    t: m.currentTime,
    d: m.duration,
    paused: m.paused,
    buffering: !m.paused && m.readyState < 3,
    ad: ad
  });
})()
''';

String _commandScript(String body) => '''
(function() {
  $_finder
  var m = __srMain().main;
  if (!m) return 'none';
  $body
  return 'done';
})()
''';

Future<void> toggleEmbedPlayback(WebViewController controller) async {
  try {
    await controller.runJavaScript(_commandScript('if (m.paused) { m.play(); } else { m.pause(); }'));
  } catch (_) {}
}

Future<void> seekEmbedBy(WebViewController controller, int seconds) async {
  try {
    await controller.runJavaScript(_commandScript(
        'm.currentTime = Math.max(0, Math.min(m.duration || 0, m.currentTime + ($seconds)));'));
  } catch (_) {}
}

Future<bool?> toggleEmbedMute(WebViewController controller) async {
  try {
    final raw = await controller.runJavaScriptReturningResult('''
(function() {
  $_finder
  var m = __srMain().main;
  if (!m) return 'none';
  m.muted = !m.muted;
  return m.muted ? 'muted' : 'unmuted';
})()
''');
    final text = raw.toString();
    if (text.contains('unmuted')) return false;
    if (text.contains('muted')) return true;
  } catch (_) {}
  return null;
}

class EmbedControls extends StatefulWidget {
  final WebViewController controller;
  final bool compact;
  final ValueChanged<bool?>? onPlayingChanged;
  const EmbedControls({super.key, required this.controller, this.compact = false, this.onPlayingChanged});

  @override
  State<EmbedControls> createState() => _EmbedControlsState();
}

class _EmbedControlsState extends State<EmbedControls> {
  bool? _reportedPlaying;
  Timer? _poll;
  bool _busy = false;
  bool _available = false;
  bool _ad = false;
  bool _paused = true;
  bool _buffering = false;
  double _pos = 0;
  double _dur = 0;
  bool _dragging = false;
  double _dragValue = 0;
  int _misses = 0;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(milliseconds: 600), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _reportPlaying(bool? playing) {
    if (_reportedPlaying == playing) return;
    _reportedPlaying = playing;
    widget.onPlayingChanged?.call(playing);
  }

  Object? _decode(Object raw) {
    var value = raw;
    for (var i = 0; i < 2 && value is String; i++) {
      try {
        value = jsonDecode(value);
      } catch (_) {
        break;
      }
    }
    return value;
  }

  Future<void> _refresh() async {
    if (_busy || !mounted) return;
    _busy = true;
    try {
      final raw = await widget.controller.runJavaScriptReturningResult(_statusScript);
      final data = _decode(raw);
      if (!mounted) return;
      if (data is Map && data['ok'] == true) {
        _misses = 0;
        _reportPlaying(data['paused'] != true || data['ad'] == true);
        setState(() {
          _available = true;
          _ad = data['ad'] == true;
          _paused = data['paused'] == true;
          _buffering = data['buffering'] == true;
          _dur = (data['d'] as num).toDouble();
          if (!_dragging) _pos = (data['t'] as num).toDouble();
        });
      } else if (++_misses >= 3) {
        _reportPlaying(null);
        if (_available) setState(() => _available = false);
      }
    } catch (_) {
      if (++_misses >= 3) {
        _reportPlaying(null);
        if (_available && mounted) setState(() => _available = false);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _run(String body) async {
    try {
      await widget.controller.runJavaScript(_commandScript(body));
    } catch (_) {}
    unawaited(_refresh());
  }

  void _togglePlay() => _run('if (m.paused) { m.play(); } else { m.pause(); }');

  void _skip(int seconds) {
    setState(() => _pos = (_pos + seconds).clamp(0, _dur).toDouble());
    _run('m.currentTime = Math.max(0, Math.min(m.duration, m.currentTime + ($seconds)));');
  }

  void _seekTo(double seconds) {
    _run('m.currentTime = ${seconds.toStringAsFixed(2)};');
  }

  String _fmt(double seconds) {
    final d = Duration(seconds: seconds.isFinite ? seconds.round() : 0);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '${d.inMinutes}:$s';
  }

  Widget _skipButton(String label, int seconds) {
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 36),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        foregroundColor: Colors.white,
      ),
      onPressed: () => _skip(seconds),
      child: Text(label, style: const TextStyle(fontSize: 13)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_available || _ad || _dur <= 0) return const SizedBox.shrink();

    final current = (_dragging ? _dragValue : _pos).clamp(0, _dur).toDouble();

    return Container(
      color: Colors.black,
      padding: EdgeInsets.fromLTRB(8, 0, 8, widget.compact ? 0 : 6),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(_fmt(current), style: const TextStyle(color: Colors.white, fontSize: 12)),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      activeTrackColor: Colors.red,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: Colors.red,
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                    ),
                    child: Slider(
                      min: 0,
                      max: _dur,
                      value: current,
                      onChangeStart: (v) => setState(() {
                        _dragging = true;
                        _dragValue = v;
                      }),
                      onChanged: (v) => setState(() => _dragValue = v),
                      onChangeEnd: (v) {
                        setState(() {
                          _pos = v;
                          _dragging = false;
                        });
                        _seekTo(v);
                      },
                    ),
                  ),
                ),
                Text(_fmt(_dur), style: const TextStyle(color: Colors.white, fontSize: 12)),
              ],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _skipButton('-5m', -300),
                  _skipButton('-1m', -60),
                  _skipButton('-10s', -10),
                  IconButton(
                    iconSize: 40,
                    icon: _buffering
                        ? const SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                          )
                        : Icon(
                            _paused ? Icons.play_circle_filled : Icons.pause_circle_filled,
                            color: Colors.white,
                          ),
                    onPressed: _togglePlay,
                  ),
                  _skipButton('+10s', 10),
                  _skipButton('+1m', 60),
                  _skipButton('+5m', 300),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

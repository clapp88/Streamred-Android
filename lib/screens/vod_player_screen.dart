import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../services/api_service.dart';
import 'embed_controls.dart';
import '../services/site_http.dart';

class VodPlayerScreen extends StatefulWidget {
  final Map<String, dynamic> data;
  const VodPlayerScreen({super.key, required this.data});

  @override
  State<VodPlayerScreen> createState() => _VodPlayerScreenState();
}

class _VodPlayerScreenState extends State<VodPlayerScreen>
    with WidgetsBindingObserver {
  static const _pip = MethodChannel('com.streamred.app/pip');
  bool inPip = false;
  bool _autoPipOn = false;
  VideoPlayerController? controller;
  WebViewController? webController;
  bool isEmbed = false;
  bool initialized = false;
  bool failed = false;
  bool showControls = true;
  bool dragging = false;
  double dragValue = 0;
  Timer? hideTimer;
  String? skipHint;
  Timer? hintTimer;
  String? _fullUrl;
  String? _embedUrl;
  double _bottomInset = 0;
  String? _pipKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadInset();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    WakelockPlus.enable();
    _pip.setMethodCallHandler((call) async {
      if (call.method == 'pipAction' && mounted) {
        await _onPipAction(call.arguments?.toString() ?? 'toggle');
        return;
      }
      if (call.method == 'pipChanged' && mounted) {
        final entered = call.arguments == true;
        setState(() {
          inPip = entered;
          if (entered) showControls = false;
        });
        if (entered) WakelockPlus.enable();
      }
    });
    _init();
  }

  @override
  void didChangeMetrics() {
    _loadInset();
  }

  Future<void> _loadInset() async {
    try {
      final v = await _pip.invokeMethod<double>('getBottomOverlap');
      if (mounted && v != null && v != _bottomInset) {
        setState(() => _bottomInset = v);
      }
    } catch (_) {}
  }

  Future<void> _onPipAction(String action) async {
    // Pop-out window only exposes play/pause; system chrome has close + expand.
    final wc = webController;
    final c = controller;
    if (isEmbed) {
      if (wc != null) await toggleEmbedPlayback(wc);
      return;
    }
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
      await c.play();
    }
  }

  Future<void> _setPipControls(bool? playing, {bool force = false}) async {
    final key = '$playing';
    if (!force && _pipKey == key) return;
    _pipKey = key;
    try {
      await _pip.invokeMethod('setPipControls', {
        'enabled': playing != null,
        'playing': playing == true,
      });
    } catch (_) {}
  }

  static const _chromeMobileUa =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/120.0.0.0 Mobile Safari/537.36';

  String? _extractEmbedSrc(String html) {
    final match =
        RegExp(r'''src\s*=\s*["']([^"']+)["']''', caseSensitive: false)
            .firstMatch(html);
    return match?.group(1);
  }

  String _normalizeEmbedSrc(String src) {
    var s = src.trim().replaceAll('&amp;', '&');
    if (s.startsWith('//')) s = 'https:$s';
    if (!s.startsWith('http')) s = 'https://$s';
    s = s.replaceAll('/embed/embed/', '/embed/');
    return s.replaceAllMapped(RegExp(r'([^:/])/{2,}'), (m) => '${m.group(1)}/');
  }

  bool _isYouTubeHost(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.contains('youtube.com') ||
        host.contains('youtu.be') ||
        host.contains('youtube-nocookie.com');
  }

  List<String> _playbackCandidates(Map<String, dynamic> data) {
    final seen = <String>{};
    final out = <String>[];
    void add(dynamic raw) {
      if (raw == null) return;
      final s = raw.toString().trim();
      if (s.isEmpty || s == 'null') return;
      final full = s.startsWith('http') ? s : 'https://88streams.st$s';
      if (seen.add(full)) out.add(full);
    }

    // Prefer progressive file, then HLS mirrors (same order the site uses for
    // uploaded VODs). Dedupes if fields repeat.
    add(data['videoUrl']);
    add(data['url']);
    add(data['playbackUrl']);
    add(data['hlsUrl']);
    return out;
  }

  Future<void> _init() async {
    await SiteHttp.ensureAccess();
    if (!mounted) return;

    Map<String, dynamic> data = Map<String, dynamic>.from(widget.data);
    final nano = data['nanoId']?.toString();
    // List cards are often incomplete or stale — always prefer detail.
    if (nano != null && nano.isNotEmpty) {
      final detail = await ApiService.fetchVideoDetail(nano);
      if (!mounted) return;
      if (detail != null) {
        data = detail;
      }
    }

    final embedHtml = data['inlineEmbedHtml']?.toString();
    if (embedHtml != null && embedHtml.isNotEmpty) {
      final src = _extractEmbedSrc(embedHtml);
      if (src != null && src.isNotEmpty) {
        final embedUrl = _normalizeEmbedSrc(src);
        _embedUrl = embedUrl;
        // YouTube blocks most in-app WebViews ("Video unavailable"). Open the
        // site video page externally so playback matches the website.
        if (_isYouTubeHost(embedUrl)) {
          await _openInBrowser();
          if (mounted) {
            setState(() => failed = true);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'YouTube videos open in your browser — they can’t play inside the app.',
                ),
              ),
            );
          }
          return;
        }
        isEmbed = true;
        // Prefer the site’s own video page (known-good player + cookies) over
        // a bare third-party embed URL, which often fails in Android WebView.
        if (nano != null && nano.isNotEmpty) {
          await _initSitePlayerWebView(nano);
        } else {
          await _initEmbedWebView(embedUrl);
        }
        return;
      }
    }

    final candidates = _playbackCandidates(data);
    if (candidates.isEmpty) {
      if (nano != null && nano.isNotEmpty) {
        // Last resort: site player page (covers odd payloads with no file URL).
        isEmbed = true;
        await _initSitePlayerWebView(nano);
        return;
      }
      if (mounted) setState(() => failed = true);
      return;
    }

    Object? lastError;
    for (final full in candidates) {
      _fullUrl = full;
      final c = VideoPlayerController.networkUrl(
        Uri.parse(full),
        httpHeaders: SiteHttp.mediaHeaders(full),
      );
      try {
        await c.initialize();
        if (!mounted) {
          await c.dispose();
          return;
        }
        await controller?.dispose();
        controller = c;
        c.addListener(_onTick);
        setState(() {
          failed = false;
          initialized = true;
          isEmbed = false;
        });
        c.play();
        _scheduleHide();
        return;
      } catch (e) {
        lastError = e;
        await c.dispose();
      }
    }

    // Native player couldn’t open any URL — refresh BasedFlare once, then fall
    // back to the website player inside a WebView (same path users say works).
    debugPrint('VOD native play failed: $lastError');
    try {
      await SiteHttp.ensureAccess(force: true);
      if (_fullUrl != null) {
        final c = VideoPlayerController.networkUrl(
          Uri.parse(_fullUrl!),
          httpHeaders: SiteHttp.mediaHeaders(_fullUrl!),
        );
        await c.initialize();
        if (!mounted) {
          await c.dispose();
          return;
        }
        controller = c;
        c.addListener(_onTick);
        setState(() {
          failed = false;
          initialized = true;
        });
        c.play();
        _scheduleHide();
        return;
      }
    } catch (_) {}

    if (nano != null && nano.isNotEmpty) {
      isEmbed = true;
      await _initSitePlayerWebView(nano);
      return;
    }
    if (mounted) setState(() => failed = true);
  }

  Future<void> _injectSiteCookies() async {
    await SiteHttp.init();
    final jar = WebViewCookieManager();
    final pow = SiteHttp.basedFlareCookieValue;
    if (pow != null && pow.isNotEmpty) {
      await jar.setCookie(
        WebViewCookie(
          name: '_basedflare_pow',
          value: pow,
          domain: '88streams.st',
          path: '/',
        ),
      );
    }
    for (final e in SiteHttp.sessionCookieMap.entries) {
      await jar.setCookie(
        WebViewCookie(
          name: e.key,
          value: e.value,
          domain: '88streams.st',
          path: '/',
        ),
      );
    }
  }

  Future<void> _initSitePlayerWebView(String nanoId) async {
    await _injectSiteCookies();
    final page = widget.data['isShort'] == true
        ? 'https://88streams.st/shorts/$nanoId'
        : 'https://88streams.st/video/$nanoId';
    _embedUrl = page;
    await _configureAndLoadWebView(page);
  }

  Future<void> _initEmbedWebView(String embedUrl) async {
    await _configureAndLoadWebView(embedUrl);
  }

  Future<void> _configureAndLoadWebView(String url) async {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_chromeMobileUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => initialized = true);
          },
          onWebResourceError: (err) {
            debugPrint('VOD WebView error: ${err.description}');
            if (mounted && !initialized) setState(() => failed = true);
          },
        ),
      );

    if (controller.platform is AndroidWebViewController) {
      final android = controller.platform as AndroidWebViewController;
      android.setMediaPlaybackRequiresUserGesture(false);
    }

    await controller.loadRequest(Uri.parse(url));
    webController = controller;
    if (mounted) {
      setState(() {
        isEmbed = true;
        initialized = true;
        failed = false;
      });
    }
  }

  Future<void> _retry() async {
    controller?.removeListener(_onTick);
    await controller?.dispose();
    controller = null;
    webController = null;
    setState(() {
      failed = false;
      initialized = false;
      isEmbed = false;
    });
    await _init();
  }

  Future<void> _openInBrowser() async {
    final nano = widget.data['nanoId']?.toString();
    final url = nano != null && nano.isNotEmpty
        ? 'https://88streams.st/${widget.data['isShort'] == true ? 'shorts' : 'video'}/$nano'
        : (_fullUrl ?? _embedUrl);
    if (url == null) return;
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _onTick() {
    final playing = controller?.value.isPlaying == true;
    if (playing != _autoPipOn) _syncAutoPip(playing);
    if (controller?.value.isInitialized == true) _setPipControls(playing);
    if (mounted && !dragging) setState(() {});
  }

  Map<String, int> _pipSize() {
    final size = controller?.value.size;
    return {
      'width': (size != null && size.width > 0) ? size.width.round() : 16,
      'height': (size != null && size.height > 0) ? size.height.round() : 9,
    };
  }

  Future<void> _syncAutoPip(bool enabled) async {
    _autoPipOn = enabled;
    try {
      await _pip
          .invokeMethod('setAutoPip', {'enabled': enabled, ..._pipSize()});
    } catch (_) {}
  }

  Future<void> _enterPip() async {
    WakelockPlus.enable();
    try {
      final ok = await _pip.invokeMethod('enterPip', _pipSize());
      if (ok == true && mounted) {
        setState(() {
          inPip = true;
          showControls = false;
        });
      }
    } catch (_) {}
  }

  void _scheduleHide() {
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && controller?.value.isPlaying == true && !dragging) {
        setState(() => showControls = false);
      }
    });
  }

  void _toggleControls() {
    if (isEmbed) return;
    setState(() => showControls = !showControls);
    if (showControls) _scheduleHide();
  }

  void _togglePlay() {
    final c = controller!;
    if (c.value.isPlaying) {
      c.pause();
      hideTimer?.cancel();
    } else {
      if (c.value.position >= c.value.duration) c.seekTo(Duration.zero);
      c.play();
      _scheduleHide();
    }
    setState(() {});
  }

  Future<void> _skip(Duration delta) async {
    final c = controller!;
    final total = c.value.duration;
    var target = c.value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (target > total) target = total;
    await c.seekTo(target);
    _flashHint(delta);
    if (showControls) _scheduleHide();
  }

  void _flashHint(Duration delta) {
    final secs = delta.inSeconds.abs();
    final label =
        secs >= 60 && secs % 60 == 0 ? '${secs ~/ 60} min' : '$secs sec';
    setState(() => skipHint = '${delta.isNegative ? '-' : '+'}$label');
    hintTimer?.cancel();
    hintTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => skipHint = null);
    });
  }

  Future<void> _toggleFullscreen() async {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    if (landscape) {
      await SystemChrome.setPreferredOrientations(
          [DeviceOrientation.portraitUp]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await Future.delayed(const Duration(milliseconds: 300));
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await Future.delayed(const Duration(milliseconds: 300));
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    hintTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _pip.setMethodCallHandler(null);
    _pip.invokeMethod('setAutoPip', {'enabled': false}).catchError((_) {});
    _pip.invokeMethod('setPipControls',
        {'enabled': false, 'playing': false}).catchError((_) {});
    controller?.removeListener(_onTick);
    controller?.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '${d.inMinutes}:$s';
  }

  double get _videoAspect {
    final size = controller!.value.size;
    if (size.width > 0 && size.height > 0) return size.width / size.height;
    final a = controller!.value.aspectRatio;
    return a > 0 ? a : 16 / 9;
  }

  Widget _skipButton(String label, Duration delta, {double size = 22}) {
    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () => _skip(delta),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Text(label,
            style: TextStyle(
                color: Colors.white,
                fontSize: size * 0.6,
                fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _controls() {
    final c = controller!;
    final total = c.value.duration;
    final position = c.value.position > total ? total : c.value.position;
    final maxMs = total.inMilliseconds.toDouble();
    final current = dragging
        ? dragValue
        : position.inMilliseconds.toDouble().clamp(0, maxMs > 0 ? maxMs : 1);
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(8, 24, 8, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(_fmt(Duration(milliseconds: current.toInt())),
                    style: const TextStyle(color: Colors.white, fontSize: 12)),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      activeTrackColor: Colors.red,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: Colors.red,
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 14),
                    ),
                    child: Slider(
                      min: 0,
                      max: maxMs > 0 ? maxMs : 1,
                      value: current.toDouble(),
                      onChangeStart: (v) {
                        hideTimer?.cancel();
                        setState(() {
                          dragging = true;
                          dragValue = v;
                        });
                      },
                      onChanged: (v) => setState(() => dragValue = v),
                      onChangeEnd: (v) async {
                        await c.seekTo(Duration(milliseconds: v.toInt()));
                        if (mounted) setState(() => dragging = false);
                        _scheduleHide();
                      },
                    ),
                  ),
                ),
                Text(_fmt(total),
                    style: const TextStyle(color: Colors.white, fontSize: 12)),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.picture_in_picture_alt,
                      color: Colors.white),
                  tooltip: 'Pop out',
                  onPressed: _enterPip,
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                      landscape ? Icons.fullscreen_exit : Icons.fullscreen,
                      color: Colors.white),
                  onPressed: _toggleFullscreen,
                ),
              ],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _skipButton('-5m', const Duration(minutes: -5)),
                  _skipButton('-1m', const Duration(minutes: -1)),
                  _skipButton('-10s', const Duration(seconds: -10)),
                  IconButton(
                    iconSize: 44,
                    icon: Icon(
                      c.value.isPlaying
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_filled,
                      color: Colors.white,
                    ),
                    onPressed: _togglePlay,
                  ),
                  _skipButton('+10s', const Duration(seconds: 10)),
                  _skipButton('+1m', const Duration(minutes: 1)),
                  _skipButton('+5m', const Duration(minutes: 5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: (landscape || inPip)
          ? null
          : AppBar(
              title: Text(widget.data['title']?.toString() ?? 'Video'),
              actions: [
                if (initialized)
                  IconButton(
                    icon: const Icon(Icons.picture_in_picture_alt),
                    tooltip: 'Pop out',
                    onPressed: _enterPip,
                  ),
                IconButton(
                  icon: const Icon(Icons.open_in_browser),
                  tooltip: 'Open in browser',
                  onPressed: _openInBrowser,
                ),
              ],
            ),
      body: failed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.error_outline,
                        color: Colors.white70, size: 64),
                    const SizedBox(height: 16),
                    const Text(
                      'This video could not be loaded in the app',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 18),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Some videos (especially YouTube embeds) only play in a browser. Try again, or open it on the website.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 14),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton.icon(
                      onPressed: _retry,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Try Again'),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: _openInBrowser,
                      icon: const Icon(Icons.open_in_browser),
                      label: const Text('Open on Website'),
                    ),
                  ],
                ),
              ),
            )
          : isEmbed && webController != null
              ? Padding(
                  padding: EdgeInsets.only(bottom: inPip ? 0 : _bottomInset),
                  child: Column(
                    children: [
                      Expanded(
                          child: WebViewWidget(controller: webController!)),
                      Offstage(
                        offstage: inPip,
                        child: EmbedControls(
                          controller: webController!,
                          compact: landscape,
                          onPlayingChanged: (playing) {
                            _syncAutoPip(playing != false);
                            _setPipControls(playing);
                          },
                        ),
                      ),
                    ],
                  ))
              : !initialized
                  ? const Center(child: CircularProgressIndicator())
                  : LayoutBuilder(
                      builder: (context, box) {
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _toggleControls,
                          onDoubleTapDown: (d) {
                            final left = d.localPosition.dx < box.maxWidth / 2;
                            _skip(Duration(seconds: left ? -10 : 10));
                          },
                          onDoubleTap: () {},
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Center(
                                child: AspectRatio(
                                  aspectRatio: _videoAspect,
                                  child: VideoPlayer(controller!),
                                ),
                              ),
                              if (controller!.value.isBuffering)
                                const Center(
                                    child: CircularProgressIndicator()),
                              if (skipHint != null && !inPip)
                                Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 8),
                                    decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius:
                                            BorderRadius.circular(20)),
                                    child: Text(skipHint!,
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold)),
                                  ),
                                ),
                              if (showControls && !inPip)
                                Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    child: _controls()),
                            ],
                          ),
                        );
                      },
                    ),
    );
  }
}

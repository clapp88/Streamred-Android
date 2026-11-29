import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

class UpdateService {
  // Change this URL to wherever you host the latest version info
  // Example: a raw GitHub file or your own JSON
  static const String versionUrl = 'https://raw.githubusercontent.com/clapp88/Streamred-Android/main/version.json';
  static const String latestReleaseApi = 'https://api.github.com/repos/clapp88/Streamred-Android/releases/latest';
  static const String apkMime = 'application/vnd.android.package-archive';

  static Future<void> checkForUpdate(BuildContext context) async {
    try {
      final info = await PackageInfo.fromPlatform();
      // Split-per-abi builds add an ABI offset (e.g. 2029 for build 29).
      final currentBuild = (int.tryParse(info.buildNumber) ?? 0) % 1000;

      final res = await http.get(Uri.parse(versionUrl)).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return;

      final data = jsonDecode(res.body);
      final latestBuild = data['build'] as int? ?? 0;
      final downloadUrl = data['url'] as String? ?? '';
      final message = data['message'] as String? ?? 'A new version is available.';

      if (latestBuild > currentBuild && downloadUrl.isNotEmpty && context.mounted) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => _UpdateDialog(
            message: message,
            latestBuild: latestBuild,
            fallbackUrl: downloadUrl,
          ),
        );
      }
    } catch (_) {
      // Silent fail — don't block the app if the check fails
    }
  }
}

class _UpdateDialog extends StatefulWidget {
  final String message;
  final int latestBuild;
  final String fallbackUrl;
  const _UpdateDialog({required this.message, required this.latestBuild, required this.fallbackUrl});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

enum _Phase { idle, preparing, downloading, installing, error }

class _UpdateDialogState extends State<_UpdateDialog> {
  _Phase phase = _Phase.idle;
  double progress = 0;
  String? error;
  bool cancelled = false;
  http.Client? client;

  @override
  void dispose() {
    cancelled = true;
    client?.close();
    super.dispose();
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      phase = _Phase.error;
      error = message;
    });
  }

  Future<void> _openFallback() async {
    final uri = Uri.parse(widget.fallbackUrl);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _start() async {
    cancelled = false;
    setState(() {
      phase = _Phase.preparing;
      progress = 0;
      error = null;
    });

    String apkUrl;
    int? expectedSize;
    try {
      final res = await http
          .get(Uri.parse(UpdateService.latestReleaseApi), headers: {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        _fail('Could not reach the update server (${res.statusCode}).');
        return;
      }
      final release = jsonDecode(res.body) as Map<String, dynamic>;
      final tag = release['tag_name']?.toString() ?? '';
      final releaseBuild = int.tryParse(tag.contains('+') ? tag.split('+').last : '') ?? 0;
      if (releaseBuild < widget.latestBuild) {
        _fail('The new version is still being prepared. Please try again in a few minutes.');
        return;
      }
      final assets = (release['assets'] as List?) ?? const [];
      Map? asset;
      for (final a in assets) {
        if (a is Map && a['name']?.toString() == 'app-arm64-v8a-release.apk') asset = a;
      }
      asset ??= assets.cast<Map?>().firstWhere(
            (a) => a?['name']?.toString().endsWith('.apk') ?? false,
            orElse: () => null,
          );
      if (asset == null) {
        _fail('No installer was found for this update.');
        return;
      }
      apkUrl = asset['browser_download_url'].toString();
      expectedSize = asset['size'] is int ? asset['size'] as int : null;
    } catch (_) {
      _fail('Could not reach the update server. Check your connection.');
      return;
    }
    if (cancelled || !mounted) return;

    try {
      final dir = await getTemporaryDirectory();
      final target = File('${dir.path}/streamred-update-${widget.latestBuild}.apk');

      final alreadyThere = await target.exists() && expectedSize != null && await target.length() == expectedSize;
      if (!alreadyThere) {
        await _cleanOldUpdates(dir);
        setState(() => phase = _Phase.downloading);
        client = http.Client();
        final response = await client!.send(http.Request('GET', Uri.parse(apkUrl)));
        if (response.statusCode != 200) {
          _fail('Download failed (${response.statusCode}).');
          return;
        }
        final total = response.contentLength ?? expectedSize ?? 0;
        final part = File('${target.path}.part');
        final sink = part.openWrite();
        var received = 0;
        try {
          await for (final chunk in response.stream) {
            if (cancelled) break;
            sink.add(chunk);
            received += chunk.length;
            if (total > 0 && mounted) setState(() => progress = received / total);
          }
        } finally {
          await sink.close();
        }
        if (cancelled || !mounted) {
          if (await part.exists()) await part.delete();
          return;
        }
        if (expectedSize != null && received != expectedSize) {
          if (await part.exists()) await part.delete();
          _fail('The download was incomplete. Please try again.');
          return;
        }
        await part.rename(target.path);
      }

      if (!mounted) return;
      setState(() => phase = _Phase.installing);
      final result = await OpenFilex.open(target.path, type: UpdateService.apkMime);
      if (!mounted) return;
      if (result.type == ResultType.done) {
        setState(() => phase = _Phase.installing);
      } else {
        _fail('Could not start the installer (${result.message}).');
      }
    } catch (_) {
      if (!cancelled) _fail('The download failed. Please try again.');
    }
  }

  Future<void> _cleanOldUpdates(Directory dir) async {
    try {
      await for (final f in dir.list()) {
        final name = f.path.split('/').last;
        if (f is File && name.startsWith('streamred-update-')) await f.delete();
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final busy = phase == _Phase.preparing || phase == _Phase.downloading;

    Widget content;
    switch (phase) {
      case _Phase.idle:
        content = Text(widget.message);
        break;
      case _Phase.preparing:
        content = const Row(children: [
          SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 16),
          Expanded(child: Text('Getting the update ready...')),
        ]);
        break;
      case _Phase.downloading:
        content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Downloading update... ${(progress * 100).clamp(0, 100).toStringAsFixed(0)}%'),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: progress > 0 ? progress : null),
          ],
        );
        break;
      case _Phase.installing:
        content = const Text(
          'Confirm the installation when Android asks. If Android says installs from this app are blocked, '
          'allow it in Settings, come back and tap Install again.',
        );
        break;
      case _Phase.error:
        content = Text(error ?? 'Something went wrong.');
        break;
    }

    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: const Text('Update Available'),
        content: content,
        actions: [
          if (busy)
            TextButton(
              onPressed: () {
                cancelled = true;
                client?.close();
                Navigator.pop(context);
              },
              child: const Text('Cancel'),
            )
          else
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(phase == _Phase.installing ? 'Close' : 'Later'),
            ),
          if (phase == _Phase.error)
            TextButton(
              onPressed: _openFallback,
              child: const Text('Open GitHub'),
            ),
          if (!busy)
            ElevatedButton(
              onPressed: _start,
              child: Text(
                phase == _Phase.error
                    ? 'Try Again'
                    : phase == _Phase.installing
                        ? 'Install'
                        : 'Update',
              ),
            ),
        ],
      ),
    );
  }
}

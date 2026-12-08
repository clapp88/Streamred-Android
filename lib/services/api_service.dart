import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'push_service.dart';
import 'site_http.dart';

bool _filled(dynamic value) {
  final text = value?.toString() ?? '';
  return text.isNotEmpty && text != 'null';
}

/// Uploaded videos have a file URL. Embedded videos have markup or videoType 2
/// and no file, so both count as something the player can open.
bool categoryItemIsPlayable(Map item) {
  if (_filled(item['videoUrl']) ||
      _filled(item['hlsUrl']) ||
      _filled(item['url']) ||
      _filled(item['playbackUrl']) ||
      _filled(item['inlineEmbedHtml'])) {
    return true;
  }
  final type = item['videoType'];
  return type == 2 || type == '2';
}

class ApiService extends ChangeNotifier {
  static const String baseUrl = 'https://88streams.st';
  String? _token;
  Map<String, dynamic>? user;
  final Set<String> followed = {};

  bool get isLoggedIn => _token != null && _token!.isNotEmpty;
  String? get token => _token;

  Future<void> loadToken() async {
    await SiteHttp.init();
    // Best-effort: unlock the BasedFlare gate before the first API calls.
    try {
      await SiteHttp.ensureAccess();
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString('auth_token');
    final saved = prefs.getStringList('followed') ?? [];
    followed.addAll(saved);
    if (isLoggedIn) {
      await fetchMe();
      syncFollows();
    }
    notifyListeners();
  }

  Future<void> saveToken(String token) async {
    _token = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('auth_token', token);
    await fetchMe();
    notifyListeners();
    syncFollows();
  }

  Future<void> logout() async {
    await PushService.unregisterFromServer(this);
    _token = null;
    user = null;
    followed.clear();
    _channelRefs.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('followed');
    await SiteHttp.clearSessionCookies();
    notifyListeners();
  }

  final Map<String, String> _channelRefs = {};

  Future<void> _saveFollowed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('followed', followed.toList());
  }

  Future<String?> _followRef(String channel) async {
    final cached = _channelRefs[channel];
    if (cached != null) return cached;
    final info = await getChannelByUsername(channel);
    if (info == null) return null;
    final ref = (info['nanoId'] ?? info['id'])?.toString();
    if (ref != null && ref.isNotEmpty) _channelRefs[channel] = ref;
    if (info['isFollowing'] is bool) {
      applyFollowState(channel, info['isFollowing'] == true);
    }
    return ref;
  }

  void applyFollowState(String channel, bool isFollowing) {
    final changed = isFollowing ? followed.add(channel) : followed.remove(channel);
    if (changed) {
      _saveFollowed();
      notifyListeners();
    }
  }

  /// Follows or unfollows a channel. Returns false when the server rejected
  /// the change, in which case the local state is rolled back.
  Future<bool> toggleFollow(String channel) async {
    final wasFollowing = followed.contains(channel);
    if (wasFollowing) {
      followed.remove(channel);
    } else {
      followed.add(channel);
    }
    await _saveFollowed();
    notifyListeners();
    if (!isLoggedIn) return true;

    var ok = false;
    try {
      final ref = await _followRef(channel);
      if (ref != null) {
        final uri = Uri.parse('$baseUrl/api/channels/$ref/follow');
        final res = wasFollowing
            ? await SiteHttp.delete(uri, headers: headers)
            : await SiteHttp.post(uri, headers: headers);
        ok = res.statusCode >= 200 && res.statusCode < 300;
      }
    } catch (_) {}

    if (!ok) {
      if (wasFollowing) {
        followed.add(channel);
      } else {
        followed.remove(channel);
      }
      await _saveFollowed();
      notifyListeners();
    }
    return ok;
  }

  bool isFollowing(String channel) => followed.contains(channel);

  Map<String, String> get headers {
    final h = {'Content-Type': 'application/json'};
    if (_token != null && _token!.isNotEmpty) h['Authorization'] = 'Bearer $_token';
    return h;
  }

  Future<bool> login(String username, String password) async {
    try {
      await SiteHttp.ensureAccess();
      // Use dart:io so we can read each Set-Cookie line. The website login
      // establishes a cookie session that `/ws/chat` requires for SendMessage;
      // the JWT alone is not enough on that hub.
      final client = HttpClient();
      try {
        final req = await client.postUrl(Uri.parse('$baseUrl/api/auth/login'));
        req.followRedirects = false;
        final headers = SiteHttp.headers({
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        });
        headers.forEach(req.headers.set);
        req.write(jsonEncode({'username': username, 'password': password}));
        final res = await req.close().timeout(const Duration(seconds: 25));
        final setCookies = res.headers['set-cookie'] ?? const <String>[];
        await SiteHttp.ingestSetCookieHeaders(setCookies);
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode != 200) return false;
        final data = jsonDecode(body);
        if (data is! Map) return false;
        final token = data['token'] ??
            data['access_token'] ??
            data['jwt'] ??
            data['accessToken'] ??
            data['bearer'];
        if (token == null || token.toString().isEmpty) return false;
        await saveToken(token.toString());
        // Confirm the cookie session stuck (same check the website does).
        try {
          final me = await SiteHttp.get(
            Uri.parse('$baseUrl/api/auth/me'),
            headers: {'Accept': 'application/json'},
          );
          if (me.statusCode == 200) {
            await SiteHttp.ingestHttpResponseCookies(me);
          }
        } catch (_) {}
        return true;
      } finally {
        client.close(force: true);
      }
    } catch (e) {
      debugPrint('Login failed: $e');
    }
    return false;
  }

  Future<void> fetchMe() async {
    if (!isLoggedIn) return;
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/auth/me'), headers: headers);
      if (res.statusCode == 200) {
        user = jsonDecode(res.body);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<List> getStreams({int limit = 40}) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/streams?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<List> getVideos({int limit = 40}) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/videos?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  static Future<Map<String, dynamic>?> fetchVideoDetail(String nanoId) async {
    try {
      final res = await SiteHttp
          .get(Uri.parse('$baseUrl/api/videos/$nanoId'))
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map) return Map<String, dynamic>.from(data);
      }
    } catch (_) {}
    return null;
  }

  Future<Map?> getChannelByUsername(String username) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/channels/@$username'), headers: headers);
      if (res.statusCode == 200) {
        return jsonDecode(res.body);
      }
    } catch (_) {}
    return null;
  }

  Future<List> getChannelVideos(String channelNanoId, {int limit = 50}) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/channels/$channelNanoId/videos?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> getVideosPaged({int limit = 30, int offset = 0}) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/videos?limit=$limit&offset=$offset'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data is List ? data : (data['data'] ?? []);
        return {
          'data': list is List ? list : [],
          'hasMore': data is Map ? (data['hasMore'] == true) : false,
          'total': data is Map ? (data['total'] ?? 0) : 0,
        };
      }
    } catch (_) {}
    return {'data': [], 'hasMore': false, 'total': 0};
  }

  Future<List> getChannels({int limit = 100}) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/channels?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<List> getCategories() async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/categories'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<List> getCategoryContent(String idOrName) async {
    final page = await getCategoryContentPaged(idOrName, limit: 150);
    return (page['data'] as List?) ?? [];
  }

  /// Category pages come from /api/videos, which honors offset and includes
  /// embedded videos. /api/categories/{name}/browse ignores offset and repeats
  /// its first page, so it is not used here.
  Future<Map<String, dynamic>> getCategoryContentPaged(String idOrName, {int limit = 30, int offset = 0}) async {
    try {
      final encoded = Uri.encodeComponent(idOrName);
      final res = await SiteHttp.get(
        Uri.parse('$baseUrl/api/videos?category=$encoded&limit=$limit&offset=$offset'),
        headers: headers,
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data is List ? data : (data is Map ? (data['data'] ?? []) : []);
        return {
          'data': list is List ? list : [],
          'hasMore': data is Map && data['hasMore'] == true,
          'total': data is Map ? (data['total'] ?? 0) : 0,
        };
      }
    } catch (_) {}
    return {'data': [], 'hasMore': false, 'total': 0};
  }

  Future<void> syncFollows() async {
    if (!isLoggedIn) return;
    try {
      final res = await SiteHttp
          .get(Uri.parse('$baseUrl/api/channels?limit=2000'), headers: headers)
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) return;
      final data = jsonDecode(res.body);
      final list = data is List ? data : (data['data'] ?? []);
      final server = <String>{};
      for (final item in list) {
        if (item is! Map) continue;
        final name = (item['username'] ?? item['name'])?.toString();
        if (name == null || name.isEmpty) continue;
        final ref = (item['nanoId'] ?? item['id'])?.toString();
        if (ref != null && ref.isNotEmpty) _channelRefs[name] = ref;
        if (item['isFollowingChannel'] == true) server.add(name);
      }
      followed
        ..clear()
        ..addAll(server);
      await _saveFollowed();
      notifyListeners();
    } catch (_) {}
  }

  Future<List> getShorts({int limit = 80}) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/shorts?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> getShortsPaged({int limit = 30, String? cursor}) async {
    try {
      var url = '$baseUrl/api/shorts?limit=$limit';
      if (cursor != null && cursor.isNotEmpty) {
        url += '&cursor=${Uri.encodeComponent(cursor)}';
      }
      final res = await SiteHttp.get(Uri.parse(url), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = data is List ? data : (data['data'] ?? []);
        return {
          'data': list is List ? list : [],
          'nextCursor': data is Map ? data['nextCursor']?.toString() : null,
          'hasMore': data is Map ? (data['hasMore'] == true) : false,
        };
      }
    } catch (_) {}
    return {'data': [], 'nextCursor': null, 'hasMore': false};
  }

  Future<Map> search(String query) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/search?q=${Uri.encodeComponent(query)}&limit=40'), headers: headers);
      if (res.statusCode == 200) return jsonDecode(res.body);
    } catch (_) {}
    return {};
  }

  Future<List> getChat(String id) async {
    try {
      final res = await SiteHttp.get(Uri.parse('$baseUrl/api/streams/$id/chat?limit=80'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is List) return data;
        return data['data'] ?? data['messages'] ?? data['chat'] ?? [];
      }
    } catch (_) {}
    return [];
  }

  Future<bool> sendChat(String id, String message) async {
    if (!isLoggedIn) return false;
    try {
      final res = await SiteHttp.post(
        Uri.parse('$baseUrl/api/streams/$id/chat'),
        headers: headers,
        body: jsonEncode({'message': message}),
      );
      return res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204;
    } catch (_) {}
    return false;
  }
}

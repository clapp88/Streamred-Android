import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'push_service.dart';

class ApiService extends ChangeNotifier {
  static const String baseUrl = 'https://88streams.st';
  String? _token;
  Map<String, dynamic>? user;
  final Set<String> followed = {};

  bool get isLoggedIn => _token != null && _token!.isNotEmpty;
  String? get token => _token;

  Future<void> loadToken() async {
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
            ? await http.delete(uri, headers: headers)
            : await http.post(uri, headers: headers);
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
      final res = await http.post(
        Uri.parse('$baseUrl/api/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username, 'password': password}),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final token = data['token'] ?? data['access_token'] ?? data['jwt'] ?? data['accessToken'] ?? data['bearer'];
        if (token != null && token.toString().isNotEmpty) {
          await saveToken(token.toString());
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  Future<void> fetchMe() async {
    if (!isLoggedIn) return;
    try {
      final res = await http.get(Uri.parse('$baseUrl/api/auth/me'), headers: headers);
      if (res.statusCode == 200) {
        user = jsonDecode(res.body);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<List> getStreams({int limit = 40}) async {
    try {
      final res = await http.get(Uri.parse('$baseUrl/api/streams?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<List> getVideos({int limit = 40}) async {
    try {
      final res = await http.get(Uri.parse('$baseUrl/api/videos?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  static Future<Map<String, dynamic>?> fetchVideoDetail(String nanoId) async {
    try {
      final res = await http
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
      final res = await http.get(Uri.parse('$baseUrl/api/channels/@$username'), headers: headers);
      if (res.statusCode == 200) {
        return jsonDecode(res.body);
      }
    } catch (_) {}
    return null;
  }

  Future<List> getChannelVideos(String channelNanoId, {int limit = 50}) async {
    try {
      final res = await http.get(Uri.parse('$baseUrl/api/channels/$channelNanoId/videos?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> getVideosPaged({int limit = 30, int offset = 0}) async {
    try {
      final res = await http.get(Uri.parse('$baseUrl/api/videos?limit=$limit&offset=$offset'), headers: headers);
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
      final res = await http.get(Uri.parse('$baseUrl/api/channels?limit=$limit'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<List> getCategories() async {
    try {
      final res = await http.get(Uri.parse('$baseUrl/api/categories'), headers: headers);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data is List ? data : (data['data'] ?? []);
      }
    } catch (_) {}
    return [];
  }

  Future<List> getCategoryContent(String idOrName) async {
    try {
      final encoded = Uri.encodeComponent(idOrName);
      final urls = [
        '$baseUrl/api/categories/$encoded/browse',
        '$baseUrl/api/videos?category=$encoded&limit=150',
        '$baseUrl/api/streams?category=$encoded&limit=150',
      ];
      for (final url in urls) {
        final res = await http.get(Uri.parse(url), headers: headers);
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          final list = data is List ? data : (data['data'] ?? data['streams'] ?? data['videos'] ?? []);
          if (list is List && list.isNotEmpty) return list;
        }
      }
    } catch (_) {}
    return [];
  }

  Future<Map<String, dynamic>> getCategoryContentPaged(String idOrName, {int limit = 30, int offset = 0}) async {
    try {
      final encoded = Uri.encodeComponent(idOrName);
      final urls = [
        '$baseUrl/api/categories/$encoded/browse?limit=$limit&offset=$offset',
        '$baseUrl/api/videos?category=$encoded&limit=$limit&offset=$offset',
      ];
      for (final url in urls) {
        final res = await http.get(Uri.parse(url), headers: headers);
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          List list = [];
          bool hasMore = false;
          int total = 0;
          if (data is Map) {
            if (data['videos'] is Map) {
              list = data['videos']['data'] ?? [];
              hasMore = data['videos']['hasMore'] == true;
              total = data['videos']['total'] ?? 0;
            } else {
              list = data['data'] ?? data['videos'] ?? [];
              hasMore = data['hasMore'] == true;
              total = data['total'] ?? 0;
            }
          } else if (data is List) {
            list = data;
          }
          if (list.isNotEmpty) {
            return {'data': list, 'hasMore': hasMore, 'total': total};
          }
        }
      }
    } catch (_) {}
    return {'data': [], 'hasMore': false, 'total': 0};
  }

  Future<void> syncFollows() async {
    if (!isLoggedIn) return;
    try {
      final res = await http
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
      final res = await http.get(Uri.parse('$baseUrl/api/shorts?limit=$limit'), headers: headers);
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
      final res = await http.get(Uri.parse(url), headers: headers);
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
      final res = await http.get(Uri.parse('$baseUrl/api/search?q=${Uri.encodeComponent(query)}&limit=40'), headers: headers);
      if (res.statusCode == 200) return jsonDecode(res.body);
    } catch (_) {}
    return {};
  }

  Future<List> getChat(String id) async {
    try {
      final res = await http.get(Uri.parse('$baseUrl/api/streams/$id/chat?limit=80'), headers: headers);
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
      final res = await http.post(
        Uri.parse('$baseUrl/api/streams/$id/chat'),
        headers: headers,
        body: jsonEncode({'message': message}),
      );
      return res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204;
    } catch (_) {}
    return false;
  }
}

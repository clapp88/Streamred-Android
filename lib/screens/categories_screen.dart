import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/api_service.dart';
import 'vod_player_screen.dart';
import '../services/site_http.dart';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  List categories = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final list = await context.read<ApiService>().getCategories();
    if (mounted) setState(() { categories = list; loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              itemCount: categories.length,
              itemBuilder: (_, i) {
                final c = categories[i];
                final name = c['name'] ?? c['title'] ?? c['id']?.toString() ?? 'Category';
                return ListTile(
                  title: Text(name),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.push(context, MaterialPageRoute(builder: (_) => CategoryBrowseScreen(name: name)));
                  },
                );
              },
            ),
    );
  }
}

class CategoryBrowseScreen extends StatefulWidget {
  final String name;
  const CategoryBrowseScreen({super.key, required this.name});

  @override
  State<CategoryBrowseScreen> createState() => _CategoryBrowseScreenState();
}

class _CategoryBrowseScreenState extends State<CategoryBrowseScreen> {
  List items = [];
  bool loading = true;
  bool loadingMore = false;
  bool hasMore = true;
  int offset = 0;
  final int pageSize = 30;
  final Set<String> _seen = {};
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    load(reset: true);
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200 && !loadingMore && hasMore) {
      load(reset: false);
    }
  }

  Future<void> load({bool reset = false}) async {
    if (loadingMore) return;
    if (reset) {
      offset = 0;
      hasMore = true;
      _seen.clear();
      setState(() { loading = true; items = []; });
    } else {
      setState(() => loadingMore = true);
    }

    final result = await context.read<ApiService>().getCategoryContentPaged(widget.name, limit: pageSize, offset: offset);
    final list = (result['data'] as List?) ?? [];
    final more = result['hasMore'] == true;

    final valid = <dynamic>[];
    for (final item in list) {
      if (item is! Map || !categoryItemIsPlayable(item)) continue;
      final id = item['nanoId']?.toString();
      if (id != null && id.isNotEmpty && !_seen.add(id)) continue;
      valid.add(item);
    }

    valid.shuffle(Random());

    if (mounted) {
      setState(() {
        if (reset) {
          items = valid;
        } else {
          items.addAll(valid);
        }
        offset += list.length;
        hasMore = more && list.isNotEmpty && valid.isNotEmpty;
        loading = false;
        loadingMore = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? const Center(child: Text('No content in this category'))
              : ListView.builder(
                  controller: _scrollController,
                  itemCount: items.length + (hasMore ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i == items.length) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final item = items[i];
                    final thumb = item['thumbnail'] ?? item['thumb'] ?? item['image'];
                    final thumbUrl = thumb != null ? (thumb.toString().startsWith('http') ? thumb : 'https://88streams.st$thumb') : null;

                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: InkWell(
                        onTap: () {
                          Navigator.push(context, MaterialPageRoute(builder: (_) => VodPlayerScreen(data: Map<String, dynamic>.from(item))));
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (thumbUrl != null)
                              ClipRRect(
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                                child: AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: CachedNetworkImage(
                                    imageUrl: thumbUrl,
                                                httpHeaders: SiteHttp.mediaHeaders(thumbUrl),
                                    fit: BoxFit.cover,
                                    placeholder: (_, __) => Container(color: Colors.grey[900]),
                                    errorWidget: (_, __, ___) => Container(color: Colors.grey[900], child: const Icon(Icons.image)),
                                  ),
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(item['title'] ?? 'Untitled', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
                                  const SizedBox(height: 4),
                                  Text(item['channelName'] ?? '', style: const TextStyle(color: Colors.grey, fontSize: 13)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

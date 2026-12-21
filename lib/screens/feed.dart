import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/feed.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/links.dart';
import '../widgets/motion.dart';
import 'profile.dart';
import 'routes.dart';

/// Feed: aktivitas terbaru RAVE (playlist publik, event, live, podcast, berita) dengan filter kategori,
/// halaman berikut via `next_cursor`, dan tarik-segarkan. Publik (tamu boleh).
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  static const _pageSize = 20;
  final _scroll = ScrollController();
  FeedCategory cat = FeedCategory.all;
  List<FeedItem> items = const [];
  String? cursor;
  bool loading = true, more = false, degraded = false, moreFailed = false;
  Object? error;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.extentAfter < 600) _loadMore();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<FeedPage> _fetch(String? after) async {
    final q = {'category': cat.api, 'limit': '$_pageSize', 'cursor': ?after};
    return FeedPage.fromJson(await App.read(context).api.get('/v1/feed', query: q));
  }

  Future<void> _load({bool refresh = false}) async {
    final gen = ++_gen;
    if (!refresh) setState(() => (loading = true, error = null));
    try {
      final p = await _fetch(null);
      if (!mounted || gen != _gen) return;
      setState(() => (items = p.items, cursor = p.nextCursor, degraded = p.degraded, loading = false, error = null, more = false, moreFailed = false));
    } catch (e) {
      if (!mounted || gen != _gen) return;
      // Segarkan gagal tapi data lama ada → pertahankan; muat awal gagal → layar galat.
      setState(() => (loading = false, error = items.isEmpty || !refresh ? e : null));
    }
  }

  Future<void> _loadMore() async {
    if (cursor == null || more || loading || moreFailed) return;
    final gen = _gen;
    setState(() => more = true);
    try {
      final p = await _fetch(cursor);
      if (!mounted || gen != _gen) return;
      final seen = {for (final i in items) i.id};
      setState(() => (items = [...items, for (final i in p.items) if (seen.add(i.id)) i], cursor = p.nextCursor, more = false, degraded = degraded || p.degraded));
    } catch (_) {
      if (!mounted || gen != _gen) return;
      setState(() => (more = false, moreFailed = true));
    }
  }

  void _select(FeedCategory c) {
    if (c == cat) return;
    setState(() => (cat = c, items = const [], cursor = null, degraded = false));
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load();
  }

  String _label(S s, FeedCategory c) => switch (c) {
        FeedCategory.all => s.feedAll,
        FeedCategory.playlists => s.playlists,
        FeedCategory.events => s.feedEvents,
        FeedCategory.live => s.live,
        FeedCategory.podcasts => s.podcasts,
        FeedCategory.news => s.feedNews,
      };

  void _open(FeedItem it) {
    final r = it.route;
    if (r != null) return openItem(context, r.$1, r.$2);
    final w = it.webPath;
    if (w != null) openUrl('${App.read(context).api.base}$w');
  }

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).s;
    final Widget body;
    if (loading && items.isEmpty) {
      body = const ListSkeleton();
    } else if (error != null && items.isEmpty) {
      body = ErrorState(message: friendlyError(s, error!), retry: _load);
    } else {
      body = RaveRefresh(
        onRefresh: () => _load(refresh: true),
        child: ListView(
          key: const ValueKey('feed-list'),
          controller: _scroll,
          physics: raveVerticalPhysics,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (degraded) _Notice(s.feedDegraded),
            if (items.isEmpty) EmptyState(s.feedEmpty, body: s.feedEmptyBody),
            for (final it in items) _FeedCard(item: it, s: s, onTap: () => _open(it)),
            if (more) const Padding(padding: EdgeInsets.all(20), child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)))),
            if (moreFailed)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Center(child: OutlineButton(label: s.retry, onTap: () => setState(() => (moreFailed = false, _loadMore())))),
              ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: FitTitle(s.feed, size: 26, minSize: 18)),
      body: Column(children: [
        RaveChoiceChips<FeedCategory>(
          value: cat,
          onChanged: _select,
          options: [for (final c in FeedCategory.values) (value: c, label: _label(s, c), icon: null, dot: c == FeedCategory.live)],
        ),
        Expanded(child: body),
      ]),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Rave.mustard.withValues(alpha: 0.14), border: Border.all(color: Rave.mustard)),
        child: Row(children: [
          const Icon(Icons.info_outline_rounded, size: 18, color: Rave.mustard),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: Rave.body(size: 12.5, color: context.rc.text))),
        ]),
      );
}

class _FeedCard extends StatelessWidget {
  const _FeedCard({required this.item, required this.s, required this.onTap});
  final FeedItem item;
  final S s;
  final VoidCallback onTap;

  IconData get _icon => switch (item.kind) {
        'playlist' => Icons.queue_music_rounded,
        'event' => Icons.confirmation_number_outlined,
        'live' => Icons.sensors_rounded,
        'podcast' => Icons.mic_none_rounded,
        _ => Icons.newspaper_rounded,
      };

  String get _kindLabel => switch (item.kind) {
        'playlist' => s.playlists,
        'event' => s.feedEvents,
        'live' => s.live,
        'podcast' => s.podcasts,
        _ => s.feedNews,
      };

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final when = item.occurredAt == null ? null : fmtDay(item.occurredAt!.toIso8601String(), s.id);
    final byline = [if (item.actorName != null) s.feedBy(item.actorName!), ?when].join(' · ');
    return Semantics(
      button: true,
      label: '$_kindLabel: ${item.title}',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 88),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Stack(children: [
                Cover(item.imageUrl, size: 72, radius: 4, placeholderIcon: _icon),
                if (item.isLive)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      color: Rave.berry,
                      child: Text('LIVE', style: Rave.label(size: 9.5, color: Rave.paper)),
                    ),
                  ),
              ]),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(_icon, size: 13, color: item.isLive ? Rave.berry : rc.accent),
                    const SizedBox(width: 5),
                    Flexible(child: Text(_kindLabel.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.label(size: 10, color: item.isLive ? Rave.berry : rc.muted))),
                    if (item.isLive && item.viewers != null) Text('  ·  ${s.feedWatching(item.viewers!)}', style: Rave.body(size: 11, color: rc.muted)),
                  ]),
                  const SizedBox(height: 3),
                  Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.body(size: 15, weight: FontWeight.w800, color: rc.text)),
                  if (item.subtitle != null) Text(item.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.body(size: 12.5, color: rc.muted, height: 1.3)),
                  if (byline.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(byline, maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.body(size: 11.5, color: rc.subtle))),
                ]),
              ),
              if (item.route == null) Padding(padding: const EdgeInsets.only(left: 6, top: 2), child: Icon(Icons.open_in_new_rounded, size: 16, color: rc.subtle)),
            ]),
          ),
        ),
      ),
    );
  }
}

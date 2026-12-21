import 'models.dart';

/// Kategori feed (`GET /v1/feed?category=`, ADR-0008).
enum FeedCategory {
  all('all'),
  playlists('playlists'),
  events('events'),
  live('live'),
  podcasts('podcasts'),
  news('news');

  const FeedCategory(this.api);
  final String api;
}

/// Satu item feed aktivitas (bentuk seragam dari server).
class FeedItem {
  const FeedItem({required this.id, required this.kind, required this.title, this.subtitle, this.imageUrl, this.actorName, this.targetType, this.targetId, this.targetSlug, this.occurredAt, this.isLive = false, this.viewers, this.meta = const {}});

  final String id, kind, title;
  final String? subtitle, imageUrl, actorName, targetType, targetId, targetSlug;
  final DateTime? occurredAt;
  final bool isLive;
  final int? viewers;
  final Json meta;

  factory FeedItem.fromJson(Json j) {
    final target = _map(j['target']);
    final meta = _map(j['meta']);
    final actor = j['actor'] is Map ? _map(j['actor']) : null;
    final kind = '${j['kind'] ?? ''}';
    return FeedItem(
      id: '${j['id'] ?? ''}',
      kind: kind,
      title: '${j['title'] ?? ''}',
      subtitle: _str(j['subtitle']),
      imageUrl: _str(j['image_url']),
      actorName: actor == null ? null : _str(actor['name']),
      targetType: _str(target['type']),
      targetId: _str(target['id']),
      targetSlug: _str(target['slug']),
      occurredAt: parseFeedTime(_str(j['occurred_at'])),
      isLive: kind == 'live' && meta['is_live'] == true,
      viewers: (meta['viewers'] as num?)?.toInt(),
      meta: meta,
    );
  }

  /// Layar bawaan: `(kind, id)` untuk `openItem`; null → tak ada layar di app (event/berita → web, lihat [webPath]).
  (String, String)? get route {
    final id = targetId;
    if (id == null) return null;
    return switch (targetType) {
      'playlist' => ('playlist', id),
      'stream' => ('live', id),
      'episode' => ('episode', id),
      _ => null,
    };
  }

  /// Path web untuk item tanpa layar di app.
  String? get webPath {
    final key = targetSlug ?? targetId;
    if (key == null) return null;
    return switch (targetType) {
      'event' => '/events/$key',
      'article' => '/berita/$key',
      _ => null,
    };
  }
}

/// Satu halaman feed.
class FeedPage {
  const FeedPage(this.items, this.nextCursor, this.degraded);
  final List<FeedItem> items;
  final String? nextCursor;
  final bool degraded;

  factory FeedPage.fromJson(Json j) => FeedPage(
        [for (final e in (j['data'] as List? ?? const [])) if (e is Map) FeedItem.fromJson(_map(e))],
        _str(j['next_cursor']),
        ((j['degraded'] as List?) ?? const []).isNotEmpty,
      );
}

String? _str(Object? v) {
  final s = v == null ? null : '$v'.trim();
  return s == null || s.isEmpty ? null : s;
}

/// `2026-12-21 10:00:00.123456` (UTC tanpa zona) atau ISO bebas → DateTime; gagal → null.
DateTime? parseFeedTime(String? v) {
  if (v == null) return null;
  final t = v.contains('T') ? v : v.replaceFirst(' ', 'T');
  final hasZone = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(t);
  return DateTime.tryParse(hasZone ? t : '${t}Z');
}

Json _map(Object? v) => v is Map ? Json.from(v) : const {};

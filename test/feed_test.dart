import 'package:flutter_test/flutter_test.dart';
import 'package:rave_mobile/core/feed.dart';

void main() {
  test('FeedPage.fromJson: playlist/live/event/news/podcast + degraded + kursor', () {
    final p = FeedPage.fromJson({
      'data': [
        {'id': 'playlist:1', 'kind': 'playlist', 'occurred_at': '2026-12-20 10:00:00.123456', 'title': 'Mix', 'subtitle': null, 'image_url': '/v1/x.jpg', 'actor': {'id': 'u', 'name': 'Raka'}, 'target': {'type': 'playlist', 'id': 'p1'}, 'meta': {}},
        {'id': 'live:2', 'kind': 'live', 'occurred_at': '2026-12-21T01:00:00Z', 'title': 'Siaran', 'target': {'type': 'stream', 'id': 's1'}, 'meta': {'is_live': true, 'viewers': 7}},
        {'id': 'event:3', 'kind': 'event', 'title': 'Gig', 'target': {'type': 'event', 'id': 'e1', 'slug': 'gig-1'}, 'meta': {}},
        {'id': 'news:4', 'kind': 'news', 'title': 'Kabar', 'target': {'type': 'article', 'id': 'a1', 'slug': 'kabar'}, 'meta': {}},
        {'id': 'podcast:5', 'kind': 'podcast', 'title': 'Ep', 'target': {'type': 'episode', 'id': 'ep1'}, 'meta': {}},
      ],
      'next_cursor': 'abc',
      'degraded': ['news'],
    });
    expect(p.items.length, 5);
    expect(p.nextCursor, 'abc');
    expect(p.degraded, isTrue);
    expect(p.items[0].actorName, 'Raka');
    expect(p.items[0].route, ('playlist', 'p1'));
    expect(p.items[0].occurredAt!.isUtc, isTrue);
    expect(p.items[1].isLive, isTrue);
    expect(p.items[1].viewers, 7);
    expect(p.items[1].route, ('live', 's1'));
    expect(p.items[2].route, isNull);
    expect(p.items[2].webPath, '/events/gig-1');
    expect(p.items[3].webPath, '/berita/kabar');
    expect(p.items[4].route, ('episode', 'ep1'));
  });

  test('FeedPage kosong/rusak tidak melempar', () {
    final p = FeedPage.fromJson({'data': [1, 'x'], 'next_cursor': null});
    expect(p.items, isEmpty);
    expect(p.nextCursor, isNull);
    expect(p.degraded, isFalse);
  });

  test('kategori memetakan ke parameter API', () {
    expect(FeedCategory.values.map((c) => c.api), ['all', 'playlists', 'events', 'live', 'podcasts', 'news']);
  });
}

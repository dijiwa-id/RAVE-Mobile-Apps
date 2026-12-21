import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/theme.dart';
import '../offline/manager.dart';
import '../offline/store.dart';
import '../player/player.dart';
import '../widgets/common.dart';
import '../widgets/downloads.dart';
import '../widgets/motion.dart';

/// Unduhan offline: daftar yang ada di perangkat (+ yang sedang diunduh), ukuran total, hapus satu/semua.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    final s = app.s;
    final off = app.offline;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.downloads.toUpperCase(), style: Rave.poster(28)),
        actions: [
          ListenableBuilder(
            listenable: off,
            builder: (_, _) => off.records.isEmpty
                ? const SizedBox.shrink()
                : TextButton(onPressed: () => _removeAll(context), child: Text(s.dlRemoveAll)),
          ),
        ],
      ),
      body: !app.api.authed
          ? EmptyState(s.downloads, body: s.dlLoginBody)
          : ListenableBuilder(
              listenable: off,
              builder: (context, _) {
                if (!off.ready) return const ListSkeleton();
                final recs = off.records;
                final act = off.active.entries.toList();
                if (recs.isEmpty && act.isEmpty) return SingleChildScrollView(child: EmptyState(s.dlEmptyTitle, body: s.dlEmptyBody));
                return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text('${s.dlStorage} ${formatBytes(off.totalBytes)} · ${recs.length}', style: Rave.label(color: context.rc.muted)),
                  ),
                  for (final e in act) _ActiveRow(progress: e.value),
                  for (var i = 0; i < recs.length; i++) _Row(rec: recs[i], onPlay: () => _play(context, recs, i)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Text(s.dlNote, style: Rave.body(size: 12, color: context.rc.muted)),
                  ),
                ]);
              },
            ),
    );
  }

  Future<void> _removeAll(BuildContext context) async {
    final app = App.read(context);
    final s = app.s;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        content: Text(s.dlRemoveAllAsk),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(s.dlCancel)),
          TextButton(onPressed: () => Navigator.pop(d, true), child: Text(s.dlRemoveAll)),
        ],
      ),
    );
    if (ok == true) await app.offline.removeAll();
  }

  void _play(BuildContext context, List<DownloadRecord> recs, int i) {
    final app = App.read(context);
    final items = [
      for (final r in recs)
        Playable(id: r.contentId, kind: r.kind, title: r.title, subtitle: r.subtitle, artistKey: r.artistKey, releaseId: r.releaseId, imageUrl: r.imageUrl, durationMs: r.durationMs),
    ];
    app.player.playQueue(items, i);
  }
}

/// `1,4 MB` / `812 KB` (desimal koma menurut tampilan ID/EN sederhana).
String formatBytes(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(b / 1024).ceil()} KB';
}

class _Row extends StatelessWidget {
  const _Row({required this.rec, required this.onPlay});
  final DownloadRecord rec;
  final VoidCallback onPlay;
  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    final s = app.s;
    final rc = context.rc;
    final usable = app.offline.isUsable(rec);
    final d = rec.expiresAt.toLocal();
    final date = '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    return InkWell(
      onTap: usable ? onPlay : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
          child: Row(children: [
            Opacity(opacity: usable ? 1 : 0.5, child: Cover(rec.imageUrl, size: 52)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rec.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.body(size: 15, weight: FontWeight.w700, color: usable ? null : rc.muted)),
                Text(rec.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.body(size: 13, color: rc.muted)),
                Text(usable ? s.dlExpires(date) : s.dlExpired, maxLines: 2, style: Rave.label(size: 10, color: usable ? rc.muted : Rave.berry)),
              ]),
            ),
            IconButton(
              tooltip: s.dlRemove,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => confirmRemoveDownload(context, rec),
              icon: Icon(Icons.delete_outline_rounded, color: rc.muted),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ActiveRow extends StatelessWidget {
  const _ActiveRow({required this.progress});
  final DownloadProgress progress;
  @override
  Widget build(BuildContext context) {
    final s = App.of(context).s;
    final text = switch (progress.phase) {
      'device' => s.dlPhaseDevice,
      'license' => s.dlPhaseLicense,
      'preparing' => s.dlPhasePreparing,
      _ => '${s.dlPhaseFile} ${((progress.fraction ?? 0) * 100).round()}%',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(progress.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.body(size: 15, weight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(text, style: Rave.body(size: 13, color: context.rc.muted)),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: progress.phase == 'file' ? progress.fraction : null, minHeight: 4),
      ]),
    );
  }
}

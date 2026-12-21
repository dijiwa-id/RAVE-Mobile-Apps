import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../offline/manager.dart';
import '../offline/store.dart';
import 'feedback.dart';

/// Teks galat unduhan yang manusiawi. Pesan server (`detail`, sudah mengikuti bahasa) dipakai untuk kode hak/kuota
/// (perangkat penuh, bukan Premium, fitur dimatikan, dsb.); selain itu teks aplikasi.
String downloadFailureText(S s, DownloadFailure f) {
  final c = f.code ?? '';
  if (c == 'offline' || f.offline) return s.dlNoConnection;
  if (c == 'preparing_timeout') return s.dlPreparingLater;
  if (c == 'file_invalid') return s.dlFileInvalid;
  if (c.startsWith('license_')) return s.dlLicenseFailed;
  if (c == 'storage') return s.dlStorageFull;
  if (c == 'busy') return s.dlBusy;
  if (c == 'url_expired' || c.startsWith('http_') || c.isEmpty) return s.dlFailed;
  return f.message.isEmpty ? s.dlFailed : f.message;
}

/// Dipasang Shell: membuka layar Unduhan di tab aktif (dipakai toast & bilah progres).
VoidCallback? openDownloads;

/// Unduh lagu untuk offline, atau hapus unduhannya bila sudah ada. Hanya Premium (server tetap pemutus akhir).
Future<void> toggleTrackDownload(BuildContext context, Track t) async {
  final app = App.read(context);
  final s = app.s;
  final off = app.offline;
  final existing = off.find('track', t.id);
  if (existing != null) {
    await confirmRemoveDownload(context, existing);
    return;
  }
  if (!(app.api.user?.premium ?? false)) {
    showToast(context, s.dlPremiumOnly, kind: ToastKind.info);
    return;
  }
  // Umpan balik langsung: unduhan berjalan di latar (progres tampil di bilah di atas tab & di layar Unduhan).
  showToast(context, s.dlStarted(t.title), kind: ToastKind.info, image: t.coverUrl, action: ToastAction(s.dlSeeProgress, () => openDownloads?.call()));
  try {
    await off.download(kind: 'track', id: t.id, title: t.title, subtitle: t.artist.name, durationMs: t.durationMs, imageUrl: t.coverUrl, artistKey: t.artist.slug, releaseId: t.releaseId);
    if (context.mounted) showToast(context, s.dlDone(t.title), kind: ToastKind.ok, image: t.coverUrl);
  } on DownloadFailure catch (f) {
    if (context.mounted) showToast(context, downloadFailureText(s, f), kind: ToastKind.error);
  } catch (_) {
    if (context.mounted) showToast(context, s.dlFailed, kind: ToastKind.error);
  }
}

Future<bool> confirmRemoveDownload(BuildContext context, DownloadRecord r) async {
  final app = App.read(context);
  final s = app.s;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      content: Text(s.dlRemoveAsk(r.title)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: Text(s.dlCancel)),
        TextButton(onPressed: () => Navigator.pop(d, true), child: Text(s.dlRemove)),
      ],
    ),
  );
  if (ok != true) return false;
  await app.offline.remove(r);
  if (context.mounted) showToast(context, s.dlRemoved, kind: ToastKind.ok);
  return true;
}

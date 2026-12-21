import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/theme.dart';
import '../offline/gate.dart';
import 'downloads.dart';

/// Bilah progres unduhan offline di atas mini-player: muncul hanya saat ada unduhan berjalan, ketuk → layar Unduhan.
/// Hanya MEMBACA `OfflineManager.active` (tidak mengubah logika offline).
class DownloadStrip extends StatelessWidget {
  const DownloadStrip({super.key});
  @override
  Widget build(BuildContext context) {
    if (!OfflineGate.enabled) return const SizedBox.shrink();
    final app = App.of(context);
    final off = app.offline;
    return ListenableBuilder(
      listenable: off,
      builder: (context, _) {
        if (off.active.isEmpty) return const SizedBox.shrink();
        final s = app.s;
        final rc = context.rc;
        final first = off.active.values.first;
        final extra = off.active.length - 1;
        final text = switch (first.phase) {
          'device' => s.dlPhaseDevice,
          'license' => s.dlPhaseLicense,
          'preparing' => s.dlPhasePreparing,
          _ => '${s.dlPhaseFile} ${((first.fraction ?? 0) * 100).round()}%',
        };
        return Semantics(
          button: true,
          label: '${s.dlOpenDownloads}: ${first.title}, $text',
          child: Material(
            color: rc.card,
            child: InkWell(
              onTap: () => openDownloads?.call(),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: Rave.tap),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                    child: Row(children: [
                      Icon(Icons.download_rounded, size: 20, color: rc.accent),
                      const SizedBox(width: 10),
                      Expanded(child: Text(first.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Rave.body(size: 13.5, weight: FontWeight.w700))),
                      const SizedBox(width: 8),
                      Text(extra > 0 ? '$text +$extra' : text, maxLines: 1, style: Rave.label(size: 10, color: rc.muted)),
                    ]),
                  ),
                  LinearProgressIndicator(value: first.phase == 'file' ? first.fraction : null, minHeight: 3),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

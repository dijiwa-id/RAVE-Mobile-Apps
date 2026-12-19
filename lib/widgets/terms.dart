import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/theme.dart';
import 'links.dart';

/// Kotak centang persetujuan S&K + Kebijakan Privasi (tautan ke /ketentuan & /privasi di server RAVE).
/// Area sentuh ≥ 44 px; teks tautan dapat diketuk terpisah.
class TermsCheckbox extends StatefulWidget {
  const TermsCheckbox({super.key, required this.value, required this.onChanged, required this.server, this.version, this.error = false});
  final bool value, error;
  final ValueChanged<bool> onChanged;
  final String server;

  /// Versi S&K yang ditampilkan di label ("… versi X").
  final String? version;
  @override
  State<TermsCheckbox> createState() => _TermsCheckboxState();
}

class _TermsCheckboxState extends State<TermsCheckbox> {
  late final _tos = TapGestureRecognizer()..onTap = () => openUrl('${widget.server}/ketentuan');
  late final _pp = TapGestureRecognizer()..onTap = () => openUrl('${widget.server}/privasi');

  @override
  void dispose() {
    _tos.dispose();
    _pp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).s;
    final rc = context.rc;
    final link = Rave.body(size: 13).copyWith(color: rc.accent, decoration: TextDecoration.underline, fontWeight: FontWeight.w700);
    return Container(
      decoration: widget.error ? const BoxDecoration(border: Border(left: BorderSide(color: Rave.berry, width: 4))) : null,
      padding: widget.error ? const EdgeInsets.only(left: 6) : EdgeInsets.zero,
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Semantics(
          container: true,
          checked: widget.value,
          label: '${s.termsAgreePre}${s.terms}${s.termsAnd}${s.privacyPolicy}${widget.version == null ? '' : s.termsVersionSuffix(widget.version!)}',
          child: InkResponse(
            key: const ValueKey('terms-check'),
            onTap: () => widget.onChanged(!widget.value),
            radius: 24,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(color: widget.value ? Rave.mustard : Colors.transparent, border: Border.all(color: rc.isLight ? Rave.ink : Rave.paper, width: 2)),
                  child: widget.value ? const Icon(Icons.check_rounded, size: 16, color: Rave.ink) : null,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: Text.rich(TextSpan(style: Rave.body(size: 13, color: rc.muted), children: [
            TextSpan(text: s.termsAgreePre),
            TextSpan(text: s.terms, style: link, recognizer: _tos),
            TextSpan(text: s.termsAnd),
            TextSpan(text: s.privacyPolicy, style: link, recognizer: _pp),
            if (widget.version != null) TextSpan(text: s.termsVersionSuffix(widget.version!)),
          ])),
        ),
      ]),
    );
  }
}

bool _noticeShown = false;

/// Pemberitahuan ringan (bukan pemblokiran) bila versi S&K berubah sejak akun ini terakhir setuju
/// (`terms_reaccept_required`): satu kali per sesi aplikasi, bisa ditutup, ada tautan ke /ketentuan.
/// Ditutup → versi dicatat lokal (`rave.terms_notice_seen`); tampil lagi hanya bila versi aktif berbeda. Tanpa panggilan server.
void showTermsNotice(BuildContext context) {
  final app = App.read(context);
  final u = app.api.user;
  if (_noticeShown || !app.api.authed || u == null || !u.termsReacceptRequired) return;
  final version = u.termsVersion;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (version == null || version.isEmpty || messenger == null || app.settings.termsNoticeSeen == version) return;
  _noticeShown = true;
  final s = app.s;
  messenger
      .showSnackBar(SnackBar(
        content: Text(s.termsUpdatedBody),
        duration: const Duration(seconds: 12),
        showCloseIcon: true,
        action: SnackBarAction(label: s.terms, onPressed: () => openUrl('${app.settings.server}/ketentuan')),
      ))
      .closed
      .then((reason) async {
    if (reason == SnackBarClosedReason.remove || reason == SnackBarClosedReason.hide) return;
    // Hanya tanda "sudah dilihat" di perangkat — BUKAN persetujuan, tidak memanggil /v1/me/terms/accept.
    await app.settings.setTermsNoticeSeen(version);
  });
}

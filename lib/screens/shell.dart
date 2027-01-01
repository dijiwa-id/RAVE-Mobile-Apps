import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/connection.dart';
import '../widgets/download_strip.dart';
import '../widgets/downloads.dart';
import 'downloads.dart';
import '../widgets/mini_player.dart';
import '../widgets/motion.dart';
import 'home.dart';
import 'library.dart';
import 'premium.dart';
import '../widgets/playlist_actions.dart';
import '../widgets/terms.dart';
import 'routes.dart';
import 'search.dart';
import 'browse.dart';

_ShellState? _shell;

/// Buka halaman di navigator tab yang sedang tampil (dipakai dari luar tab, mis. pemutar layar penuh).
void openInActiveTab(String kind, String id) {
  final ctx = _shell?._navs[_shell!.tab].currentContext;
  if (ctx != null) openItem(ctx, kind, id);
}

/// Pindah tab (0 = Beranda) dari mana pun, mis. kategori "Dibuat Untukmu" (href `/app`).
void selectShellTab(int i) {
  final sh = _shell;
  if (sh == null || !sh.mounted) return;
  sh._navs[sh.tab].currentState?.popUntil((r) => r.isFirst);
  sh._select(i);
}

/// Kerangka utama: tab Beranda/Cari/Pustaka Kamu/Premium (navigator & riwayat sendiri) + aksi Buat;
/// mini-player selalu terlihat di atas tab bar. Tombol kembali Android menutup halaman di tab dulu.
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  final _navs = List.generate(4, (_) => GlobalKey<NavigatorState>());
  StreamSubscription<String>? _msgs;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _shell = this;
    openDownloads = () {
      final ctx = _navs[tab].currentContext;
      if (ctx != null) Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()));
    };
    _life = AppLifecycleListener(
      onPause: () => App.read(context).player.onBackground(),
      onDetach: () => App.read(context).player.onBackground(),
      // Kembali dari browser (mis. verifikasi akun di web) → status/badge Verified terbaru.
      onResume: () => unawaited(_refreshProfile()),
    );
    final app = App.read(context);
    // Kebijakan tema platform terbaru (default & boleh-pilih).
    unawaited(refreshAppearance(app));
    // Profil terbaru (status Premium, tema akun, dsb.).
    unawaited(_refreshProfile());
    _msgs = app.player.messages.listen((m) {
      if (mounted) toast(context, m);
    });
  }

  /// Profil terbaru; versi S&K berubah → pemberitahuan ringan sekali (tidak memblokir).
  Future<void> _refreshProfile() async {
    await App.read(context).api.refreshMe();
    if (mounted) showTermsNotice(context);
  }

  @override
  void dispose() {
    if (_shell == this) {
      _shell = null;
      openDownloads = null;
    }
    _msgs?.cancel();
    _life.dispose();
    super.dispose();
  }

  void _select(int i) {
    // "Buat" bukan halaman: membuka lembar aksi (playlist baru).
    if (i == 4) {
      showCreateSheet(_navs[tab].currentContext ?? context);
      return;
    }
    HapticFeedback.selectionClick();
    if (i == tab) {
      // Ketuk tab aktif lagi → kembali ke akar tab itu; sudah di akar → gulir ke atas (beranimasi).
      final nav = _navs[i].currentState;
      if (nav != null && nav.canPop()) {
        nav.popUntil((r) => r.isFirst);
      } else {
        scrollToTop(_navs[i].currentContext);
      }
    } else {
      setState(() => tab = i);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = App.of(context).s;
    final rc = context.rc;
    final roots = [const HomeScreen(), const SearchScreen(), const LibraryScreen(), const PremiumScreen()];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _navs[tab].currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
        } else if (tab != 0) {
          setState(() => tab = 0);
        } else {
          // Akar Beranda. JANGAN maybePop(): route ini sendiri ber-canPop:false → maybePop memanggil handler ini lagi
          // tanpa henti (loop microtask → main thread 100% → ANR saat gestur kembali dari tepi layar).
          // pop() melewati PopScope; tanpa route di bawahnya → keluar ke launcher seperti aplikasi Android biasa.
          final root = Navigator.of(context);
          root.canPop() ? root.pop() : SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: IndexedStack(
          index: tab,
          children: [
            for (var i = 0; i < 4; i++)
              Navigator(
                key: _navs[i],
                onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => roots[i]),
              ),
          ],
        ),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          const ConnectionBanner(),
          const DownloadStrip(),
          const MiniPlayer(),
          DecoratedBox(
            decoration: rc.isLight
                ? BoxDecoration(color: rc.base, border: const Border(top: BorderSide(color: Color(0x1F181818))))
                : const BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xE60E0C0F), Rave.canvas]),
                  ),
            child: NavigationBarTheme(
              data: NavigationBarThemeData(
                backgroundColor: Colors.transparent,
                indicatorColor: Colors.transparent,
                labelTextStyle: WidgetStateProperty.resolveWith((st) => Rave.body(size: 10.5, weight: FontWeight.w700, color: st.contains(WidgetState.selected) ? rc.text : rc.subtle)),
                iconTheme: WidgetStateProperty.resolveWith((st) => IconThemeData(color: st.contains(WidgetState.selected) ? rc.accent : rc.subtle, size: 25)),
              ),
              child: NavigationBar(
                height: 64,
                selectedIndex: tab,
                onDestinationSelected: _select,
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                destinations: [
                  NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home_rounded), label: s.home),
                  NavigationDestination(icon: const Icon(Icons.search_rounded), selectedIcon: const Icon(Icons.manage_search_rounded), label: s.search),
                  NavigationDestination(icon: const Icon(Icons.library_music_outlined), selectedIcon: const Icon(Icons.library_music_rounded), label: s.library),
                  NavigationDestination(icon: const _PremiumIcon(active: false), selectedIcon: const _PremiumIcon(active: true), label: 'Premium'),
                  NavigationDestination(icon: const Icon(Icons.add_circle_outline_rounded), label: s.create),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Ikon Premium: piringan kecil berlabel mustard (khas RAVE, bukan logo merek lain).
class _PremiumIcon extends StatelessWidget {
  const _PremiumIcon({required this.active});
  final bool active;
  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final c = active ? rc.accent : rc.subtle;
    return Container(
      width: 25,
      height: 25,
      decoration: BoxDecoration(shape: BoxShape.circle, color: rc.isLight ? rc.base : const Color(0xFF151316), border: Border.all(color: c, width: 1.6)),
      alignment: Alignment.center,
      child: Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: c)),
    );
  }
}

import 'models.dart';

/// S&K wajib-setuju (#115). Versi aktif = setting publik `legal.terms_version` (`GET /v1/platform/config`);
/// kosong / tidak ada (server lama atau gerbang mati) = tidak ada persetujuan yang diminta.
String? activeTermsVersion(Json? settings) {
  final v = settings?['legal.terms_version'];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

/// Kode galat server yang berarti persetujuan S&K kurang.
bool isTermsCode(String? code) => code == 'TERMS_REQUIRED' || code == 'TERMS_NOT_ACCEPTED';

/// Versi yang dikirim sebagai `accept_terms_version`: hanya bila gerbang aktif DAN pengguna mencentang.
String? termsToSend(String? active, bool agreed) => active != null && agreed ? active : null;

/// Masuk/daftar boleh dilanjutkan? Tanpa versi aktif selalu boleh.
bool termsAllowSignIn(String? active, bool agreed) => active == null || agreed;

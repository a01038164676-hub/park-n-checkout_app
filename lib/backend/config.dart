import 'package:flutter/services.dart' show rootBundle;
import 'package:yaml/yaml.dart';

/// 앱 안 백엔드 설정.
///  1) assets/config/application.yml - 일반 설정 (예약 규칙, 외부 API 주소 ...)
///  2) assets/config/pnc-secret.yml  - API 키 (네이버, 토스 테스트 키, Gemini, 공공데이터)
/// 뒤의 파일이 앞의 값을 덮어씁니다. 키를 바꾸면 앱을 다시 실행(▶)하세요 (Hot Reload 로는 다시 읽지 않음).
class Config {
  Config(this._root, this.loadedFiles);

  final Map<String, Object?> _root;
  final List<String> loadedFiles;

  static const files = ['assets/config/application.yml', 'assets/config/pnc-secret.yml'];

  static Future<Config> load() async {
    final merged = <String, Object?>{};
    final loaded = <String>[];
    for (final path in files) {
      String text;
      try {
        text = await rootBundle.loadString(path);
      } catch (_) {
        continue; // 파일이 없으면 건너뜀
      }
      final doc = loadYaml(text);
      if (doc is YamlMap) _deepMerge(merged, _plain(doc) as Map<String, Object?>);
      loaded.add(path);
    }
    return Config(merged, loaded);
  }

  /// 테스트용 (YAML 대신 Map 으로)
  factory Config.fromMap(Map<String, Object?> map) => Config(map, const []);

  bool get hasSecrets => loadedFiles.any((f) => f.endsWith('pnc-secret.yml'));

// ---------------------------------------------------------------- 값 읽기

  Object? get(String path) {
    Object? cur = _root;
    for (final part in path.split('.')) {
      if (cur is Map) {
        cur = cur[part];
      } else {
        return null;
      }
    }
    return cur;
  }

  String? str(String path) {
    final v = get(path);
    if (v == null || v is Map || v is List) return null;
    return v.toString();
  }

  int integer(String path, int defaultValue) {
    final v = get(path);
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? defaultValue;
  }

  double dbl(String path, double defaultValue) {
    final v = get(path);
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? defaultValue;
  }

  bool boolean(String path, bool defaultValue) {
    final v = get(path);
    if (v is bool) return v;
    if (v == null) return defaultValue;
    return v.toString().toLowerCase() == 'true';
  }

  List<String> strList(String path) {
    final v = get(path);
    if (v is List) return v.map((e) => e.toString()).toList();
    return const [];
  }

  // ---------------------------------------------------------------- 자주 쓰는 값

  /// 토스 결제창이 돌아올 가짜 주소 (앱 WebView 가 이 주소로 가려는 순간 가로챔 - 실제로 열리지 않음)
  String get baseUrl => str('pnc.base-url') ?? 'https://pnc.app';
  String? get jwtSecret => str('pnc.jwt.secret');
  int get accessTokenMinutes => integer('pnc.jwt.access-token-minutes', 60);
  int get refreshTokenDays => integer('pnc.jwt.refresh-token-days', 14);

  bool get smsDevMode => boolean('pnc.sms.dev-mode', true);
  int get smsCodeValidMinutes => integer('pnc.sms.code-valid-minutes', 5);
  bool get mailDevMode => boolean('pnc.mail.dev-mode', true);
  int get mailCodeValidMinutes => integer('pnc.mail.code-valid-minutes', 5);

  int get graceMinutes => integer('pnc.reservation.grace-minutes', 10);
  int get overtimeUnitMinutes => integer('pnc.reservation.overtime-unit-minutes', 5);
  int get overtimeUnitFee => integer('pnc.reservation.overtime-unit-fee', 0);
  int get historyAfterHours => integer('pnc.reservation.history-after-hours', 6);
  double get reservableRatio => dbl('pnc.reservation.reservable-ratio', 0.2);
  int get discountMaxRate => integer('pnc.discount.max-rate', 70);

  String get mapProvider => str('pnc.map.provider') ?? 'naver';
  String? get naverClientId => str('pnc.naver.client-id');
  String? get naverClientSecret => str('pnc.naver.client-secret');
  String get naverGeocodeUrl => str('pnc.naver.geocode-url') ?? 'https://maps.apigw.ntruss.com/map-geocode/v2/geocode';
  String get naverMapKeyParam => str('pnc.naver.map-key-param') ?? 'ncpKeyId';
  String? get googleMapsKey => str('pnc.google.maps-key');

  /// 네이버 지역 검색 (장소 이름 -> 좌표). NAVER API HUB '검색 > 지역' 키 - 지도 키와 다른 키
  String? get naverSearchClientId => str('pnc.naver-search.client-id');
  String? get naverSearchClientSecret => str('pnc.naver-search.client-secret');
  String get naverSearchLocalUrl =>
      str('pnc.naver-search.local-url') ?? 'https://naverapihub.apigw.ntruss.com/search/v1/local';

  /// AI 검색 분석 안내 박스·결과 설명 줄 표시 (배포 버전 false)
  bool get showAiNote => boolean('pnc.ui.show-ai-note', false);

  String? get tossClientKey => str('pnc.toss.client-key');
  String? get tossSecretKey => str('pnc.toss.secret-key');
  String get tossApiUrl => str('pnc.toss.api-url') ?? 'https://api.tosspayments.com';

  String? get geminiApiKey => str('pnc.gemini.api-key');
  String get geminiBaseUrl => str('pnc.gemini.base-url') ?? 'https://generativelanguage.googleapis.com';
  String get geminiModel => str('pnc.gemini.model') ?? 'gemini-3.5-flash';
  String? get geminiFallbackModel => str('pnc.gemini.fallback-model');
  int get geminiTimeoutMs => integer('pnc.gemini.timeout-ms', 15000);

  String? get publicDataServiceKey => str('pnc.public-data.service-key');
  String get publicDataParkingUrl =>
      str('pnc.public-data.parking-url') ?? 'https://api.data.go.kr/openapi/tn_pubr_prkplce_info_api';
  bool get syncOnStartup => boolean('pnc.public-data.sync-on-startup', true);
  int get resyncDays => integer('pnc.public-data.resync-days', 30);
  int get syncMaxPages => integer('pnc.public-data.sync-max-pages', 50);
  int get rowsPerPage => integer('pnc.public-data.rows-per-page', 1000);

  String? get kotsaBaseUrl => str('pnc.kotsa.base-url');
  String get kotsaFacilityPath => str('pnc.kotsa.facility-path') ?? '/PrkSttusInfo';
  String get kotsaRealtimePath => str('pnc.kotsa.realtime-path') ?? '/PrkRealtimeInfo';
  int get kotsaRealtimeCacheSeconds => integer('pnc.kotsa.realtime-cache-seconds', 60);
  String get kotsaDefaultSidoCd => str('pnc.kotsa.default-sido-cd') ?? '11';

  // ---------------------------------------------------------------- YAML 도우미

  static Object? _plain(Object? v) {
    if (v is YamlMap) {
      return <String, Object?>{for (final e in v.entries) e.key.toString(): _plain(e.value)};
    }
    if (v is YamlList) return v.map(_plain).toList();
    return v;
  }

  static void _deepMerge(Map<String, Object?> into, Map<String, Object?> from) {
    from.forEach((k, v) {
      final cur = into[k];
      if (cur is Map<String, Object?> && v is Map<String, Object?>) {
        _deepMerge(cur, v);
      } else {
        into[k] = v;
      }
    });
  }
}

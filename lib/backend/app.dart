import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sqflite/sqflite.dart' show DatabaseException;

import 'clients.dart';
import 'config.dart';
import 'db.dart';
import 'errors.dart';
import 'http_core.dart';
import 'jwt.dart';
import 'routes.dart';
import 'services/ai_search_service.dart';
import 'services/auth_service.dart';
import 'services/favorite_service.dart';
import 'services/location_resolver.dart';
import 'services/parking_service.dart';
import 'services/payment_service.dart';
import 'services/reservation_service.dart';
import 'services/seeder.dart';
import 'services/sync_service.dart';
import 'services/user_service.dart';

/// 앱 안 백엔드 (예전 PC 서버가 하던 일을 휴대폰 안에서).
///  - 화면(lib/screens)은 예전처럼 Api.get('/parking/map?...') 을 부르고,
///    Api 가 HTTP 대신 여기 [handle] 로 넘깁니다. 주소·응답 모양은 서버 때와 같습니다.
///  - 데이터: 휴대폰 안 SQLite (pnc.db)
///  - 외부 API(네이버·토스 테스트·Gemini·공공데이터·KOTSA)는 휴대폰이 직접 호출합니다.
class App {
  App(this.cfg, this.db) : jwt = JwtUtil(cfg) {
    toss = TossPaymentsClient(cfg);
    geocoder = NaverGeocodingClient(cfg);
    localSearch = NaverLocalSearchClient(cfg);
    gemini = GeminiClient(cfg);
    publicData = PublicParkingDataClient(cfg);
    kotsa = KotsaParkingClient(cfg);
    auth = AuthService(this);
    users = UserService(this);
    common = CommonService(this);
    locations = LocationResolver(this);
    parking = ParkingService(this);
    aiSearch = AiSearchService(this);
    favorites = FavoriteService(this);
    payments = PaymentService(this);
    reservations = ReservationService(this);
    sync = ParkingDataSyncService(this);
    dataStatus = DataStatusService(this);
    router = buildRouter(this);
  }

  final Config cfg;
  final Db db;
  final JwtUtil jwt;

  late final TossPaymentsClient toss;
  late final NaverGeocodingClient geocoder;
  late final NaverLocalSearchClient localSearch;
  late final GeminiClient gemini;
  late final PublicParkingDataClient publicData;
  late final KotsaParkingClient kotsa;

  late final AuthService auth;
  late final UserService users;
  late final CommonService common;
  late final LocationResolver locations;
  late final ParkingService parking;
  late final AiSearchService aiSearch;
  late final FavoriteService favorites;
  late final PaymentService payments;
  late final ReservationService reservations;
  late final ParkingDataSyncService sync;
  late final DataStatusService dataStatus;
  late final ApiRouter router;

  void info(String msg) => logInfo(msg);

  void warn(String msg) => logWarn(msg);

  // ---------------------------------------------------------------- 시작

  static App? _instance;
  static Future<App>? _starting;

  static App? get instance => _instance;

  /// 앱 시작 시 한 번: 설정 읽기 → DB 열기 → 기본 데이터 → (백그라운드) 공공데이터 받기
  static Future<App> start() {
    final i = _instance;
    if (i != null) return Future.value(i);
    return _starting ??= () async {
      try {
        final cfg = await Config.load();
        if (!cfg.hasSecrets) {
          logWarn('[설정] assets/config/pnc-secret.yml 이 없습니다. 지도·결제·AI·공공데이터 키가 비어 있습니다.');
        }
        final db = await Db.open();
        final app = App(cfg, db);
        try {
          await DataSeeder(app).run();
        } catch (e) {
          logWarn('[초기화] 기본 데이터 준비 중 오류 (계속 진행): $e');
        }
        _instance = app;
        if (cfg.syncOnStartup) unawaited(app.sync.syncOnStartup());
        return app;
      } finally {
        _starting = null;
      }
    }();
  }

  // ---------------------------------------------------------------- 요청 처리

  /// 화면에서 온 요청 하나 처리 → 예전 서버와 같은 상태코드·JSON
  Future<LocalResponse> handle(LocalRequest req) async {
    final sw = Stopwatch()..start();
    final res = await _handle(req);
    debugPrint('[PNC] ${req.method} ${res.statusCode} ${sw.elapsedMilliseconds}ms ${req.uri}');
    return res;
  }

  Future<LocalResponse> _handle(LocalRequest req) async {
    final path = req.path;
    try {
      // 1) 로그인 확인 (공개 주소 제외) - 예전 JwtFilter
      Principal? principal;
      if (!isPublicPath(path)) principal = await _authenticate(req);

      // 2) 주소 찾기
      final match = router.match(req.method, path);
      if (match == null) {
        if (router.pathExists(path)) throw ApiException(ErrorCode.METHOD_NOT_ALLOWED);
        throw ApiException(ErrorCode.NOT_FOUND_ENDPOINT);
      }
      final result = await match.handler(Ctx(req, match.params, principal));
      if (result is LocalResponse) return result;
      return okJson(result);
    } on ApiException catch (e) {
      if (e.code.status >= 500) {
        warn('[AppException] ${e.code.name} ${e.detail ?? ''}');
      } else {
        info('[AppException] ${e.code.name}${e.detail == null ? '' : ' - ${e.detail}'}');
      }
      return errorJson(e);
    } on DatabaseException catch (e, st) {
      final mapped = mapDbError(e);
      if (mapped != null) {
        warn('[DB] ${mapped.code.name}: $e');
        return errorJson(mapped);
      }
      warn('[DB 오류] $e\n$st');
      return errorJson(ApiException(ErrorCode.SERVER_ERROR, 'DB 오류: $e'));
    } on TimeoutException catch (e) {
      warn('[Timeout] $e');
      return errorJson(ApiException(ErrorCode.FAILURE_EXTERNAL_API, '응답 시간이 초과되었습니다. 인터넷 연결을 확인하세요.'));
    } catch (e, st) {
      warn('[UnhandledException] $e\n$st');
      return errorJson(ApiException(ErrorCode.SERVER_ERROR, '$e'));
    }
  }

  Future<Principal> _authenticate(LocalRequest req) async {
    String? header;
    req.headers.forEach((k, v) {
      if (k.toLowerCase() == 'authorization') header = v;
    });
    final h = header;
    String? token;
    if (h != null && h.startsWith('Bearer ')) token = h.substring(7).trim();
    if (token == null || token.isEmpty) throw ApiException(ErrorCode.FAILURE_JWT_VERIFIED); // 토큰 없음 → 401
    final p = jwt.parse(token, JwtUtil.tokenAccess); // 서명·만료 확인
    final ok = p.sessionId != null && await auth.isSessionUsable(p.sessionId!);
    if (!ok) throw ApiException(ErrorCode.SESSION_EXPIRED); // 로그아웃·비밀번호 변경으로 끊긴 세션 → 401
    return p;
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';

/// 네이버 지도 SDK 초기화 (앱 실행 중 한 번).
/// Client ID 는 /common/config (assets/config/pnc-secret.yml 의 pnc.naver.client-id) 에서 받아 옴.
class NaverMapService {
  NaverMapService._();

  static String? _initializedWith;
  static Future<void>? _initializing;

  /// 인증 실패(잘못된 Client ID, 패키지 이름 미등록 등). 메인 화면·지도 진단 화면이 지켜봄
  static final ValueNotifier<NAuthFailedException?> authFailure = ValueNotifier(null);

  static bool get initialized => _initializedWith != null;

  static String? get clientId => _initializedWith;

  /// [force] 면 같은 Client ID 여도 다시 초기화 (지도 연결 진단의 "다시 확인")
  static Future<void> ensureInit(String clientId, {bool force = false}) {
    if (_initializedWith == clientId && !force) return Future.value();
    return _initializing ??= () async {
      try {
        authFailure.value = null;
        await FlutterNaverMap().init(
          clientId: clientId,
          onAuthFailed: (ex) {
            debugPrint('[PNC] 네이버 지도 인증 실패: $ex');
            authFailure.value = ex;
          },
        );
        _initializedWith = clientId;
      } finally {
        _initializing = null;
      }
    }();
  }

  /// 인증 실패를 사람이 읽을 문장으로
  static String describe(NAuthFailedException ex) {
    final base = switch (ex) {
      NQuotaExceededException() => '네이버 지도 사용량이 한도를 넘었습니다.',
      NUnauthorizedClientException() => '네이버 지도 인증에 실패했습니다 (잘못된 Client ID 이거나 앱 패키지 이름이 등록되지 않음).',
      NClientUnspecifiedException() => '네이버 지도 Client ID 가 지정되지 않았습니다.',
      NAnotherAuthFailedException() => '네이버 지도 인증에 실패했습니다.',
    };
    return '$base (코드 ${ex.code}) $howToFix';
  }

  static const howToFix =
      'NCP 콘솔 > Services > Application Services > Maps > Application 에서 '
      '① API 에 Dynamic Map 이 체크되어 있는지 '
      '② 서비스 환경 등록의 "Android 앱 패키지 이름" 에 com.pnc.parkncheckout 이 있는지 확인하세요. '
      '저장 후 반영까지 몇 분 걸릴 수 있습니다.';
}

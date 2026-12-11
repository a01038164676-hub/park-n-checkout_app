// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'errors.dart';
import 'util.dart';

void logInfo(String msg) => print('${fmtDateTime(DateTime.now())} INFO  $msg');

void logWarn(String msg) => print('${fmtDateTime(DateTime.now())} WARN  $msg');

class HttpStatusError implements Exception {
  HttpStatusError(this.statusCode, this.reason, this.body);

  final int statusCode;
  final String reason;
  final String body;

  @override
  String toString() => '$statusCode $reason';
}

/// 외부 API 호출 결과를 글자로 (2xx 가 아니면 HttpStatusError)
Future<String> _send(Future<http.Response> Function() call, Duration timeout) async {
  final r = await call().timeout(timeout);
  final body = utf8.decode(r.bodyBytes, allowMalformed: true);
  if (r.statusCode < 200 || r.statusCode >= 300) {
    throw HttpStatusError(r.statusCode, r.reasonPhrase ?? '', body);
  }
  return body;
}

String _shorten(String s, [int max = 400]) => s.length > max ? '${s.substring(0, max)}...' : s;

// ===========================================================================
// 토스페이먼츠 (카드 빌링키 발급 / 자동결제 / 결제 취소) - 시크릿 키는 서버에만 있습니다
// ===========================================================================

class BillingKeyResult {
  BillingKeyResult(this.billingKey, this.customerKey, this.cardCompany, this.cardNumber);

  final String billingKey;
  final String? customerKey;
  final String? cardCompany;
  final String? cardNumber;
}

class ChargeResult {
  ChargeResult(this.success, this.paymentKey, this.errorCode, this.errorMessage);

  final bool success;
  final String? paymentKey;
  final String? errorCode;
  final String? errorMessage;
}

class CancelResult {
  CancelResult(this.success, this.errorCode, this.errorMessage);

  final bool success;
  final String? errorCode;
  final String? errorMessage;
}

class TossPaymentsClient {
  TossPaymentsClient(this.cfg);

  final Config cfg;

  Future<BillingKeyResult> issueBillingKey(String authKey, String customerKey) async {
    try {
      final res = await _post('/v1/billing/authorizations/issue', {'authKey': authKey, 'customerKey': customerKey});
      final billingKey = jText(res, ['billingKey']);
      if (billingKey == null) {
        throw ApiException(ErrorCode.FAILURE_PAYMENT, '빌링키 발급 응답에 billingKey 가 없습니다.');
      }
      var company = jText(res, ['cardCompany']);
      var number = jText(res, ['cardNumber']);
      final card = res['card'];
      number ??= jText(card, ['number']);
      company ??= jText(card, ['issuerCode']);
      return BillingKeyResult(billingKey, jText(res, ['customerKey']), company, number);
    } on HttpStatusError catch (e) {
      final err = _parseError(e);
      throw ApiException(ErrorCode.FAILURE_PAYMENT, '카드 등록 실패: ${err.$2} (${err.$1})');
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '토스페이먼츠 연결 실패: $e');
    }
  }

  Future<ChargeResult> charge(String billingKey, String customerKey, int amount, String orderId, String orderName) async {
    try {
      final res = await _post('/v1/billing/${Uri.encodeComponent(billingKey)}', {
        'customerKey': customerKey,
        'amount': amount,
        'orderId': orderId,
        'orderName': orderName,
      });
      final status = jText(res, ['status']);
      final paymentKey = jText(res, ['paymentKey']);
      if (status != null && status.toUpperCase() == 'DONE' && paymentKey != null) {
        return ChargeResult(true, paymentKey, null, null);
      }
      return ChargeResult(false, paymentKey, 'NOT_DONE', '결제 상태: $status');
    } on HttpStatusError catch (e) {
      final err = _parseError(e);
      logWarn('토스 자동결제 실패 orderId=$orderId code=${err.$1} msg=${err.$2}');
      return ChargeResult(false, null, err.$1, err.$2);
    } catch (e) {
      logWarn('토스 자동결제 연결 실패 orderId=$orderId: $e');
      return ChargeResult(false, null, 'NETWORK_ERROR', '결제 서버 연결 실패: $e');
    }
  }

  Future<CancelResult> cancel(String paymentKey, String reason) async {
    try {
      await _post('/v1/payments/${Uri.encodeComponent(paymentKey)}/cancel', {'cancelReason': reason});
      return CancelResult(true, null, null);
    } on HttpStatusError catch (e) {
      final err = _parseError(e);
      // 이미 취소된 결제는 성공으로 간주
      if (err.$1 == 'ALREADY_CANCELED_PAYMENT') return CancelResult(true, null, null);
      return CancelResult(false, err.$1, err.$2);
    } catch (e) {
      return CancelResult(false, 'NETWORK_ERROR', '결제 서버 연결 실패: $e');
    }
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, Object?> body) async {
    final secret = cfg.tossSecretKey ?? '';
    final auth = base64.encode(utf8.encode('$secret:'));
    final text = await _send(
      () => http.post(
        Uri.parse('${cfg.tossApiUrl}$path'),
        headers: {'Authorization': 'Basic $auth', 'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode(body),
      ),
      const Duration(seconds: 35),
    );
    if (text.trim().isEmpty) return {};
    final v = jsonDecode(text);
    return v is Map<String, dynamic> ? v : {};
  }

  (String, String) _parseError(HttpStatusError e) {
    try {
      final n = jsonDecode(e.body);
      final code = jText(n, ['code']);
      final msg = jText(n, ['message']);
      return (code ?? '${e.statusCode}', msg ?? e.reason);
    } catch (_) {
      return ('${e.statusCode}', e.reason);
    }
  }
}

// ===========================================================================
// 네이버 Geocoding (주소·장소 → 좌표)
// ===========================================================================

class GeoPoint {
  GeoPoint(this.lat, this.lng, this.address);

  final double lat;
  final double lng;
  final String? address;
}

class NaverGeocodingClient {
  NaverGeocodingClient(this.cfg);

  final Config cfg;

  Future<GeoPoint?> geocode(String? query) async {
    final id = cfg.naverClientId;
    final secret = cfg.naverClientSecret;
    if (isBlank(query) || isBlank(id) || isBlank(secret)) return null;
    try {
      final base = Uri.parse(cfg.naverGeocodeUrl);
      final uri = base.replace(queryParameters: {...base.queryParameters, 'query': query!.trim()});
      final text = await _send(
        () => http.get(uri, headers: {
          'x-ncp-apigw-api-key-id': id!,
          'x-ncp-apigw-api-key': secret!,
          'Accept': 'application/json',
        }),
        const Duration(seconds: 8),
      );
      final root = jsonDecode(text);
      final addresses = jList(root is Map ? root['addresses'] : null);
      if (addresses.isEmpty) return null;
      final a = addresses.first;
      final lng = jDouble(a, ['x']);
      final lat = jDouble(a, ['y']);
      if (lat == null || lng == null) return null;
      return GeoPoint(lat, lng, jText(a, ['roadAddress', 'jibunAddress']));
    } catch (e) {
      logWarn('네이버 Geocoding 실패 ($query): $e');
      return null;
    }
  }
}

/// 네이버 지역 검색 결과 한 곳
class PlaceHit {
  const PlaceHit(this.title, this.category, this.address, this.roadAddress, this.lat, this.lng);

  final String title;
  final String category;
  final String address;
  final String roadAddress;
  final double lat;
  final double lng;
}

/// 네이버 검색 API - 지역 검색 (장소 이름 -> 좌표). PC 버전 NaverLocalSearchClient 와 같음.
/// 기본: NAVER API HUB (헤더 X-NCP-APIGW-API-KEY-ID / X-NCP-APIGW-API-KEY).
/// local-url 이 openapi.naver.com 이면 예전 개발자센터 방식 헤더(X-Naver-Client-Id / X-Naver-Client-Secret).
/// Geocoding 은 주소만 좌표로 바꾸므로 "서울시청", "경복궁", "대구 반월당" 같은 장소 이름은 이 API 로 찾습니다.
/// 키가 없거나 실패해도 예외 없이 빈 목록.
class NaverLocalSearchClient {
  NaverLocalSearchClient(this.cfg);

  final Config cfg;
  bool _warnedMissingKey = false;

  bool get isConfigured => !isBlank(cfg.naverSearchClientId) && !isBlank(cfg.naverSearchClientSecret);

  Future<List<PlaceHit>> search(String? query) async {
    if (isBlank(query)) return const [];
    if (!isConfigured) {
      if (!_warnedMissingKey) {
        _warnedMissingKey = true;
        logWarn('[장소 검색] pnc-secret.yml 의 pnc.naver-search.client-id / client-secret 이 비어 있어 '
            '장소 이름(서울시청 등) 검색을 건너뜁니다.');
      }
      return const [];
    }
    final url = cfg.naverSearchLocalUrl;
    final legacy = url.contains('openapi.naver.com');
    try {
      final base = Uri.parse(url);
      final uri = base.replace(queryParameters: {
        ...base.queryParameters,
        'query': query!.trim(),
        'display': '5',
        if (!legacy) 'format': 'json',
      });
      final text = await _send(
        () => http.get(uri, headers: {
          (legacy ? 'X-Naver-Client-Id' : 'X-NCP-APIGW-API-KEY-ID'): cfg.naverSearchClientId!.trim(),
          (legacy ? 'X-Naver-Client-Secret' : 'X-NCP-APIGW-API-KEY'): cfg.naverSearchClientSecret!.trim(),
          'Accept': 'application/json',
        }),
        const Duration(seconds: 5),
      );
      return parse(jsonDecode(text));
    } catch (e) {
      logWarn('네이버 지역 검색 실패 ($query): $e - 401/403 이면 NAVER API HUB 의 \'검색 > 지역\' 키인지 확인하세요.');
      return const [];
    }
  }

  /// 응답 JSON -> 장소 목록 (좌표가 한국 범위를 벗어나면 버림)
  static List<PlaceHit> parse(Object? root) {
    final out = <PlaceHit>[];
    for (final it in jList(root is Map ? root['items'] : null)) {
      final lng = coord(jText(it, ['mapx']));
      final lat = coord(jText(it, ['mapy']));
      if (lat == null || lng == null || lat < 33 || lat > 39 || lng < 124 || lng > 132) continue;
      out.add(PlaceHit(clean(jText(it, ['title'])), clean(jText(it, ['category'])), clean(jText(it, ['address'])),
          clean(jText(it, ['roadAddress'])), lat, lng));
    }
    return out;
  }

  /// mapx/mapy: WGS84 경위도. 정수로 오면 1천만을 곱한 값 (1269780493 -> 126.9780493)
  static double? coord(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final d = double.tryParse(v.trim());
    if (d == null) return null;
    return d.abs() > 1000 ? d / 10000000 : d;
  }

  /// 제목의 <b> 강조 태그와 HTML 엔티티 제거
  static String clean(String? s) {
    if (s == null) return '';
    return s
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .trim();
  }
}

// ===========================================================================
// Gemini (AI 검색 문장 → 검색 조건, Function Calling)
// ===========================================================================

class FunctionCallResult {
  FunctionCallResult(this.args, this.model);

  final Map<String, dynamic> args;
  final String model;
}

class GeminiClient {
  GeminiClient(this.cfg);

  static const functionName = 'search_parking_lots';
  final Config cfg;

  bool get isConfigured => !isBlank(cfg.geminiApiKey);

  Future<FunctionCallResult?> extractSearchParams(String? userQuery) async {
    if (!isConfigured || isBlank(userQuery)) return null;
    final primary = cfg.geminiModel;
    try {
      return await _call(primary, userQuery!);
    } on HttpStatusError catch (e) {
      logWarn('Gemini($primary) 호출 실패 HTTP ${e.statusCode}: ${_shorten(e.body)}');
      final fallback = cfg.geminiFallbackModel;
      if ((e.statusCode == 404 || e.statusCode == 400) && !isBlank(fallback) && fallback != primary) {
        try {
          return await _call(fallback!, userQuery!);
        } catch (e2) {
          logWarn('Gemini fallback($fallback) 호출 실패: $e2');
        }
      }
    } catch (e) {
      logWarn('Gemini 호출 실패: $e');
    }
    return null;
  }

  Future<FunctionCallResult?> _call(String model, String userQuery) async {
    final url = '${cfg.geminiBaseUrl}/v1beta/models/$model:generateContent';
    final timeout = Duration(milliseconds: (cfg.geminiTimeoutMs < 3000 ? 3000 : cfg.geminiTimeoutMs) + 5000);
    final text = await _send(
      () => http.post(
        Uri.parse(url),
        headers: {'x-goog-api-key': cfg.geminiApiKey!, 'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode(_buildRequest(userQuery)),
      ),
      timeout,
    );
    final root = jsonDecode(text);
    final candidates = root is Map ? root['candidates'] : null;
    final first = candidates is List && candidates.isNotEmpty ? candidates.first : null;
    final content = first is Map ? first['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    if (parts is List) {
      for (final part in parts) {
        final fc = part is Map ? part['functionCall'] : null;
        if (fc is Map && fc['name'] == functionName) {
          final args = fc['args'];
          return FunctionCallResult(args is Map<String, dynamic> ? args : <String, dynamic>{}, model);
        }
      }
    }
    logInfo('Gemini 응답에 functionCall 이 없습니다: ${_shorten(text)}');
    return null;
  }

  Map<String, Object?> _buildRequest(String userQuery) {
    final properties = {
      'keywords': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': "문장의 핵심 키워드를 문장 순서대로. 조사·'주변'·'근처'·'찾아줘' 같은 말은 뺄 것. "
            "예: '용산역 주변에 저렴한 주차장' -> [\"용산역\", \"저렴한\", \"주차장\"]",
      },
      'location_keyword': {
        'type': 'string',
        'description': '검색 기준 위치. 역/건물/관공서/관광지/상호/동네/주소를 사용자가 쓴 그대로 '
            '(예: 용산역, 서울시청, 경복궁, 대구 반월당, 세종대로 110). '
            "앞에 붙은 지역명은 함께 넣고, '에서/근처/주변' 같은 말과 조건 단어('비싼','저렴한' 등)는 빼라. "
            "위치 언급이 없거나 '근처','여기','내 주변'만 있으면 비워둘 것",
      },
      'use_current_location': {
        'type': 'boolean',
        'description': "사용자가 '내 주변','여기','현재 위치' 등 현재 위치 기준 검색을 원하면 true",
      },
      'name_keyword': {
        'type': 'string',
        'description': "주차장 이름이나 운영사에 꼭 들어가야 하는 말 (예: '하이파킹', '카카오T', '롯데'). "
            "기준 위치(location_keyword)와 같은 말이나 '비싼','저렴한' 같은 조건 단어는 넣지 말고, "
            '특정 주차장 이름을 말하지 않았으면 생략',
      },
      'car_type': {
        'type': 'string',
        'enum': ['GENERAL', 'COMPACT', 'SMALL', 'MIDSIZE', 'LARGE', 'SUV', 'EV', 'VAN', 'ETC'],
        'description': '운전자의 차종. 경차=COMPACT, 소형차=SMALL, 중형차=MIDSIZE, 대형차/큰 차=LARGE, SUV=SUV, '
            "전기차/친환경차=EV, 승합차=VAN, 언급 없으면 GENERAL. '대형마트'처럼 차가 아닌 말은 차종이 아님",
      },
      'category': {
        'type': 'string',
        'enum': ['PUBLIC', 'PRIVATE', 'ANY'],
        'description': '공영 주차장만=PUBLIC, 민영/민간/사설 주차장만=PRIVATE, 언급 없으면 ANY. '
            "'공영 말고/공영 제외' -> PRIVATE, '민영 빼고' -> PUBLIC",
      },
      'fee_type': {
        'type': 'string',
        'enum': ['FREE', 'PAID', 'ANY'],
        'description': "무료/공짜 주차장만=FREE, '유료' 또는 '무료 제외/무료 말고/무료 아닌'=PAID, 언급 없으면 ANY. "
            "'비싼/가격이 높은' 만으로는 PAID 로 하지 말 것 (ANY)",
      },
      'lot_type': {
        'type': 'string',
        'enum': ['노상', '노외', '부설', 'ANY'],
        'description': '노상(길가)/노외/부설(건물 부설) 주차장을 지정했을 때만. 언급 없으면 ANY',
      },
      'max_hourly_fee': {
        'type': 'integer',
        'description': "1시간 요금 상한(원). '3천원 이하' -> 3000. 언급 없으면 생략 ('저렴한'·'비싼'만 있으면 생략)",
      },
      'sort_by': {
        'type': 'string',
        'enum': ['PRICE', 'PRICE_DESC', 'DISTANCE', 'SPACES', 'NONE'],
        'description': "결과를 어떤 순서로 원하는지: '저렴한/싼/가성비'=PRICE, "
            "'비싼/가격이 높은/요금이 높은/고급'=PRICE_DESC, '가까운/가장 가까운/걸어서'=DISTANCE, "
            "'자리 많은/여유 있는'=SPACES, 언급 없으면 NONE. '비싼 곳 말고'는 PRICE",
      },
      'open_24h': {'type': 'boolean', 'description': "'24시간', '심야', '밤새' 등 24시간 운영 주차장을 원하면 true"},
      'reservable_only': {
        'type': 'boolean',
        'description': "'예약 가능한', '자리 여유 있는', '빈자리 많은' 처럼 예약할 자리가 있는 곳을 원하면 true",
      },
    };
    final function = {
      'name': functionName,
      'description': '사용자의 자연어 요청에서 핵심 키워드와 주차장 검색 조건을 추출해 지도 검색을 실행한다.',
      'parameters': {'type': 'object', 'properties': properties},
    };
    return {
      'systemInstruction': {
        'parts': [
          {
            'text': '너는 한국 주차장 예약 서비스 PNC 의 검색 도우미다. 사용자의 문장에서 핵심 키워드를 뽑고, '
                '그 키워드를 검색 조건으로 바꿔 반드시 $functionName 함수를 호출하라. '
                '검색은 앱이 (1) 키워드 조건에 맞는 주차장 -> (2) 기준 위치 반경 1km -> '
                '(3) 사용자가 고른 정렬(기본은 sort_by 로 정한 AI 추천순) 으로 진행한다. '
                "'제외/빼고/말고/아닌' 같은 부정 표현은 반대 조건으로 해석하라 (예: '무료 제외' -> fee_type PAID). "
                '문장에 없는 조건은 지어내지 말고 생략하라.',
          }
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': userQuery}
          ],
        }
      ],
      'tools': [
        {
          'functionDeclarations': [function],
        }
      ],
      'toolConfig': {
        'functionCallingConfig': {
          'mode': 'ANY',
          'allowedFunctionNames': [functionName],
        },
      },
    };
  }
}

// ===========================================================================
// 공공데이터 공통
// ===========================================================================

class ApiCheck {
  ApiCheck(this.ok, this.message, this.totalCount, this.elapsedMs);

  final bool ok;
  final String? message;
  final int totalCount;
  final int elapsedMs;

  Map<String, Object?> toJson() => {'ok': ok, 'message': message, 'totalCount': totalCount, 'elapsedMs': elapsedMs};
}

/// 공공데이터 인증키: 인코딩된 키(%2B 등)를 넣었으면 풀어서 사용 (보낼 때 다시 올바르게 인코딩됨)
String normalizeServiceKey(String? key) {
  final k = (key ?? '').trim();
  if (k.contains('%')) {
    try {
      return Uri.decodeQueryComponent(k);
    } catch (_) {
      return k;
    }
  }
  return k;
}

String describeError(Object e) {
  final msg = e.toString();
  if (e is SocketException && (msg.contains('Failed host lookup') || msg.contains('No address associated'))) {
    return '인터넷 연결 또는 DNS 문제로 주소를 찾지 못했습니다. $msg';
  }
  if (e is TimeoutException) return '응답 시간 초과(60초). 잠시 후 다시 시도하세요.';
  if (e is HandshakeException || e is TlsException) {
    return '보안 연결(SSL) 오류: 회사/학교 네트워크 보안 프로그램이 HTTPS 를 가로채는 경우입니다. $msg';
  }
  if (e is SocketException) return '인터넷에 연결하지 못했습니다(에뮬레이터 인터넷 연결 확인): $msg';
  if (e is HttpStatusError) return 'HTTP ${e.statusCode} ${e.reason} ${_shorten(e.body, 300)}';
  return msg;
}

Uri _withQuery(String url, Map<String, String> q) {
  final base = Uri.parse(url.trim());
  return base.replace(queryParameters: {...base.queryParameters, ...q});
}

// ===========================================================================
// 전국주차장정보표준데이터 (주차장 목록 동기화)
// ===========================================================================

class PageResult {
  PageResult(this.items, this.totalCount);

  final List<Object?> items;
  final int totalCount;
}

class PublicParkingDataClient {
  PublicParkingDataClient(this.cfg);

  final Config cfg;

  bool get isConfigured => !isBlank(cfg.publicDataServiceKey);

  Future<ApiCheck> check() async {
    if (!isConfigured) {
      return ApiCheck(false, 'serviceKey 가 비어 있습니다 (assets/config/pnc-secret.yml 의 pnc.public-data.service-key).', 0, 0);
    }
    final sw = Stopwatch()..start();
    try {
      final r = await fetchPage(1, 1);
      return ApiCheck(true, '정상 응답', r.totalCount, sw.elapsedMilliseconds);
    } on ApiException catch (e) {
      return ApiCheck(false, e.message, 0, sw.elapsedMilliseconds);
    }
  }

  Future<PageResult> fetchPage(int pageNo, int numOfRows) async {
    final uri = _withQuery(cfg.publicDataParkingUrl, {
      'serviceKey': normalizeServiceKey(cfg.publicDataServiceKey),
      'pageNo': '$pageNo',
      'numOfRows': '$numOfRows',
      'type': 'json',
    });
    String body;
    try {
      final r = await http.get(uri).timeout(const Duration(seconds: 70));
      body = utf8.decode(r.bodyBytes, allowMalformed: true);
    } catch (e) {
      throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '전국주차장정보표준데이터 호출 실패: ${describeError(e)}');
    }
    final trimmed = body.trim();
    if (!trimmed.startsWith('{')) {
      logWarn('표준데이터 API 가 JSON 이 아닌 응답을 반환: ${_shorten(trimmed, 300)}');
      throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '표준데이터 API 오류 응답: ${_shorten(trimmed, 300)}');
    }
    try {
      final root = jsonDecode(trimmed);
      // "response" 껍데기가 있는 경우와 바로 "header"/"body"가 오는 경우 모두 지원
      final container = root is Map && root.containsKey('response') ? root['response'] : root;
      final header = container is Map ? container['header'] : null;
      final resultCode = jText(header, ['resultCode']);
      if (resultCode != null && resultCode != '00' && resultCode != '0') {
        if (resultCode == '03') return PageResult([], 0);
        throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '표준데이터 API 오류: $resultCode ${jText(header, ['resultMsg'])}');
      }
      final bodyNode = container is Map ? container['body'] : null;
      final total = jInt(bodyNode, 0, ['totalCount']);
      // items 가 바로 배열인 경우와 items.item 배열인 경우 모두 지원
      final itemsNode = bodyNode is Map ? bodyNode['items'] : null;
      final target = itemsNode is Map && itemsNode.containsKey('item') ? itemsNode['item'] : itemsNode;
      return PageResult(jList(target), total);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '표준데이터 응답 파싱 실패: $e');
    }
  }
}

// ===========================================================================
// 한국교통안전공단 주차정보 (시설 목록 + 실시간 잔여면)
// ===========================================================================

class Facility {
  Facility(this.centerId, this.name, this.address, this.lat, this.lng, this.totalSpaces);

  final String centerId;
  final String? name;
  final String? address;
  final double lat;
  final double lng;
  final int totalSpaces;
}

class Realtime {
  Realtime(this.centerId, this.totalSpaces, this.availableSpaces, this.fetchedAt);

  final String centerId;
  final int totalSpaces;
  final int availableSpaces;
  final DateTime fetchedAt;
}

class FacilityPage {
  FacilityPage(this.items, this.totalCount);

  final List<Facility> items;
  final int totalCount;
}

class KotsaParkingClient {
  KotsaParkingClient(this.cfg);

  final Config cfg;
  Map<String, Realtime> _realtimeCache = {};
  DateTime _realtimeFetchedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _refreshing = false;

  bool get isConfigured {
    final key = cfg.publicDataServiceKey;
    final baseUrl = cfg.kotsaBaseUrl;
    return !isBlank(key) && !isBlank(baseUrl) && baseUrl!.trim().toLowerCase() != 'disabled';
  }

  Future<FacilityPage> fetchFacilities(String? sidoCd, int pageNo, int numOfRows) async {
    final root = await _call(cfg.kotsaFacilityPath, sidoCd, pageNo, numOfRows);
    final list = <Facility>[];
    for (final n in jFindArray(root, 'PrkSttusInfo')) {
      final id = jText(n, ['prk_center_id']);
      final lat = jDouble(n, ['prk_plce_entrc_la']);
      final lng = jDouble(n, ['prk_plce_entrc_lo']);
      if (id == null || lat == null || lng == null || lat == 0 || lng == 0) continue;
      list.add(Facility(id, jText(n, ['prk_plce_nm']), jText(n, ['prk_plce_adres']), lat, lng, jInt(n, 0, ['prk_cmprt_co'])));
    }
    return FacilityPage(list, jInt(root, list.length, ['totalCount']));
  }

  /// 실시간 잔여면 (캐시가 오래되면 뒤에서 새로 받아 둠 - 이번 응답은 기다리지 않음)
  Realtime? realtime(String? centerId) {
    if (centerId == null || !isConfigured) return null;
    _triggerRefreshIfStale();
    return _realtimeCache[centerId];
  }

  Future<ApiCheck> check(String? sidoCd) async {
    if (!isConfigured) {
      return ApiCheck(false, 'KOTSA API가 비활성화되었거나 serviceKey/baseUrl이 비어 있습니다.', 0, 0);
    }
    final sw = Stopwatch()..start();
    try {
      final p = await fetchFacilities(sidoCd, 1, 1);
      return ApiCheck(true, '정상 응답', p.totalCount, sw.elapsedMilliseconds);
    } on ApiException catch (e) {
      var m = e.message;
      if (m.contains('NO_OPENAPI_SERVICE_ERROR')) {
        m = 'KOTSA EndPoint URL(pnc.kotsa.base-url)이 잘못되었거나 폐기된 서비스 경로입니다. '
            '공공데이터포털 명세서의 최신 EndPoint로 수정하세요.';
      } else if (m.contains('401') ||
          m.contains('403') ||
          m.contains('Unauthorized') ||
          m.contains('Forbidden') ||
          m.contains('SERVICE_KEY') ||
          m.contains('NOT_REGISTERED')) {
        m = "이 키로 '한국교통안전공단_전국 주차정보 제공' API 활용승인이 안 되어 있습니다. 원문: $m";
      }
      return ApiCheck(false, m, 0, sw.elapsedMilliseconds);
    }
  }

  void _triggerRefreshIfStale() {
    final ttl = Duration(seconds: cfg.kotsaRealtimeCacheSeconds);
    if (_realtimeFetchedAt.add(ttl).isAfter(DateTime.now())) return;
    if (_refreshing) return;
    _refreshing = true;
    unawaited(_refreshRealtime().whenComplete(() => _refreshing = false));
  }

  Future<void> _refreshRealtime() async {
    final map = <String, Realtime>{};
    final now = DateTime.now();
    try {
      for (var page = 1; page <= 10; page++) {
        final root = await _call(cfg.kotsaRealtimePath, null, page, 1000);
        final items = jFindArray(root, 'PrkRealtimeInfo');
        for (final n in items) {
          final id = jText(n, ['prk_center_id']);
          if (id == null) continue;
          final total = jInt(n, -1, ['pkfc_ParkingLots_total', 'prk_cmprt_co']);
          final avail = jInt(n, -1, ['pkfc_Available_ParkingLots_total', 'pkfc_available_parkinglots_total']);
          if (avail < 0) continue;
          map[id] = Realtime(id, total, avail, now);
        }
        final totalCount = jInt(root, 0, ['totalCount']);
        if (items.length < 1000 || page * 1000 >= totalCount) break;
      }
      _realtimeCache = map;
    } catch (e) {
      logWarn('KOTSA 실시간 주차정보 조회 실패 - 내부 예약 현황으로 대체합니다: $e');
    } finally {
      _realtimeFetchedAt = DateTime.now();
    }
  }

  Future<Object?> _call(String path, String? sidoCd, int pageNo, int numOfRows) async {
    final q = <String, String>{
      'serviceKey': normalizeServiceKey(cfg.publicDataServiceKey),
      'pageNo': '$pageNo',
      'numOfRows': '$numOfRows',
      'format': '2',
    };
    if (!isBlank(sidoCd)) q['sidoCd'] = sidoCd!;
    final uri = _withQuery('${cfg.kotsaBaseUrl}$path', q);
    String body;
    try {
      final r = await http.get(uri).timeout(const Duration(seconds: 25));
      body = utf8.decode(r.bodyBytes, allowMalformed: true).trim();
    } catch (e) {
      throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '한국교통안전공단 API 호출 실패: ${describeError(e)}');
    }
    if (!body.startsWith('{')) {
      throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '한국교통안전공단 API 오류 응답: ${_shorten(body, 300)}');
    }
    try {
      return jsonDecode(body);
    } catch (_) {
      throw ApiException(ErrorCode.FAILURE_EXTERNAL_API, '한국교통안전공단 응답 파싱 실패');
    }
  }
}

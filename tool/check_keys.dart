// ignore_for_file: avoid_print
// PNC API 키 연결 확인 - 앱이 보내는 것과 같은 요청을 PC 에서 한 번씩 보내 보고 결과를 알려 줍니다.
//
// 실행 (pnc_flutter 폴더에서):
//   Android Studio 실행 목록 "PNC API 키 확인" ▶
//   또는 check_keys.bat 더블클릭
//   또는 터미널:  dart tool/check_keys.dart
//
// 읽는 파일: assets/config/application.yml + assets/config/pnc-secret.yml (앱과 같은 파일)
// 키 값은 화면에 앞뒤 몇 글자만 보여 줍니다. 돈이 드는 요청(결제·AI 문장 생성)은 보내지 않습니다.
//
// 확인하는 것
//   1. 네이버 Geocoding (주소 -> 좌표)            pnc.naver.client-id / client-secret
//   2. 네이버 지역 검색 (장소 이름 -> 좌표)        pnc.naver-search.client-id / client-secret
//   3. 토스페이먼츠 시크릿 키                      pnc.toss.secret-key (없는 주문 조회 -> 404 면 키 정상)
//   4. Gemini (AI 검색) 기본 모델 / 예비 모델      pnc.gemini.api-key (모델 정보 조회, 비용 없음)
//   5. 공공데이터 전국주차장정보표준데이터         pnc.public-data.service-key
//   6. 한국교통안전공단 주차정보 (실시간 잔여면)   pnc.public-data.service-key
//   * 네이버 지도 화면(모바일 SDK)은 휴대폰 패키지 이름으로 인증하므로 PC 에서는 확인할 수 없습니다.
//     앱의 설정 > 지도 연결 진단에서 확인하세요.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final root = _findProjectRoot();
  if (root == null) {
    print('[PNC] pnc_flutter 폴더(assets/config/application.yml 이 있는 폴더)에서 실행해 주세요.');
    exitCode = 2;
    return;
  }
  final cfg = <String, String>{}
    ..addAll(parseYaml(File('${root.path}/assets/config/application.yml').readAsStringSync()))
    ..addAll(parseYaml(File('${root.path}/assets/config/pnc-secret.yml').readAsStringSync()));

  print('');
  print('PNC API 키 연결 확인  (${DateTime.now().toString().substring(0, 19)})');
  print('설정 파일: ${root.path}${Platform.pathSeparator}assets${Platform.pathSeparator}config');
  print('=' * 72);

  final results = <_Result>[];
  Future<void> run(String name, Future<_Result> Function() f) async {
    stdout.write('· $name ... ');
    _Result r;
    try {
      r = await f().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      r = _Result.fail('30초 안에 응답이 없습니다 (인터넷·방화벽·VPN 확인)');
    } on SocketException catch (e) {
      r = _Result.fail('인터넷에 연결하지 못했습니다: ${e.message}');
    } on HandshakeException catch (e) {
      r = _Result.fail('보안 연결(TLS) 실패: ${e.message} (회사 보안 프로그램·프록시 확인)');
    } catch (e) {
      r = _Result.fail('$e');
    }
    r.name = name;
    results.add(r);
    print(r.ok ? '정상' : (r.skipped ? '건너뜀' : '실패'));
    for (final line in r.lines) {
      print('    $line');
    }
  }

  await run('1. 네이버 Geocoding (주소 → 좌표)', () => checkGeocode(cfg));
  await run('2. 네이버 지역 검색 (장소 이름 → 좌표)', () => checkLocalSearch(cfg));
  await run('3. 토스페이먼츠 시크릿 키', () => checkToss(cfg));
  await run('4. Gemini 기본 모델 (${cfg['pnc.gemini.model'] ?? '-'})', () => checkGemini(cfg, cfg['pnc.gemini.model']));
  final fb = cfg['pnc.gemini.fallback-model'];
  if (fb != null && fb.isNotEmpty && fb != cfg['pnc.gemini.model']) {
    await run('   Gemini 예비 모델 ($fb)', () => checkGemini(cfg, fb));
  }
  await run('5. 공공데이터 전국주차장정보표준데이터', () => checkPublicData(cfg));
  await run('6. 한국교통안전공단 주차정보 (실시간 잔여면)', () => checkKotsa(cfg));

  print('=' * 72);
  final failed = results.where((r) => !r.ok && !r.skipped).toList();
  if (failed.isEmpty) {
    print('결과: 모두 정상입니다.');
  } else {
    print('결과: ${failed.length}개 실패 - ${failed.map((r) => r.name.split(' (').first).join(', ')}');
    print('      실패해도 앱은 실행됩니다. 아래 "실패하면" 안내를 확인하세요.');
    print('      - Gemini 실패: AI 검색이 기본 분석(규칙)으로 동작');
    print('      - 지역 검색 실패: 장소 이름 대신 역 이름·주소로 검색');
    print('      - 공공데이터 실패: 주차장 정보를 새로 받지 못함 (이미 받은 데이터는 사용)');
  }
  print('* 네이버 지도 화면은 앱의 설정 > 지도 연결 진단에서 확인하세요.');
  exitCode = failed.isEmpty ? 0 : 1;
}

// =========================================================================== 각 API

Future<_Result> checkGeocode(Map<String, String> c) async {
  final id = c['pnc.naver.client-id'], secret = c['pnc.naver.client-secret'];
  if (_blank(id) || _blank(secret)) return _Result.fail('pnc.naver.client-id / client-secret 이 비어 있습니다.');
  final url = c['pnc.naver.geocode-url'] ?? 'https://maps.apigw.ntruss.com/map-geocode/v2/geocode';
  final uri = _withQuery(url, {'query': '서울특별시 중구 세종대로 110'});
  final r = await _get(uri, {'x-ncp-apigw-api-key-id': id!, 'x-ncp-apigw-api-key': secret!});
  final key = '키 ${_mask(id)}';
  if (r.status == 200) {
    final j = _json(r.body);
    final list = j is Map ? j['addresses'] : null;
    if (list is List && list.isNotEmpty) {
      final a = list.first as Map;
      return _Result.ok(['$key · 세종대로 110 → 위도 ${a['y']}, 경도 ${a['x']}']);
    }
    return _Result.fail('$key · 응답은 왔지만 주소 결과가 없습니다: ${_short(r.body)}');
  }
  return _Result.fail('$key · HTTP ${r.status} ${_short(r.body)}', [
    if (r.status == 401 || r.status == 403)
      '실패하면: NCP 콘솔 > Maps > Application 에서 Geocoding 을 체크했는지, 키(Client ID/Secret)가 맞는지 확인',
    if (r.status == 429) '실패하면: 사용량 한도 초과 - NCP 콘솔에서 이용량 확인',
  ]);
}

Future<_Result> checkLocalSearch(Map<String, String> c) async {
  final id = c['pnc.naver-search.client-id'], secret = c['pnc.naver-search.client-secret'];
  if (_blank(id) || _blank(secret)) {
    return _Result.skip('pnc.naver-search 키가 비어 있습니다. 장소 이름 검색 없이 역 이름·주소로만 찾습니다.');
  }
  final url = c['pnc.naver-search.local-url'] ?? 'https://naverapihub.apigw.ntruss.com/search/v1/local';
  final legacy = url.contains('openapi.naver.com');
  final uri = _withQuery(url, {'query': '서울시청', 'display': '1', if (!legacy) 'format': 'json'});
  final r = await _get(uri, {
    (legacy ? 'X-Naver-Client-Id' : 'X-NCP-APIGW-API-KEY-ID'): id!,
    (legacy ? 'X-Naver-Client-Secret' : 'X-NCP-APIGW-API-KEY'): secret!,
    'Accept': 'application/json',
  });
  final key = '키 ${_mask(id)} (${legacy ? '개발자센터' : 'NAVER API HUB'})';
  if (r.status == 200) {
    final j = _json(r.body);
    final items = j is Map ? j['items'] : null;
    if (items is List && items.isNotEmpty) {
      final t = '${(items.first as Map)['title']}'.replaceAll(RegExp(r'<[^>]+>'), '');
      return _Result.ok(['$key · "서울시청" → $t']);
    }
    return _Result.fail('$key · 응답은 왔지만 결과가 없습니다: ${_short(r.body)}');
  }
  return _Result.fail('$key · HTTP ${r.status} ${_short(r.body)}', [
    if (r.status == 401 || r.status == 403)
      "실패하면: NAVER API HUB 에서 '검색 > 지역' 상품을 신청한 키인지 확인. "
          '예전 개발자센터 키면 application.yml 의 pnc.naver-search.local-url 을 https://openapi.naver.com/v1/search/local.json 으로',
  ]);
}

Future<_Result> checkToss(Map<String, String> c) async {
  final sk = c['pnc.toss.secret-key'], ck = c['pnc.toss.client-key'];
  if (_blank(sk)) return _Result.fail('pnc.toss.secret-key 가 비어 있습니다.');
  final notes = <String>[];
  final skTest = sk!.startsWith('test_'), ckTest = (ck ?? '').startsWith('test_');
  if (_blank(ck)) notes.add('pnc.toss.client-key 가 비어 있어 카드 등록 창이 열리지 않습니다.');
  if (!_blank(ck) && skTest != ckTest) notes.add('주의: 클라이언트 키와 시크릿 키의 테스트/라이브 구분이 다릅니다. 같은 상점의 같은 종류 키를 쓰세요.');
  if (!skTest) notes.add('주의: 테스트 키가 아닙니다(live). 앱 안에 라이브 시크릿 키를 두면 안 됩니다.');
  final base = c['pnc.toss.api-url'] ?? 'https://api.tosspayments.com';
  final uri = Uri.parse('$base/v1/payments/orders/pnc-key-check-${DateTime.now().millisecondsSinceEpoch}');
  final auth = base64Encode(utf8.encode('$sk:'));
  final r = await _get(uri, {'Authorization': 'Basic $auth'});
  final key = '시크릿 키 ${_mask(sk)} (${skTest ? '테스트' : '라이브'})';
  final code = _jsonField(r.body, 'code');
  // 없는 주문 번호를 조회: 키가 맞으면 "주문 없음(404)", 키가 틀리면 401
  if (r.status == 404 || code == 'NOT_FOUND_PAYMENT') {
    return notes.any((n) => n.startsWith('주의') || n.contains('비어'))
        ? _Result.fail('$key · 키는 인증되었습니다', notes)
        : _Result.ok(['$key · 인증 성공 (없는 주문 조회 → 404 정상)', ...notes]);
  }
  return _Result.fail('$key · HTTP ${r.status} ${code ?? ''} ${_jsonField(r.body, 'message') ?? _short(r.body)}', [
    if (r.status == 401) '실패하면: 토스페이먼츠 개발자센터 > API 키에서 시크릿 키를 다시 복사해 pnc-secret.yml 에 넣으세요.',
    ...notes,
  ]);
}

Future<_Result> checkGemini(Map<String, String> c, String? model) async {
  final key = c['pnc.gemini.api-key'];
  if (_blank(key)) return _Result.skip('pnc.gemini.api-key 가 비어 있습니다. AI 검색은 기본 분석(규칙)으로 동작합니다.');
  if (_blank(model)) return _Result.fail('pnc.gemini.model 이 비어 있습니다.');
  final base = c['pnc.gemini.base-url'] ?? 'https://generativelanguage.googleapis.com';
  // 앱과 같은 헤더(x-goog-api-key). 모델 정보 조회라 토큰 비용이 들지 않음
  final r = await _get(Uri.parse('$base/v1beta/models/$model'), {'x-goog-api-key': key!});
  final shown = '키 ${_mask(key)}${key.startsWith('AQ.') ? ' (AQ. 형식)' : ''}';
  if (r.status == 200) return _Result.ok(['$shown · 모델 $model 사용 가능']);
  final reason = '${_jsonField(r.body, 'status') ?? ''} ${_jsonField(r.body, 'message') ?? _short(r.body)}'.trim();
  return _Result.fail('$shown · HTTP ${r.status} $reason', [
    if (r.body.contains('ACCESS_TOKEN_TYPE_UNSUPPORTED'))
      '실패하면: Google 쪽에서 AQ. 형식 키를 거부하는 알려진 문제입니다. Google AI Studio 에서 키를 새로 만들어 '
          'pnc-secret.yml 의 pnc.gemini.api-key 에 넣어 보세요. 그동안 AI 검색은 기본 분석으로 동작합니다.'
    else if (r.status == 400 || r.status == 401 || r.status == 403)
      '실패하면: Google AI Studio(aistudio.google.com/apikey)에서 키를 확인·재발급하세요.',
    if (r.status == 404) '실패하면: 모델 이름이 없습니다. application.yml 의 pnc.gemini.model 을 현재 모델 이름으로 바꾸세요.',
    if (r.status == 429) '실패하면: 무료 사용량 초과 - 잠시 뒤 다시 시도하거나 AI Studio 에서 한도 확인',
  ]);
}

Future<_Result> checkPublicData(Map<String, String> c) async {
  final key = c['pnc.public-data.service-key'];
  if (_blank(key)) return _Result.fail('pnc.public-data.service-key 가 비어 있습니다.');
  final url = c['pnc.public-data.parking-url'];
  if (_blank(url)) return _Result.fail('pnc.public-data.parking-url 이 비어 있습니다.');
  final uri = _withQuery(url!, {'serviceKey': _serviceKey(key!), 'pageNo': '1', 'numOfRows': '1', 'type': 'json'});
  final r = await _get(uri, const {}, timeout: const Duration(seconds: 70));
  final shown = '키 ${_mask(key)}';
  final body = r.body.trim();
  if (!body.startsWith('{')) {
    return _Result.fail('$shown · HTTP ${r.status} JSON 이 아닌 응답: ${_short(body)}', [
      if (body.contains('SERVICE_KEY') || body.contains('NOT_REGISTERED'))
        "실패하면: 공공데이터포털에서 '전국주차장정보표준데이터' 활용신청이 승인됐는지, 키가 맞는지 확인 (승인 직후 1~2시간 걸릴 수 있음)",
    ]);
  }
  final code = _findValue(_json(body), 'resultCode');
  if (code != null && code != '00' && code != '0') {
    return _Result.fail('$shown · 오류 $code ${_findValue(_json(body), 'resultMsg') ?? ''}');
  }
  return _Result.ok(['$shown · 전국 주차장 ${_findValue(_json(body), 'totalCount') ?? '?'}곳 조회 가능']);
}

Future<_Result> checkKotsa(Map<String, String> c) async {
  final key = c['pnc.public-data.service-key'];
  final base = c['pnc.kotsa.base-url'];
  if (_blank(key) || _blank(base)) return _Result.skip('KOTSA base-url 또는 serviceKey 가 비어 있습니다. 실시간 잔여면 없이 동작합니다.');
  final path = c['pnc.kotsa.facility-path'] ?? '/PrkSttusInfo';
  final uri = _withQuery('$base$path', {
    'serviceKey': _serviceKey(key!),
    'pageNo': '1',
    'numOfRows': '1',
    'format': '2',
    'sidoCd': c['pnc.kotsa.default-sido-cd'] ?? '11',
  });
  final r = await _get(uri, const {});
  final shown = '키 ${_mask(key)}';
  final body = r.body.trim();
  if (!body.startsWith('{')) {
    return _Result.fail('$shown · HTTP ${r.status} ${_short(body)}', [
      if (body.contains('NO_OPENAPI_SERVICE_ERROR')) '실패하면: pnc.kotsa.base-url 이 폐기된 주소입니다. 공공데이터포털 명세서의 최신 EndPoint 로 수정',
      if (body.contains('SERVICE_KEY') || body.contains('NOT_REGISTERED') || r.status == 401 || r.status == 403)
        "실패하면: 공공데이터포털에서 '한국교통안전공단_전국 주차정보 제공' 활용신청이 승인됐는지 확인",
    ]);
  }
  final code = _findValue(_json(body), 'resultCode');
  if (code != null && code != '00' && code != '0') {
    return _Result.fail('$shown · 오류 $code ${_findValue(_json(body), 'resultMsg') ?? ''}');
  }
  return _Result.ok(['$shown · 서울(${c['pnc.kotsa.default-sido-cd'] ?? '11'}) 주차장 ${_findValue(_json(body), 'totalCount') ?? '?'}곳 조회 가능']);
}

// =========================================================================== 도움 함수

class _Result {
  _Result(this.ok, this.skipped, this.lines);

  factory _Result.ok(List<String> lines) => _Result(true, false, lines);

  factory _Result.fail(String first, [List<String> more = const []]) => _Result(false, false, [first, ...more]);

  factory _Result.skip(String line) => _Result(false, true, [line]);

  final bool ok;
  final bool skipped;
  final List<String> lines;
  String name = '';
}

class _Resp {
  _Resp(this.status, this.body);

  final int status;
  final String body;
}

Future<_Resp> _get(Uri uri, Map<String, String> headers, {Duration timeout = const Duration(seconds: 20)}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(uri).timeout(timeout);
    headers.forEach(req.headers.set);
    final res = await req.close().timeout(timeout);
    final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(timeout);
    return _Resp(res.statusCode, utf8.decode(bytes, allowMalformed: true));
  } finally {
    client.close(force: true);
  }
}

Uri _withQuery(String url, Map<String, String> q) {
  final base = Uri.parse(url.trim());
  return base.replace(queryParameters: {...base.queryParameters, ...q});
}

/// 앱과 같이: 이미 인코딩된 키(%2B 등)는 풀어서 보냄
String _serviceKey(String key) {
  final k = key.trim();
  if (k.contains('%')) {
    try {
      return Uri.decodeQueryComponent(k);
    } catch (_) {}
  }
  return k;
}

bool _blank(String? s) => s == null || s.trim().isEmpty;

String _mask(String? s) {
  final v = (s ?? '').trim();
  if (v.length <= 8) return '${v.isEmpty ? '' : v[0]}***';
  return '${v.substring(0, 4)}…${v.substring(v.length - 2)} (${v.length}자)';
}

String _short(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > 160 ? '${t.substring(0, 160)}…' : t;
}

Object? _json(String s) {
  try {
    return jsonDecode(s);
  } catch (_) {
    return null;
  }
}

String? _jsonField(String body, String field) {
  final j = _json(body);
  if (j is Map) {
    if (j[field] != null) return '${j[field]}';
    final e = j['error'];
    if (e is Map && e[field] != null) return '${e[field]}';
  }
  return null;
}

/// JSON 어디에 있든 첫 번째 key 값
String? _findValue(Object? node, String key) {
  if (node is Map) {
    if (node.containsKey(key) && node[key] is! Map && node[key] is! List) return '${node[key]}';
    for (final v in node.values) {
      final f = _findValue(v, key);
      if (f != null) return f;
    }
  } else if (node is List) {
    for (final v in node) {
      final f = _findValue(v, key);
      if (f != null) return f;
    }
  }
  return null;
}

Directory? _findProjectRoot() {
  var d = Directory.current;
  for (var i = 0; i < 4; i++) {
    if (File('${d.path}/assets/config/application.yml').existsSync()) return d;
    if (File('${d.path}/pnc_flutter/assets/config/application.yml').existsSync()) return Directory('${d.path}/pnc_flutter');
    d = d.parent;
  }
  final script = File.fromUri(Platform.script).parent.parent;
  if (File('${script.path}/assets/config/application.yml').existsSync()) return script;
  return null;
}

/// 앱 설정 파일에 쓰는 정도의 YAML (중첩 키: 값, 주석, 따옴표)만 읽음 -> 'pnc.naver.client-id' 같은 경로
Map<String, String> parseYaml(String text) {
  final out = <String, String>{};
  final stack = <(int, String)>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = _stripComment(raw);
    if (line.trim().isEmpty || line.trim().startsWith('- ')) continue;
    final indent = line.length - line.trimLeft().length;
    final m = RegExp(r'^\s*([A-Za-z0-9_.\-]+)\s*:(.*)$').firstMatch(line);
    if (m == null) continue;
    while (stack.isNotEmpty && stack.last.$1 >= indent) {
      stack.removeLast();
    }
    final key = m.group(1)!;
    var value = m.group(2)!.trim();
    final path = [...stack.map((e) => e.$2), key].join('.');
    if (value.isEmpty) {
      stack.add((indent, key));
    } else {
      if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
        value = value.substring(1, value.length - 1);
      }
      out[path] = value;
    }
  }
  return out;
}

String _stripComment(String line) {
  var inS = false, inD = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == "'" && !inD) inS = !inS;
    if (ch == '"' && !inS) inD = !inD;
    if (ch == '#' && !inS && !inD && (i == 0 || line[i - 1] == ' ' || line[i - 1] == '\t')) return line.substring(0, i);
  }
  return line;
}

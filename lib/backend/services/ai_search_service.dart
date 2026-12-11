import '../app.dart';
import '../db.dart';
import '../domain.dart';
import '../util.dart';
import 'parking_service.dart';

/// AI 검색 조건 - 검색 문장에서 LLM(Gemini, 없으면 규칙 파서)이 뽑은 핵심 키워드와 조건 (PC 버전 SearchCriteria)
class SearchCriteria {
  const SearchCriteria({
    this.keywords = const [],
    this.locationKeyword,
    this.useCurrentLocation = false,
    this.nameKeyword,
    this.carType = 'GENERAL',
    this.category = 'ANY',
    this.feeType = 'ANY',
    this.lotType,
    this.maxHourlyFee,
    this.open24h = false,
    this.reservableOnly = false,
    this.radiusMeters = AiSearchService.stage2Radius,
    this.sortBy = 'BALANCED',
  });

  /// 문장에서 뽑은 핵심 키워드 (예: 용산역, 저렴한, 주차장) - 화면 표시용
  final List<String> keywords;

  /// 기준 위치 (역·건물·동네). 2단계 반경의 중심
  final String? locationKeyword;
  final bool useCurrentLocation;

  /// 주차장 이름·운영사·주소에 들어가야 하는 말 (예: 하이파킹). 없으면 null
  final String? nameKeyword;
  final String carType;

  /// PUBLIC(공영) / PRIVATE(민영) / ANY
  final String category;

  /// FREE(무료만) / PAID(유료만, '무료 제외') / ANY
  final String feeType;

  /// 노상 / 노외 / 부설, 없으면 null
  final String? lotType;
  final int? maxHourlyFee;

  /// 24시간 운영 주차장만
  final bool open24h;

  /// 앱 예약 가능 자리가 있는 주차장만 ('예약 가능', '자리 여유')
  final bool reservableOnly;

  /// 2단계 반경(m) - 항상 1,000m
  final int radiusMeters;

  /// 문장에서 읽은 정렬 의도 (AI 추천순의 기준 = 출력 1순위):
  /// PRICE(저렴한) / PRICE_DESC(비싼·가격이 높은) / DISTANCE(가까운) / SPACES(자리 여유) / BALANCED(언급 없음 - 요금과 거리 함께)
  final String sortBy;

  Map<String, Object?> toJson() => {
        'keywords': keywords,
        'locationKeyword': locationKeyword,
        'useCurrentLocation': useCurrentLocation,
        'nameKeyword': nameKeyword,
        'carType': carType,
        'category': category,
        'feeType': feeType,
        'lotType': lotType,
        'maxHourlyFee': maxHourlyFee,
        'open24h': open24h,
        'reservableOnly': reservableOnly,
        'radiusMeters': radiusMeters,
        'sortBy': sortBy,
      };
}

/// LLM 자연어 맞춤 주차장 검색 (POST /parking/search/ai) - PC 버전 AiSearchService 와 같은 3단계
///  1단계  키워드: 문장에서 뽑은 조건(공영/민영, 무료/유료, 요금 상한, 차종, 24시간, 노상/노외/부설, 이름 …)에 맞는 주차장
///  2단계  반경: 1단계 결과 중 위치 키워드 기준 반경 1,000m 안
///  3단계  정렬: 사용자가 고른 순서 (검색 결과 머리의 정렬 메뉴)
///         - AI 추천순(기본): 문장에서 읽은 의도가 1순위, 같으면 가까운 순이 2순위
///           ('저렴한' → 저렴한 순, '비싼/가격이 높은' → 높은가격순, '가까운' → 거리순, '자리 많은' → 자리 많은 순,
///            언급이 없으면 요금과 거리를 함께 고려)
///         - 거리순 / 저렴한순 / 높은가격순
class AiSearchService {
  AiSearchService(this.app);

  /// 2단계 반경 (PC 버전과 같이 1km 고정)
  static const stage2Radius = 1000;

  /// 1km 안 결과는 화면에서 정렬을 바꿀 수 있도록 거의 다 보냄 (아주 붐비는 곳만 잘림)
  static const resultLimit = 300;
  static const sorts = ['AI', 'DISTANCE', 'PRICE_ASC', 'PRICE_DESC'];
  static const intents = ['PRICE', 'PRICE_DESC', 'DISTANCE', 'SPACES'];

  final App app;

  ParkingService get parking => app.parking;

  Future<Map<String, Object?>> search(String rawQuery, double? lat, double? lng, [String? sortParam]) async {
    final query = rawQuery.trim();

    // ---------------------------------------------------------------- 1단계: 키워드 분석
    String engine;
    SearchCriteria criteria;
    final llm = await app.gemini.extractSearchParams(query);
    if (llm != null) {
      criteria = fromLlmArgs(llm.args, query);
      engine = 'GEMINI(${llm.model})';
    } else {
      criteria = ruleBasedParse(query);
      engine = 'RULE';
    }

    final sort = normalizeSort(sortParam);
    final basis = aiBasis(criteria.sortBy);
    Map<String, Object?> empty(String message) => _result(query, engine, criteria, null, const [], message,
        sortLabel(sort, criteria.sortBy), (0, 0, 0), sort, basis, const []);

    // 2단계의 중심: 위치 키워드 -> 좌표 (장소 목록 -> 네이버 지역 검색 -> 주소 -> 공공데이터 주차장 위도·경도).
    // 위치를 말했는데 못 찾으면 엉뚱한 곳(지금 지도 위치)을 검색하지 않고 멈춤.
    Center? center;
    if (!isBlank(criteria.locationKeyword)) {
      center = await parking.resolveLocation(criteria.locationKeyword, lat, lng);
      if (center == null) {
        return empty("'${criteria.locationKeyword}' 위치를 찾지 못했습니다. 역 이름, 건물 이름이나 주소로 다시 입력해 주세요.");
      }
    }
    if (center == null && lat != null && lng != null) center = Center(lat, lng, '지금 지도 위치');
    if (center == null) return empty("검색할 위치를 알 수 없습니다. '용산역 주변'처럼 장소를 함께 입력해 주세요.");

    // 1단계: 키워드 조건에 맞는 주차장 수 (전체 DB) / 2단계: 그중 반경 1km 안
    final (stage1Count, stage2) = await _stage12(criteria, center);

    // ---------------------------------------------------------------- 3단계
    var lots = await _stage3(stage2, criteria);
    final found = lots.length;
    final ai = aiOrder(lots, criteria.sortBy);
    lots = sort == 'AI' ? ai : sorted(lots, sort);
    if (lots.length > resultLimit) lots = lots.sublist(0, resultLimit);
    final shown = {for (final l in lots) l.lot.lotId};
    final aiIds = [for (final l in ai) if (shown.contains(l.lot.lotId)) l.lot.lotId];
    final label = sortLabel(sort, criteria.sortBy);

    final where = "'${criteria.locationKeyword ?? '지도 위치'}'";
    String message;
    if (stage1Count == 0) {
      message = '1단계: 키워드 조건(${conditionText(criteria)})에 맞는 주차장이 없습니다. 조건을 줄여 보세요.';
    } else if (found == 0) {
      message = '1단계 조건에 맞는 주차장 ${_n(stage1Count)}곳 중 $where 반경 1km 안에는 없습니다. 장소를 바꿔 보세요.';
    } else {
      message = '1단계 조건 일치 ${_n(stage1Count)}곳 → 2단계 $where 1km 안 ${_n(found)}곳 → 3단계 $label'
          '${found > lots.length ? ' (상위 ${lots.length}곳)' : ''}';
    }
    return _result(query, engine, criteria, center, lots, message, label, (stage1Count, found, lots.length), sort, basis, aiIds);
  }

  Map<String, Object?> _result(String query, String engine, SearchCriteria c, Center? center, List<LotSummary> lots,
          String message, String orderLabel, (int, int, int) stages, String sort, String basis, List<int> aiIds) =>
      {
        'query': query,
        'engine': engine,
        'criteria': c.toJson(),
        'center': center?.toJson(),
        'lots': [for (final l in lots) l.toJson()],
        'message': message,
        'orderLabel': orderLabel,
        'stages': {'keywordMatched': stages.$1, 'withinRadius': stages.$2, 'shown': stages.$3},
        'sort': sort,
        'aiBasis': basis,
        'aiOrder': aiIds,
      };

  static String _n(int v) {
    final s = v.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  // ================================================================ 1·2단계

  /// 1단계 조건 -> SQL WHERE (테스트에서 조건이 빠짐없이 들어가는지 확인)
  static String stage1Where(SearchCriteria c, Map<String, Object?> params) {
    final sb = StringBuffer('1 = 1');
    if (c.category == 'PUBLIC') {
      sb.write(" AND lot_category LIKE '%공영%'");
    } else if (c.category == 'PRIVATE') {
      sb.write(" AND lot_category LIKE '%민영%'");
    }
    if (c.feeType == 'FREE') {
      sb.write(' AND is_free = 1');
    } else if (c.feeType == 'PAID') {
      sb.write(' AND is_free = 0');
    }
    if (c.maxHourlyFee != null) {
      // 요금 정보가 없는(0원인데 무료가 아닌) 주차장은 '얼마 이하' 조건을 만족한다고 볼 수 없으므로 제외
      sb.write(' AND (is_free = 1 OR (base_hourly_fee > 0 AND base_hourly_fee <= @maxFee))');
      params['maxFee'] = c.maxHourlyFee;
    }
    if (CarType.from(c.carType).isLarge) sb.write(' AND suv_allowed = 1');
    if (c.lotType != null) {
      sb.write(' AND lot_type LIKE @lotType');
      params['lotType'] = '%${c.lotType}%';
    }
    if (c.reservableOnly) sb.write(' AND reservable_spaces > 0');
    if (!isBlank(c.nameKeyword)) {
      sb.write(' AND (lower(name) LIKE @nameKw OR lower(address) LIKE @nameKw)');
      params['nameKw'] = '%${c.nameKeyword!.toLowerCase()}%';
    }
    return sb.toString();
  }

  /// (1단계 조건 일치 수, 2단계: 반경 1km 안 lotId -> 거리 m)
  Future<(int, Map<int, int>)> _stage12(SearchCriteria c, Center center) async {
    final params = <String, Object?>{};
    final where = stage1Where(c, params);
    final db = app.db;

    // 1단계 수: 운영시간 문자열은 DB 에서 비교하기 어려워 24시간 조건만 앱에서 확인
    int stage1;
    if (c.open24h) {
      final rows = await db.query('SELECT oper_info FROM parking_lot WHERE $where', params);
      stage1 = rows.where((r) => isOpen24h(r.s('oper_info'))).length;
    } else {
      stage1 = await db.count('SELECT count(*) FROM parking_lot WHERE $where', params);
    }

    // 2단계: 1단계 조건 + 반경 1km (먼저 네모 범위로 줄이고 거리 계산)
    final dLat = latDelta(stage2Radius.toDouble());
    final dLng = lngDelta(center.lat, stage2Radius.toDouble());
    final box = {
      ...params,
      'minLat': center.lat - dLat,
      'maxLat': center.lat + dLat,
      'minLng': center.lng - dLng,
      'maxLng': center.lng + dLng,
    };
    final rows = await db.query(
      'SELECT lot_id, latitude, longitude, oper_info FROM parking_lot WHERE $where '
      'AND latitude BETWEEN @minLat AND @maxLat AND longitude BETWEEN @minLng AND @maxLng',
      box,
    );
    final within = <int, int>{};
    for (final r in rows) {
      if (c.open24h && !isOpen24h(r.s('oper_info'))) continue;
      final d = javaRound(distanceMeters(center.lat, center.lng, r.d('latitude'), r.d('longitude')));
      if (d <= stage2Radius) within[r.i('lot_id')] = d;
    }
    return (stage1, within);
  }

  // ================================================================ 3단계

  Future<List<LotSummary>> _stage3(Map<int, int> stage2, SearchCriteria c) async {
    if (stage2.isEmpty) return [];
    final lots = <Lot>[];
    final ids = stage2.keys.toList();
    for (var i = 0; i < ids.length; i += 500) {
      final chunk = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
      final rows = await app.db.query('SELECT $lotColumns FROM parking_lot WHERE lot_id IN (${chunk.join(',')})');
      lots.addAll(rows.map(Lot.new));
    }
    final fees = await feesFor(app.db, lots, today());
    final out = <LotSummary>[];
    for (final lot in lots) {
      final s = LotSummary(lot, fees[lot.lotId]!, stage2[lot.lotId]);
      // 오늘 날짜 특별 요금이 상한을 넘으면 1단계 조건(요금 상한)에 맞지 않음
      if (c.maxHourlyFee != null && !lot.free && s.hourlyFee > c.maxHourlyFee!) continue;
      out.add(s);
    }
    return out;
  }

  // ---------------------------------------------------------------- 3단계 정렬

  static String normalizeSort(String? s) {
    if (s == null) return 'AI';
    var u = s.trim().toUpperCase();
    if (u == 'PRICE' || u == 'CHEAP') u = 'PRICE_ASC';
    return sorts.contains(u) ? u : 'AI';
  }

  static List<LotSummary> sorted(List<LotSummary> lots, String sort) => stableSorted(
      lots,
      switch (sort) {
        'DISTANCE' => nearestFirst,
        'PRICE_DESC' => priciestFirst,
        _ => cheapestFirst,
      });

  /// AI 추천순: 문장에서 읽은 정렬 의도가 1순위, 가까운 순이 2순위
  static List<LotSummary> aiOrder(List<LotSummary> lots, String intent) {
    switch (intent) {
      case 'PRICE':
        return sorted(lots, 'PRICE_ASC');
      case 'PRICE_DESC':
        return sorted(lots, 'PRICE_DESC');
      case 'DISTANCE':
        return sorted(lots, 'DISTANCE');
      case 'SPACES':
        return stableSorted(lots, (a, b) {
          final x = b.lot.reservableSpaces.compareTo(a.lot.reservableSpaces);
          return x != 0 ? x : nearestFirst(a, b);
        });
    }
    // 언급 없음: 요금 순위와 거리 순위를 반반 (둘 다 0~1 로 맞춤), 같으면 저렴한 순
    final n = lots.length;
    if (n <= 1) return List.of(lots);
    final score = <int, double>{};
    final byPrice = sorted(lots, 'PRICE_ASC');
    final byDist = sorted(lots, 'DISTANCE');
    for (var i = 0; i < n; i++) {
      final l = byPrice[i];
      final p = priceTier(l) == 3 ? 1.0 : i / (n - 1); // 요금 정보 없음은 가장 뒤 취급
      score[l.lot.lotId] = (score[l.lot.lotId] ?? 0.0) + p * 0.5;
    }
    for (var i = 0; i < n; i++) {
      final id = byDist[i].lot.lotId;
      score[id] = (score[id] ?? 0.0) + i / (n - 1) * 0.5;
    }
    return stableSorted(lots, (a, b) {
      final x = score[a.lot.lotId]!.compareTo(score[b.lot.lotId]!);
      return x != 0 ? x : cheapestFirst(a, b);
    });
  }

  static String aiBasis(String? intent) => switch (intent ?? '') {
        'PRICE' => "문장에 '저렴한' → 저렴한 순",
        'PRICE_DESC' => "문장에 '비싼' → 높은가격순",
        'DISTANCE' => "문장에 '가까운' → 거리순",
        'SPACES' => "문장에 '자리 여유' → 예약 가능 자리 많은 순",
        _ => '정렬 언급 없음 → 요금과 거리를 함께 고려',
      };

  static String sortLabel(String sort, String? intent) => switch (sort) {
        'DISTANCE' => '거리순',
        'PRICE_ASC' => '저렴한순',
        'PRICE_DESC' => '높은가격순',
        _ => 'AI 추천순 (${aiBasis(intent).replaceFirst(RegExp(r'^.*→ '), '')})',
      };

  static int _dist(LotSummary l) => l.distanceM ?? 1 << 30;

  /// 거리순: 가까운 순, 같은 거리면 저렴한 순
  static int nearestFirst(LotSummary a, LotSummary b) {
    var x = _dist(a).compareTo(_dist(b));
    if (x != 0) return x;
    x = priceTier(a).compareTo(priceTier(b));
    return x != 0 ? x : priceValue(a).compareTo(priceValue(b));
  }

  static const _descRank = {1: 0, 2: 1, 0: 2, 3: 3};

  /// 높은가격순: 1시간 요금 높은 순 → 하루 요금만 있는 곳(높은 순) → 무료 → 요금 정보 없음. 같은 요금이면 가까운 순
  static int priciestFirst(LotSummary a, LotSummary b) {
    var x = _descRank[priceTier(a)]!.compareTo(_descRank[priceTier(b)]!);
    if (x != 0) return x;
    x = priceValue(b).compareTo(priceValue(a));
    return x != 0 ? x : _dist(a).compareTo(_dist(b));
  }

  /// 저렴한 순: 무료 → 1시간 요금 낮은 순 → 하루 요금만 있는 곳 → 요금 정보 없음. 같은 요금이면 가까운 순
  static int cheapestFirst(LotSummary a, LotSummary b) {
    var x = priceTier(a).compareTo(priceTier(b));
    if (x != 0) return x;
    x = priceValue(a).compareTo(priceValue(b));
    return x != 0 ? x : _dist(a).compareTo(_dist(b));
  }

  static int priceTier(LotSummary l) {
    if (l.lot.free) return 0;
    if (l.fee.hourlyFee > 0) return 1;
    if (l.fee.dailyFee > 0) return 2;
    return 3;
  }

  static int priceValue(LotSummary l) {
    if (l.lot.free) return 0;
    if (l.fee.hourlyFee > 0) return l.fee.hourlyFee;
    if (l.fee.dailyFee > 0) return l.fee.dailyFee;
    return 0;
  }

  static final _timeRange = RegExp(r'(\d{1,2}):(\d{2})~(\d{1,2}):(\d{2})');

  /// 운영시간 문자열의 시간대가 모두 00:00~24:00(또는 23:59, 같은 시각)이면 24시간 운영
  static bool isOpen24h(String? operInfo) {
    if (operInfo == null || operInfo.trim().isEmpty) return false;
    var any = false;
    for (final m in _timeRange.allMatches(operInfo)) {
      any = true;
      final open = int.parse(m[1]!) * 60 + int.parse(m[2]!);
      final close = int.parse(m[3]!) * 60 + int.parse(m[4]!);
      if (!((open == 0 && close >= 23 * 60 + 59) || open == close)) return false;
    }
    return any;
  }

  /// 1단계 조건 설명 (화면·메시지용)
  static String conditionText(SearchCriteria c) {
    final parts = <String>[
      if (c.category == 'PUBLIC') '공영',
      if (c.category == 'PRIVATE') '민영',
      if (c.feeType == 'FREE') '무료',
      if (c.feeType == 'PAID') '유료(무료 제외)',
      if (c.maxHourlyFee != null) '1시간 ${c.maxHourlyFee}원 이하',
      if (CarType.from(c.carType).isLarge) '대형차 가능',
      if (c.lotType != null) c.lotType!,
      if (c.open24h) '24시간 운영',
      if (c.reservableOnly) '앱 예약 가능',
      if (c.nameKeyword != null) "이름에 '${c.nameKeyword}'",
    ];
    return parts.isEmpty ? '추가 조건 없음' : parts.join(', ');
  }

  // ================================================================ LLM 결과 + 규칙 파서

  /// Gemini 가 준 값이 있으면 그 값을 쓰고, 비어 있는 값만 규칙 파서로 채움.
  /// 단, 문장에 근거가 분명한 '저렴한/비싼' 방향은 문장을 따르고, 문장에 없는 요금 상한·이름 조건은 쓰지 않음.
  static SearchCriteria fromLlmArgs(Map<String, dynamic> args, String query) {
    final rule = ruleBasedParse(query);

    var keywords = <String>[];
    final kw = args['keywords'];
    if (kw is List) {
      for (final k in kw) {
        final t = k?.toString().trim() ?? '';
        if (t.isNotEmpty && !keywords.contains(t)) keywords.add(t);
      }
    }
    if (keywords.isEmpty) keywords = rule.keywords;

    final useCurrent = _bool(args['use_current_location']) || rule.useCurrentLocation;
    // Gemini 가 위치에 '근처', '비싼' 같은 조건 단어를 붙여 주면 떼어 냄
    var location = locationFrom(_text(args, 'location_keyword') ?? '');
    if (location == null && !useCurrent) location = rule.locationKeyword;
    if (useCurrent) location = null;

    var nameKw = _text(args, 'name_keyword');
    if (nameKw != null && (location != null && (nameKw == location || location.contains(nameKw) || nameKw.contains(location)))) {
      nameKw = null; // 위치를 이름 조건으로 중복 사용하지 않음
    }
    // '비싼', '저렴한' 같은 조건 단어나 문장에 없는 말을 이름 조건으로 쓰면 결과가 0곳이 됨
    if (nameKw != null && (_isConditionWord(nameKw) || !query.replaceAll(' ', '').contains(nameKw.replaceAll(' ', '')))) {
      nameKw = null;
    }

    var carType = _text(args, 'car_type');
    if (carType == null || carType.toUpperCase() == 'GENERAL') carType = rule.carType;

    var category = _text(args, 'category')?.toUpperCase();
    if (category == null || category == 'ANY') category = rule.category;

    var feeType = _text(args, 'fee_type')?.toUpperCase();
    if (feeType == null || feeType == 'ANY') feeType = rule.feeType;

    var lotType = normalizeLotType(_text(args, 'lot_type'));
    lotType ??= rule.lotType;

    // 문장에 숫자 금액이 없으면 Gemini 가 넣은 요금 상한은 쓰지 않음 ('비싼'·'저렴한'만으로 상한을 지어내는 경우)
    int? maxFee = args['max_hourly_fee'] == null || !RegExp(r'[0-9]|천|만').hasMatch(query) ? null : _int(args['max_hourly_fee']);
    if (maxFee != null && maxFee <= 0) maxFee = null;
    maxFee ??= rule.maxHourlyFee;
    if (feeType == 'FREE') maxFee = null;

    final open24h = _bool(args['open_24h']) || rule.open24h;
    final reservable = _bool(args['reservable_only']) || rule.reservableOnly;

    // 정렬 의도 (출력 1순위)
    final llmIntent = _text(args, 'sort_by')?.toUpperCase();
    var intent = llmIntent != null && intents.contains(llmIntent) ? llmIntent : rule.sortBy;
    // 요금 방향은 문장을 따름: Gemini 가 '비싼'을 NONE·PRICE(저렴한) 로 읽거나 '비싼 곳 말고'를 PRICE_DESC 로 읽는 경우
    final ruleIsPrice = rule.sortBy == 'PRICE' || rule.sortBy == 'PRICE_DESC';
    if (ruleIsPrice && intent != rule.sortBy && (intent == 'PRICE' || intent == 'PRICE_DESC' || intent == 'BALANCED')) {
      intent = rule.sortBy;
    }

    return SearchCriteria(
      keywords: keywords,
      locationKeyword: location,
      useCurrentLocation: useCurrent,
      nameKeyword: nameKw,
      carType: CarType.from(carType).code,
      category: _normalizeCategory(category),
      feeType: _normalizeFeeType(feeType),
      lotType: lotType,
      maxHourlyFee: maxFee,
      open24h: open24h,
      reservableOnly: reservable,
      sortBy: intent,
    );
  }

  static final _feePattern = RegExp(r'(\d+(?:\.\d+)?)\s*(천|만)?\s*원?\s*(이하|이내|아래|까지)');
  static final _radiusPattern = RegExp(r'(\d+)\s*(m|미터|km|킬로)');
  static final _walkPattern = RegExp(r'걸어서\s*(\d+)\s*분');

  /// '무료 제외', '공영 말고', '무료가 아닌' 같은 부정 표현
  static const _neg = r'\s*(은|는|이|가|을|를|만|주차장|주차장은|주차장을)?\s*(제외|빼고|뺀|말고|아닌|아니|없는|싫은)';
  static final _largeCar = RegExp(r'대형\s*(차|승용|세단|suv|SUV)|큰\s*차|suv|승합', caseSensitive: false);

  /// 위치 키워드에서 제외할 단어 (토큰 단위 완전 일치)
  static const _noiseTokens = {
    '근처', '주변', '인근', '부근', '주위', '가까운', '가장', '제일', '젤', '저렴한', '싼', '싸고', '저렴하고', '값싼', '가성비',
    '좋은', '주차장', '주차', '가능한', '가능', '할', '수', '있는', '곳', '데', '찾아줘', '찾아', '알려줘', '추천', '추천해줘',
    '해줘', '보여줘', 'suv', '경차', '전기차', '친환경차', '승합차', '대형', '대형차', '큰', '무료', '유료', '공영', '민영',
    '민간', '사설', '공공', '좀', '내', '현재', '위치', '여기', '차', '자리', '예약', '예약되는', '거리', '이내', '이하', '정도',
    '쯤', '걸어서', '도보', '종일', '하루', '종일권', '월주차', '공짜', '노상', '노외', '부설', '제외', '빼고', '말고', '아닌',
    '없는', '24시간', '심야', '밤샘', '밤새', '여유', '여유로운', '여유있는', '넉넉한', '넉넉', '빈자리', '많은', '많고',
    '널널한', '비싼', '가능하고', '하는', '있고', '되는', '곳이', '데가', '어디', '어디야', '알려', '줘',
    // 정렬·요금 표현 ('가격이 높은 순서대로' 가 위치 이름에 섞이지 않게)
    '비싸고', '비싸게', '비싼데', '고가', '고급', '가격', '가격이', '가격은', '가격대', '요금', '요금이', '요금은', '금액',
    '금액이', '높은', '높고', '낮은', '낮고', '센', '순서', '순서로', '순서대로', '순', '순으로', '대로', '정렬', '최저가',
  };

  /// 화면에 보여 줄 키워드에서 뺄 말 (문법 요소·요청 표현)
  static const _fillerTokens = {
    '근처', '주변', '인근', '부근', '주위', '좀', '곳', '데', '찾아줘', '찾아', '알려줘', '추천', '추천해줘', '해줘', '보여줘',
    '있는', '할', '수', '내', '어디', '어디야', '있어', '있나요', '주세요', '찾아주세요',
  };

  /// 토큰 끝에 붙은 조사/표현 (앞에 2글자 이상 남을 때만 제거). '로'·'을' 은 빼 둠: 을지로·테헤란로 같은 이름이 잘리지 않게
  static const _suffixes = ['근처에서', '근처', '주변에서', '주변에', '주변', '에서', '으로', '에', '의'];

  /// Gemini 를 사용할 수 없을 때(또는 Gemini 가 비워 둔 값)를 위한 규칙 기반 파서 (PC 버전 + '비싼' 의도)
  static SearchCriteria ruleBasedParse(String query) {
    final q = query.trim();

    // 차종: '대형마트' 같은 말은 차종이 아님
    var carType = CarType.general.code;
    final large = _largeCar.firstMatch(q);
    if (large != null) {
      final m = large.group(0)!.toLowerCase();
      carType = m.contains('suv') ? CarType.suv.code : (m.contains('승합') ? CarType.van.code : CarType.large.code);
    } else if (RegExp(r'중형\s*(차|승용)').hasMatch(q)) {
      carType = CarType.midsize.code;
    } else if (RegExp(r'소형\s*(차|승용)').hasMatch(q)) {
      carType = CarType.small.code;
    } else if (q.contains('경차')) {
      carType = CarType.compact.code;
    } else if (q.contains('전기차') || q.contains('전기 차') || q.contains('친환경차')) {
      carType = CarType.ev.code;
    }

    // 공영 / 민영 (부정 표현 포함)
    final pubWord = q.contains('공영');
    final privWord = q.contains('민영') || q.contains('민간') || q.contains('사설');
    final pubNeg = negated(q, '공영');
    final privNeg = negated(q, '민영') || negated(q, '민간') || negated(q, '사설');
    var category = 'ANY';
    if (pubNeg && !privNeg) {
      category = 'PRIVATE';
    } else if (privNeg && !pubNeg) {
      category = 'PUBLIC';
    } else if (pubWord && !privWord) {
      category = 'PUBLIC';
    } else if (privWord && !pubWord) {
      category = 'PRIVATE';
    }

    // 무료 / 유료 (부정 표현 포함: '무료 제외' -> 유료만)
    var feeType = 'ANY';
    if (negated(q, '무료') || negated(q, '공짜')) {
      feeType = 'PAID';
    } else if (negated(q, '유료')) {
      feeType = 'FREE';
    } else if (q.contains('유료')) {
      feeType = 'PAID';
    } else if (q.contains('무료') || q.contains('공짜')) {
      feeType = 'FREE';
    }

    String? lotType;
    for (final t in ['노상', '노외', '부설']) {
      if (q.contains(t) && !negated(q, t)) {
        lotType = t;
        break;
      }
    }

    final open24h = q.contains('24시간') || q.contains('24 시간') || q.contains('밤샘') || q.contains('밤새') || q.contains('심야');
    final reservable = q.contains('예약 가능') || q.contains('예약가능') || q.contains('예약되는') || q.contains('여유') ||
        q.contains('빈자리') || q.contains('자리 많') || q.contains('자리많') || q.contains('넉넉');

    int? maxFee;
    final fm = _feePattern.firstMatch(q);
    if (fm != null) {
      var v = double.parse(fm.group(1)!);
      if (fm.group(2) == '천') {
        v *= 1000;
      } else if (fm.group(2) == '만') {
        v *= 10000;
      }
      maxFee = v.toInt();
    }
    if (feeType == 'FREE') maxFee = null;

    final useCurrent = q.contains('내 주변') || q.contains('현재 위치') || q.contains('여기') || q.contains('내 위치');
    final location = useCurrent ? null : locationFrom(q);

    return SearchCriteria(
      keywords: extractKeywords(q),
      locationKeyword: location,
      useCurrentLocation: useCurrent,
      carType: carType,
      category: category,
      feeType: feeType,
      lotType: lotType,
      maxHourlyFee: maxFee,
      open24h: open24h,
      reservableOnly: reservable,
      sortBy: sortIntent(q),
    );
  }

  /// 위치 키워드: 조건 단어가 아닌 말이 이어진 첫 덩어리 (최대 4토큰).
  /// 위치가 시작된 뒤 조건 단어가 나오면 거기서 끝냄 -> "서울시청 근처에 대형차 가능하고 …" 는 "서울시청" 만.
  /// 도로 이름 뒤 번지는 남김 -> "세종대로 110 근처" 는 "세종대로 110"
  static String? locationFrom(String text) {
    var cleaned = text.replaceAll(_feePattern, ' ');
    cleaned = cleaned.replaceAll(_walkPattern, ' ');
    cleaned = cleaned.replaceAll(_radiusPattern, ' ');
    cleaned = cleaned.replaceAll(RegExp(r'[^0-9A-Za-z가-힣\s-]'), ' ');
    final kept = <String>[];
    for (final token in cleaned.trim().split(RegExp(r'\s+'))) {
      final t = _stripSuffix(token.replaceAll(RegExp(r'^-+|-+$'), ''));
      final houseNumber =
          RegExp(r'^\d+(-\d+)?$').hasMatch(t) && kept.isNotEmpty && RegExp(r'(로|길|동|가|리)$').hasMatch(kept.last);
      final condition = t.trim().isEmpty ||
          _noiseTokens.contains(t.toLowerCase()) ||
          t.contains('주차') ||
          t.contains('저렴') ||
          RegExp(r'^[0-9,.\-]+(원|천원|만원|분|m|km)?$').hasMatch(t) ||
          _largeCar.hasMatch(t) && _largeCar.firstMatch(t)!.group(0) == t ||
          _isConditionWord(t);
      if (condition && !houseNumber) {
        if (kept.isEmpty) continue; // 위치 앞의 조건 단어는 건너뜀
        break; // 위치 뒤의 조건 단어에서 끝
      }
      kept.add(t);
      if (kept.length >= 4) break;
    }
    final location = kept.join(' ').trim();
    return location.length < 2 ? null : location;
  }

  // 정렬 의도 (= AI 추천순의 1순위)
  /// '비싼', '비싸게', '고가', '가격이 높은', '요금 높은', '높은 가격' …
  static final intentPriceDesc =
      RegExp(r'비싼|비싸|고가|(가격|요금|금액)\s*(이|가|은|는)?\s*(높|센|쎈)|높은\s*(가격|요금|금액)');
  static final intentPrice =
      RegExp(r'저렴|가성비|최저가|(?<!비)싼|(?<!비)싸게|(?<!비)싸고|값싼|(가격|요금|금액)\s*(이|가|은|는)?\s*낮|낮은\s*(가격|요금|금액)');
  static final intentDistance = RegExp(r'가까운|가까이|가깝|제일 가까|가장 가까|걸어서|도보');
  static final intentSpaces = RegExp(r'자리\s*많|여유|넉넉|빈자리|널널');

  /// '비싼 곳 말고', '비싸지 않은', '비싼 데 빼고' -> 저렴한 쪽을 원함
  static final _expensiveNegated = RegExp(r'^\S*\s*(곳|데|주차장)?\s*(은|는|이|가|을|를)?\s*(말고|빼고|제외|아닌|싫|않)');

  /// '비싼 순', '가격이 높은 순서대로', '저렴한 순으로' 처럼 '…순' 으로 분명히 말한 정렬
  static final _orderWord = RegExp(r'^\S{0,2}\s*순');

  /// 문장의 정렬 의도 (AI 추천순의 기준)
  ///  1) '비싼 순'·'저렴한 순'·'가까운 순' 처럼 '…순' 으로 말한 것이 있으면 그것 ('가까운 곳 중 비싼 순' -> 높은가격순)
  ///  2) 없으면 문장에서 먼저 나온 것
  static String sortIntent(String q) {
    final patterns = {'PRICE_DESC': intentPriceDesc, 'PRICE': intentPrice, 'DISTANCE': intentDistance, 'SPACES': intentSpaces};
    String? explicit;
    var explicitAt = 1 << 30;
    patterns.forEach((intent, re) {
      for (final m in re.allMatches(q)) {
        if (m.start < explicitAt && _orderWord.hasMatch(q.substring(m.end))) {
          explicitAt = m.start;
          explicit = intent;
        }
      }
    });
    if (explicit != null) {
      final rest = q.substring(explicitAt);
      if (explicit == 'PRICE_DESC' && (_expensiveNegated.hasMatch(rest.replaceFirst(intentPriceDesc, '')))) return 'PRICE';
      return explicit!;
    }

    var best = 'BALANCED';
    var at = 1 << 30;
    void consider(String intent, int start) {
      if (start < at) {
        at = start;
        best = intent;
      }
    }

    final desc = intentPriceDesc.firstMatch(q);
    if (desc != null) {
      final after = q.substring(desc.end);
      if (_expensiveNegated.hasMatch(after) || q.contains('비싸지 않')) {
        consider('PRICE', desc.start); // '비싼 곳 말고' -> 저렴한 쪽
      } else if (!after.startsWith('도')) {
        consider('PRICE_DESC', desc.start); // '비싸도 되니까 가까운 곳' 은 가격 조건이 아님
      }
    }
    final cheap = intentPrice.firstMatch(q);
    if (cheap != null) consider('PRICE', cheap.start);
    final near = intentDistance.firstMatch(q);
    if (near != null) consider('DISTANCE', near.start);
    final spaces = intentSpaces.firstMatch(q);
    if (spaces != null) consider('SPACES', spaces.start);
    return best;
  }

  /// 조건·정렬 단어인지 ('비싼', '저렴한', '가격이' …) - 위치나 이름 조건으로 쓰지 않음
  static bool _isConditionWord(String t) {
    final w = t.trim();
    if (w.isEmpty) return true;
    if (_noiseTokens.contains(w.toLowerCase())) return true;
    final m = [intentPriceDesc, intentPrice, intentSpaces].map((r) => r.firstMatch(w)).whereType<RegExpMatch>();
    // 단어 전체가 조건 표현이면 (예: '비싼', '비싸고') - '고가도로' 처럼 이름 일부인 경우는 조건 단어가 아님
    return m.any((x) => w.length - (x.end - x.start) <= 1);
  }

  /// 화면 표시용 핵심 키워드: "용산역 주변에 저렴한 주차장" -> [용산역, 저렴한, 주차장]
  static List<String> extractKeywords(String query) {
    final out = <String>[];
    for (final token in query.replaceAll(RegExp(r'[^0-9A-Za-z가-힣\s]'), ' ').trim().split(RegExp(r'\s+'))) {
      final t = _stripSuffix(token);
      if (t.trim().isEmpty || _fillerTokens.contains(t) || out.contains(t)) continue;
      out.add(t);
      if (out.length >= 8) break;
    }
    return out;
  }

  static String _stripSuffix(String token) {
    for (final suffix in _suffixes) {
      if (token.endsWith(suffix) && token.length - suffix.length >= 2) return token.substring(0, token.length - suffix.length);
    }
    return token;
  }

  /// word 바로 뒤에 부정 표현이 오는지 ('무료 제외', '공영은 빼고', '무료가 아닌')
  static bool negated(String q, String word) => RegExp(RegExp.escape(word) + _neg).hasMatch(q);

  static String _normalizeCategory(String? s) => s == 'PUBLIC' || s == 'PRIVATE' ? s! : 'ANY';

  static String _normalizeFeeType(String? s) => s == 'FREE' || s == 'PAID' ? s! : 'ANY';

  static String? normalizeLotType(String? s) {
    if (s == null) return null;
    final u = s.toUpperCase();
    if (s.contains('노상') || u == 'ON_STREET') return '노상';
    if (s.contains('노외') || u == 'OFF_STREET') return '노외';
    if (s.contains('부설') || u == 'ANNEXED' || u == 'BUILDING') return '부설';
    return null;
  }

  static String? _text(Map<String, dynamic> m, String key) {
    final v = m[key];
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  static bool _bool(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) return v.trim().toLowerCase() == 'true';
    return false;
  }

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? double.tryParse(v.trim())?.toInt() ?? 0;
    return 0;
  }
}

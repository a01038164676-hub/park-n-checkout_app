import '../app.dart';
import '../clients.dart';
import '../db.dart';
import '../domain.dart';
import '../util.dart';
import 'parking_service.dart';

/// 어디서 찾았는지 (PLACE / SEARCH / GEOCODE / LOT_NAME / LOT_ADDRESS)
class Resolved {
  const Resolved(this.center, this.source);

  final Center center;
  final String source;
}

/// 지명 -> 좌표. AI 검색과 키워드 검색이 함께 씁니다. (PC 버전 LocationResolver 와 같은 순서)
///  1. 미리 넣어 둔 장소 목록 (place 테이블: 강남역, 코엑스 …)  - 가장 빠름
///  2. 네이버 지역 검색 (장소 이름: 서울시청, 경복궁, 대구 반월당 …)  - 키가 없으면 건너뜀
///     (입력이 주소처럼 생겼으면 3번을 먼저)
///  3. 네이버 Geocoding (주소: 세종대로 110 …)
///  4. 공공데이터 주차장 이름 + 위도·경도
///  5. 공공데이터 주차장 주소 + 위도·경도
/// 같은 이름이 여러 곳이면(롯데월드 서울/부산, 시청 …) 지금 보고 있는 지도와 가까운 곳을 고릅니다.
class LocationResolver {
  LocationResolver(this.app);

  final App app;

  Db get db => app.db;

  /// 시·도 이름 (주소에 들어 있는지로 같은 이름 장소를 거름)
  static const regions = ['서울', '부산', '대구', '인천', '광주', '대전', '울산', '세종', '경기', '강원', '충북', '충남', '전북',
      '전남', '경북', '경남', '제주'];

  /// 흔한 줄임말
  static const aliases = {'고터': '고속터미널', '강남고터': '고속터미널', '서울대입구': '서울대입구역', '인천공항': '인천국제공항'};

  /// "세종대로 110", "망원동 123-4", "테헤란로 5길 12" 처럼 주소로 보이는 입력
  static final addressLike = RegExp(r'(로|길|동|가|리)\s*\d+(-\d+)?');

  /// 장소 검색 결과를 잠깐 기억 (같은 검색을 반복할 때 API 호출 절약, 6시간)
  final _cache = <String, (Resolved, DateTime)>{};
  static const _cacheTime = Duration(hours: 6);

  /// [nearLat]/[nearLng]: 지금 보고 있는 지도 가운데 (없으면 null). 같은 이름이 여러 곳일 때 가까운 곳을 고름
  Future<Resolved?> resolve(String? keyword, double? nearLat, double? nearLng) async {
    if (isBlank(keyword)) return null;
    final q = normalize(keyword!);
    if (q.length < 2) return null;

    final place = await findPlace(q);
    if (place != null) {
      return Resolved(Center(place.d('latitude'), place.d('longitude'), place.s('name')), 'PLACE');
    }

    final key = '${q.replaceAll(' ', '')}|${nearLat == null || nearLng == null ? '-' : '${(nearLat * 10).round()},${(nearLng * 10).round()}'}';
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.$2) < _cacheTime) return hit.$1;

    Resolved? found;
    if (addressLike.hasMatch(q)) {
      found = await _geocode(q) ?? await _search(q, nearLat, nearLng);
    } else {
      found = await _search(q, nearLat, nearLng) ?? await _geocode(q);
    }
    found ??= await _fromLots(q, nearLat, nearLng);
    if (found != null) {
      if (_cache.length > 500) _cache.remove(_cache.keys.first);
      _cache[key] = (found, DateTime.now());
    }
    return found;
  }

  // ------------------------------------------------------------ 1. 미리 넣어 둔 장소

  /// 장소 목록에서 찾기 (띄어쓰기 무시)
  Future<Row?> findPlace(String keyword) async {
    final q = normalize(keyword);
    for (final name in {q, q.replaceAll(' ', '')}) {
      final exact = await db.one('SELECT * FROM place WHERE name = @n ORDER BY place_id LIMIT 1', {'n': name});
      if (exact != null) return exact;
    }
    final compact = q.replaceAll(' ', '');
    final contains = await db.query(
      "SELECT * FROM place WHERE lower(name) LIKE lower(@q) ESCAPE '!' ORDER BY place_id",
      {'q': likeContains(compact)},
    );
    if (contains.isNotEmpty) {
      var best = contains.first; // 이름이 가장 짧은 것
      for (final p in contains) {
        if ((p.s('name') ?? '').length < (best.s('name') ?? '').length) best = p;
      }
      return best;
    }
    // "서울시청역", "부산역앞" 처럼 장소 이름 앞뒤에 지역명이나 짧은 말만 붙은 경우.
    // "서울역사박물관" 이 "서울역" 으로 잘못 잡히지 않도록 남는 말이 짧을 때만 인정
    Row? found;
    for (final p in await db.query('SELECT * FROM place ORDER BY place_id')) {
      final name = p.s('name') ?? '';
      if (name.isEmpty || !compact.contains(name)) continue;
      final rest = compact.replaceAll(name, '');
      if (rest.length > 2 && !regions.contains(rest)) continue;
      if (found == null || name.length > (found.s('name') ?? '').length) found = p;
    }
    return found;
  }

  // ------------------------------------------------------------ 2. 네이버 지역 검색

  Future<Resolved?> _search(String q, double? nearLat, double? nearLng) async {
    var hits = await app.localSearch.search(q);
    if (hits.isEmpty && q.contains(' ')) hits = await app.localSearch.search(q.replaceAll(' ', ''));
    final h = pick(hits, q, nearLat, nearLng);
    if (h == null) return null;
    return Resolved(Center(h.lat, h.lng, h.title.isEmpty ? q : h.title), 'SEARCH');
  }

  /// 검색 결과 중 하나 고르기: 지역명이 있으면 그 지역 → 이름이 맞는 것 → 지도와 가까운 것
  static PlaceHit? pick(List<PlaceHit> hits, String q, double? nearLat, double? nearLng) {
    if (hits.isEmpty) return null;
    final rs = regionTokens(q);
    var c = hits;
    if (rs.isNotEmpty) {
      final inRegion = c.where((h) => rs.every((r) => '${h.address} ${h.roadAddress}'.contains(r))).toList();
      if (inRegion.isNotEmpty) c = inRegion;
    }
    final main = mainToken(q);
    final named = c.where((h) => h.title.replaceAll(' ', '').contains(main)).toList();
    if (named.isNotEmpty) c = named;
    if (nearLat != null && nearLng != null && c.length > 1 && rs.isEmpty) {
      var best = c.first;
      for (final h in c) {
        if (distanceMeters(nearLat, nearLng, h.lat, h.lng) < distanceMeters(nearLat, nearLng, best.lat, best.lng)) best = h;
      }
      return best;
    }
    return c.first;
  }

  // ------------------------------------------------------------ 3. 주소

  Future<Resolved?> _geocode(String q) async {
    final g = await app.geocoder.geocode(q);
    if (g == null) return null;
    return Resolved(Center(g.lat, g.lng, g.address ?? q), 'GEOCODE');
  }

  // ------------------------------------------------------------ 4·5. 공공데이터 주차장의 위도·경도

  Future<Resolved?> _fromLots(String q, double? nearLat, double? nearLng) async {
    final rs = regionTokens(q);
    final main = mainToken(q);
    if (main.length < 2) return null;
    var lots = await _lotsLike('name', main);
    var source = 'LOT_NAME';
    if (lots.isEmpty) {
      lots = await _lotsLike('address', main);
      source = 'LOT_ADDRESS';
    }
    if (rs.isNotEmpty) {
      lots.removeWhere((l) => l.address == null || rs.any((r) => !l.address!.contains(r)));
    }
    if (lots.isEmpty) return null;
    var best = lots.first;
    if (nearLat != null && nearLng != null && rs.isEmpty) {
      for (final l in lots) {
        if (distanceMeters(nearLat, nearLng, l.lat, l.lng) < distanceMeters(nearLat, nearLng, best.lat, best.lng)) best = l;
      }
    }
    return Resolved(Center(best.lat, best.lng, source == 'LOT_NAME' ? best.name : q), source);
  }

  Future<List<Lot>> _lotsLike(String column, String q) async {
    final rows = await db.query(
      "SELECT $lotColumns FROM parking_lot WHERE lower($column) LIKE lower(@q) ESCAPE '!' ORDER BY lot_id LIMIT 50",
      {'q': likeContains(q)},
    );
    return rows.map(Lot.new).toList();
  }

  // ------------------------------------------------------------ 도움 함수

  /// 앞뒤 공백·연속 공백 정리 + 줄임말
  static String normalize(String keyword) {
    final q = keyword.trim().replaceAll(RegExp(r'\s+'), ' ');
    return aliases[q.replaceAll(' ', '')] ?? q;
  }

  /// "대구 반월당" -> [대구], "부천시 심곡동" -> [부천시] (마지막 말은 장소 이름으로 봄)
  static List<String> regionTokens(String q) {
    final tokens = q.split(' ');
    if (tokens.length < 2) return const [];
    final out = <String>[];
    for (var i = 0; i < tokens.length - 1; i++) {
      final t = tokens[i];
      if (regions.contains(t) || (t.length >= 2 && RegExp(r'^.+(시|도|군|구)$').hasMatch(t))) out.add(t);
    }
    return out;
  }

  /// 지역명을 뺀 장소 이름 (띄어쓰기 없이)
  static String mainToken(String q) {
    final rs = regionTokens(q);
    return q.split(' ').where((t) => !rs.contains(t)).join();
  }
}

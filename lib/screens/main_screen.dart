import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/json.dart';
import '../core/routes.dart';
import '../core/session.dart';
import '../core/store.dart';
import '../map/lot_pin.dart';
import '../map/naver_map_service.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'reserve_screen.dart';

/// 메인 (웹 main.html): 네이버 지도 + 검색(일반/AI) + 최근 검색어 + 검색 결과 + 주차장 상세 + 날짜별 요금
class MainScreen extends StatefulWidget {
  const MainScreen({super.key, this.initialLotId});

  /// 열면서 바로 상세를 보여줄 주차장
  final int? initialLotId;

  @override
  State<MainScreen> createState() => MainScreenState();
}

class _LotMarker {
  _LotMarker(this.marker, this.lot, this.specKey);

  final NMarker marker;
  Map<String, dynamic> lot;
  String specKey;
}

class _Hist {
  const _Hist(this.q, this.ai, this.at);

  final String q;
  final bool ai;
  final int at;

  Map<String, dynamic> toJson() => {'q': q, 'ai': ai, 'at': at};
}

class MainScreenState extends State<MainScreen> {
  static const _historyMax = 10;
  static const _seoulGangnam = NLatLng(37.4979, 127.0276);

  // ------------------------------------------------------------ 지도
  NaverMapController? _map;
  bool _mapAllowed = false;
  bool _initializing = true;
  String? _fallbackTitle;
  String? _fallbackText;
  final Map<int, _LotMarker> _markers = {};
  NMarker? _centerMarker;
  DateTime _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _idleTimer;
  bool _areaLoading = false;
  bool _showArea = false;
  NLatLng _defaultCenter = _seoulGangnam;

  // ------------------------------------------------------------ 검색
  final _q = TextEditingController();
  final _qFocus = FocusNode();
  bool _aiMode = false;
  bool _historyOpen = false;
  List<_Hist> _history = [];

  // ------------------------------------------------------------ 검색 결과 / AI 안내
  bool _resultsOpen = false;
  bool _hasResults = false;
  String _resultsTitle = '';
  String _resultsSub = '';
  List<Map<String, dynamic>> _results = [];
  bool _autoUpdate = false;
  bool _aiNoteOpen = false;
  String? _aiNoteHead;
  String _aiNoteBody = '';

  /// AI 분석 안내 박스·결과 설명 줄 표시 (application.yml 의 pnc.ui.show-ai-note, 배포 버전은 숨김)
  bool _showAiNote = false;
  bool _searching = false;

  /// 지금 목록: ai(AI 검색) / keyword(키워드 검색)
  String _resultsKind = '';

  /// 서버가 보낸 AI 추천 순서 (lotId) - 정렬을 바꿨다가 AI 추천순으로 돌아올 때
  List<int> _aiOrder = [];
  String _aiBasis = '';

  /// 3단계 정렬: AI(AI 추천순) / DISTANCE(거리순) / PRICE_ASC(저렴한순) / PRICE_DESC(높은가격순) - 마지막으로 고른 것을 기억
  String _sort = 'AI';
  static const _sorts = [('AI', 'AI 추천순'), ('DISTANCE', '거리순'), ('PRICE_ASC', '저렴한순'), ('PRICE_DESC', '높은가격순')];

  // ------------------------------------------------------------ 즐겨찾기 (검색창 오른쪽 별 + 검색 결과·상세의 별)
  List<Map<String, dynamic>> _favs = [];
  Set<int> _favIds = {};
  bool _favOpen = false;

  // ------------------------------------------------------------ 주차장 상세
  Map<String, dynamic>? _detail;
  int? _selectedLotId;
  String _selectedDate = isoDate(DateTime.now());
  Map<String, dynamic>? _selectedFee;
  String? _statusText;
  bool _statusFull = false;
  String _overtime = '';
  // ------------------------------------------------------------ 상세 화면 끌어서 크기 조절 (손잡이·제목 줄을 위아래로)
  /// 지금 높이(px). null = 내용 길이에 맞춤 (처음 열 때)
  double? _sheetH;
  bool _sheetDragging = false;
  final _sheetKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _autoUpdate = Store.getBool('pnc.autoUpdate');
    final savedSort = Store.getString('pnc.resultSort');
    _sort = _sorts.any((x) => x.$1 == savedSort) ? savedSort! : 'AI';
    _loadFavorites();
    _qFocus.addListener(() {
      if (_qFocus.hasFocus) _renderHistory();
    });
    NaverMapService.authFailure.addListener(_onAuthFail);
    _init();
  }

  @override
  void dispose() {
    NaverMapService.authFailure.removeListener(_onAuthFail);
    _idleTimer?.cancel();
    _q.dispose();
    _qFocus.dispose();
    super.dispose();
  }

  /// Android 뒤로가기: 열린 것부터 닫음. 닫을 게 없으면 false (앱 종료)
  bool handleBack() {
    if (_favOpen) {
      setState(() => _favOpen = false);
      return true;
    }
    if (_historyOpen) {
      _closeHistory();
      _qFocus.unfocus();
      return true;
    }
    if (_detail != null) {
      _closeSheet();
      return true;
    }
    if (_resultsOpen) {
      _closeResults();
      return true;
    }
    if (_aiNoteOpen) {
      setState(() => _aiNoteOpen = false);
      return true;
    }
    return false;
  }

  // ============================================================ 초기화
  Future<void> _init() async {
    setState(() {
      _initializing = true;
      _fallbackTitle = null;
    });
    Map<String, dynamic> cfg = {};
    try {
      cfg = await PncConfig.load();
      _showAiNote = asBool(cfg['showAiNote']); // 배포 버전 false: AI 분석 안내 박스를 숨김
      final c = asMap(cfg['defaultCenter']);
      if (c.isNotEmpty) {
        _defaultCenter = NLatLng(asDouble(c['lat'], _seoulGangnam.latitude), asDouble(c['lng'], _seoulGangnam.longitude));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _initializing = false);
      _showFallback('지도 설정을 읽지 못했습니다', errorText(e));
      return;
    }
    final clientId = asText(cfg['naverMapClientId']);
    if (clientId == null) {
      _showFallback(
        '네이버 지도를 불러오지 못했습니다',
        '네이버 지도 Client ID 가 비어 있습니다 (assets/config/pnc-secret.yml 의 pnc.naver.client-id). 검색창으로는 계속 주차장을 찾을 수 있습니다.',
      );
    } else {
      try {
        await NaverMapService.ensureInit(clientId);
        if (mounted) setState(() => _mapAllowed = true);
      } catch (e) {
        _showFallback('네이버 지도를 불러오지 못했습니다', '$e 검색창으로는 계속 주차장을 찾을 수 있습니다.');
      }
    }
    if (mounted) setState(() => _initializing = false);
    final lotId = widget.initialLotId;
    if (lotId != null) _openLot(lotId);
  }

  void _onAuthFail() {
    final ex = NaverMapService.authFailure.value;
    if (ex != null) _showFallback('네이버 지도 인증 실패', NaverMapService.describe(ex));
  }

  void _showFallback(String title, String text) {
    if (!mounted) return;
    setState(() {
      _fallbackTitle = title;
      _fallbackText = text;
    });
  }

  // ============================================================ 지도 이벤트
  void _onMapReady(NaverMapController c) {
    _map = c;
    // 처음 한 번만 자동으로 불러오고, 그다음부터는 지도를 움직이면 "이 지역 검색" 버튼을 띄움
    _quietUntil = DateTime.now().add(const Duration(milliseconds: 1500));
    _loadArea(null);
  }

  void _onCameraIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(milliseconds: 200), _onMapMoved);
  }

  void _onMapMoved() {
    if (!mounted || DateTime.now().isBefore(_quietUntil)) return; // 프로그램이 지도를 옮긴 경우
    if (_autoUpdate) {
      _loadArea('auto');
      return;
    }
    setState(() => _showArea = true);
  }

  /// 지금 보이는 지도 영역의 주차장을 불러와 표시
  /// [from]: null(처음 한 번) / 'button'("이 지역 검색") / 'auto'(지도 이동 시 결과 업데이트)
  Future<void> _loadArea(String? from) async {
    final map = _map;
    if (map == null || _areaLoading) return;
    setState(() => _areaLoading = true);
    try {
      final b = await map.getContentBounds();
      final qs = Uri(queryParameters: {
        'swLat': '${b.southWest.latitude}',
        'swLng': '${b.southWest.longitude}',
        'neLat': '${b.northEast.latitude}',
        'neLng': '${b.northEast.longitude}',
        'date': isoDate(DateTime.now()),
      }).query;
      final lots = asList(await Api.get('/parking/map?$qs'));
      if (!mounted) return;
      setState(() => _showArea = false);
      if (from != null) _leaveSearchResults();
      await _renderMarkers(lots);
      if (lots.isEmpty && mounted) {
        // 처음 실행하면 공공데이터(전국 주차장 약 1.9만 곳)를 휴대폰에 받는 동안 지도가 비어 있음
        final st = asMap(await Api.get('/parking/data-status'));
        final prog = asMap(st['progress']);
        final count = asInt(asMap(st['db'])['publicData']);
        if (!mounted) return;
        if (asBool(prog['running'])) {
          toast(context,
              '전국 주차장 정보를 받는 중입니다 (${asInt(prog['fetched'])}/${asInt(prog['totalCount'])}). 잠시 후 [이 지역 검색]을 눌러 주세요.');
        } else if (count == 0) {
          toast(context, '주차장 정보가 아직 없습니다. 설정 > 공공데이터 연결 확인에서 받을 수 있습니다.');
        } else if (from == 'button') {
          toast(context, '이 지역에는 주차장 정보가 없습니다. 지도를 옮기거나 축소해 보세요.');
        }
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _areaLoading = false);
    }
  }

  // ============================================================ 마커
  Future<void> _renderMarkers(List<Map<String, dynamic>> lots) async {
    final map = _map;
    if (map == null) return;
    final keep = lots.map((l) => asInt(l['lotId'])).toSet();
    for (final id in _markers.keys.toList()) {
      if (!keep.contains(id)) {
        final m = _markers.remove(id)!;
        try {
          await map.deleteOverlay(m.marker.info);
        } catch (_) {
          // 이미 지워진 마커
        }
      }
    }
    final add = <NMarker>{};
    for (final lot in lots) {
      final id = asInt(lot['lotId']);
      final existing = _markers[id];
      final spec = PinSpec.of(lot, selected: id == _selectedLotId);
      if (existing != null) {
        existing.lot = lot;
        await _applySpec(existing, spec);
        continue;
      }
      if (!mounted) return;
      add.add(await _newMarker(lot, spec));
    }
    if (add.isNotEmpty) await map.addOverlayAll(add);
  }

  /// 주차장 마커 하나 만들기 (지도에 올리는 것은 부르는 쪽에서)
  Future<NMarker> _newMarker(Map<String, dynamic> lot, PinSpec spec) async {
    final id = asInt(lot['lotId']);
    final icon = await PinImages.of(context, spec);
    final marker = NMarker(
      id: 'lot_$id',
      position: NLatLng(asDouble(lot['lat']), asDouble(lot['lng'])),
      icon: icon,
      size: spec.size,
      anchor: spec.anchor,
    );
    marker.setZIndex(spec.zIndex);
    marker.setOnTapListener((_) => _openLot(id));
    _markers[id] = _LotMarker(marker, lot, spec.key);
    return marker;
  }

  Future<void> _applySpec(_LotMarker m, PinSpec spec) async {
    if (m.specKey == spec.key || !mounted) return;
    m.specKey = spec.key;
    final icon = await PinImages.of(context, spec);
    try {
      m.marker
        ..setIcon(icon)
        ..setSize(spec.size)
        ..setAnchor(spec.anchor)
        ..setZIndex(spec.selected ? 200 : spec.zIndex);
    } catch (_) {
      // 지도에서 빠진 마커
    }
  }

  /// 선택된 주차장 표시만 바꿈
  Future<void> _refreshMarkerStyles() async {
    for (final m in _markers.values.toList()) {
      final id = asInt(m.lot['lotId']);
      await _applySpec(m, PinSpec.of(m.lot, selected: id == _selectedLotId));
    }
  }

  Future<void> _moveTo(Map<String, dynamic> center) async {
    final map = _map;
    if (map == null || center.isEmpty) return;
    final pos = NLatLng(asDouble(center['lat']), asDouble(center['lng']));
    // 검색 결과로 옮긴 것이므로 "이 지역 검색" 버튼을 띄우지 않음
    _quietUntil = DateTime.now().add(const Duration(milliseconds: 1500));
    setState(() => _showArea = false);
    await map.updateCamera(NCameraUpdate.scrollAndZoomTo(target: pos, zoom: 15));
    await _removeCenterMarker();
    if (!mounted) return;
    final icon = await PinImages.center(context);
    final m = NMarker(id: 'search_center', position: pos, icon: icon, size: const Size(28, 28), anchor: const NPoint(0.5, 0.5));
    m.setZIndex(10);
    _centerMarker = m;
    await map.addOverlay(m);
  }

  Future<void> _removeCenterMarker() async {
    final m = _centerMarker;
    _centerMarker = null;
    if (m == null || _map == null) return;
    try {
      await _map!.deleteOverlay(m.info);
    } catch (_) {
      // 이미 지워짐
    }
  }

  // ============================================================ 검색
  void _setMode(bool ai) => setState(() => _aiMode = ai);

  void _runSearch(String raw) {
    final q = raw.trim();
    if (q.isEmpty) {
      toast(context, '검색어를 입력하세요.');
      return;
    }
    _addHistory(q, _aiMode);
    _closeHistory();
    _qFocus.unfocus();
    if (_aiMode) {
      _aiSearch(q);
    } else {
      _keywordSearch(q);
    }
  }

  /// 지금 지도 가운데 (지도가 없으면 기본 위치)
  Future<NLatLng> _mapCenter() async {
    final map = _map;
    if (map != null) {
      try {
        return (await map.getCameraPosition()).target;
      } catch (_) {
        // 기본 위치 사용
      }
    }
    return _defaultCenter;
  }

  Future<void> _keywordSearch(String q) async {
    setState(() => _aiNoteOpen = false);
    try {
      // 지금 지도 가운데를 함께 보내면 같은 이름 장소(롯데월드 서울/부산, 시청 …)가 여러 곳일 때 가까운 곳을 고름
      final c = await _mapCenter();
      final r = asMap(await Api.get(
          '/parking/search?keyword=${Uri.encodeQueryComponent(q)}&lat=${c.latitude}&lng=${c.longitude}'));
      final lots = asList(r['lots']);
      if (!mounted) return;
      if (lots.isEmpty) {
        toast(
            context,
            asMap(r['center']).isNotEmpty
                ? "'$q' 주변에서 주차장을 찾지 못했습니다. 다른 장소나 주소로 검색해 보세요."
                : "'$q' 위치를 찾지 못했습니다. 역 이름, 건물 이름이나 주소로 다시 입력해 주세요.");
        return;
      }
      _showResults('검색 결과', "'$q' 주변 ${lots.length}곳", lots, asMap(r['center']), kind: 'keyword');
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _aiSearch(String q) async {
    final center = await _mapCenter();
    setState(() {
      _searching = true;
      _aiNoteOpen = _showAiNote;
      _aiNoteHead = null;
      _aiNoteBody = '문장을 분석하는 중…';
    });
    try {
      final r = asMap(await Api.post('/parking/search/ai', {
        'query': q,
        'lat': center.latitude,
        'lng': center.longitude,
        'sort': _sort,
      }));
      final cr = asMap(r['criteria']);
      // ① 조건 → ② 반경 1km → ③ 정렬 (PC 버전 분석 안내와 같은 모양)
      final conds = <String>[
        if (cr['category'] == 'PUBLIC') '공영',
        if (cr['category'] == 'PRIVATE') '민영',
        if (cr['feeType'] == 'FREE') '무료',
        if (cr['feeType'] == 'PAID') '유료(무료 제외)',
        if (asInt(cr['maxHourlyFee']) > 0) '1시간 ${won(cr['maxHourlyFee'])} 이하',
        if ((asText(cr['carType']) ?? 'GENERAL') != 'GENERAL') '차종 ${carTypeLabel(asStr(cr['carType'])!)}',
        if (asText(cr['lotType']) != null) asStr(cr['lotType'])!,
        if (asBool(cr['open24h'])) '24시간 운영',
        if (asBool(cr['reservableOnly'])) '앱 예약 가능',
        if (asText(cr['nameKeyword']) != null) "이름 '${asStr(cr['nameKeyword'])}'",
      ];
      final st = asMap(r['stages']);
      final where = asText(cr['locationKeyword']) ?? asText(asMap(r['center'])['label']) ?? '지도 위치';
      final kw = (cr['keywords'] is List ? cr['keywords'] as List : const []).map((e) => '$e').join(' · ');
      final lots = asList(r['lots']);
      final message = asStr(r['message']) ?? '';
      // 단계별 개수는 윗줄에 이미 있으므로, 결과가 있을 때는 그 밖의 안내만
      final extra = lots.isNotEmpty ? message.replaceFirst(RegExp(r'\s*1단계 조건 일치.*$'), '') : message;
      if (!mounted) return;
      // asList 는 객체만 남기므로 숫자 목록은 직접 읽음
      _aiOrder = (r['aiOrder'] is List ? r['aiOrder'] as List : const []).map((e) => asInt(e)).toList();
      _aiBasis = asStr(r['aiBasis']) ?? '';
      setState(() {
        _aiNoteHead = (asStr(r['engine']) ?? '').startsWith('GEMINI') ? 'Gemini 분석' : '기본 분석';
        _aiNoteBody = [
          if (kw.isNotEmpty) '키워드 $kw',
          '① 조건 ${conds.isEmpty ? '추가 조건 없음' : conds.join(', ')} (${asInt(st['keywordMatched'])}곳)'
              ' → ② $where 1km (${asInt(st['withinRadius'])}곳) → ③ ${_sortText(_sort)}',
          if (extra.isNotEmpty) extra,
        ].join('\n');
      });
      if (lots.isNotEmpty) {
        _showResults('AI 검색 결과', '${lots.length}곳 · $where 1km 안', lots, asMap(r['center']), kind: 'ai');
        // 안내 박스를 숨긴 경우: '위치를 찾지 못함' 같은 안내는 잠깐 알림으로
        if (!_showAiNote && extra.isNotEmpty) toast(context, extra);
      } else {
        _closeResults();
        if (_showAiNote) {
          setState(() => _aiNoteOpen = true); // 결과가 없다는 안내는 남김
        } else {
          toast(context, message.isEmpty ? '조건에 맞는 주차장을 찾지 못했습니다.' : message);
        }
      }
    } catch (e) {
      if (!mounted) return;
      if (_showAiNote) {
        setState(() {
          _aiNoteHead = null;
          _aiNoteBody = errorText(e);
        });
      } else {
        toast(context, errorText(e), error: true);
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _showResults(String title, String sub, List<Map<String, dynamic>> lots, Map<String, dynamic> center,
      {required String kind}) {
    setState(() {
      _resultsKind = kind;
      _hasResults = true;
      _resultsTitle = title;
      _resultsSub = sub;
      _results = lots;
      _resultsOpen = _detail == null;
    });
    _renderMarkers(lots);
    if (center.isNotEmpty) _moveTo(center);
  }

  /// 검색 결과 목록 닫기 - 지도에는 결과 마커가 남고, 이 지역 주차장은 "이 지역 검색"으로 불러옴
  void _closeResults() {
    _leaveSearchResults();
    if (_map != null) setState(() => _showArea = true);
  }

  void _leaveSearchResults() {
    setState(() {
      _resultsOpen = false;
      _aiNoteOpen = false;
      _hasResults = false;
    });
    _removeCenterMarker();
  }

  // ============================================================ 3단계 정렬 (AI 추천순 / 거리순 / 저렴한순 / 높은가격순)
  /// AI 추천순은 AI 검색 결과에만 있음 - 키워드 결과에서는 거리순으로 보여 줌
  String get _effectiveSort => _resultsKind != 'ai' && _sort == 'AI' ? 'DISTANCE' : _sort;

  String _sortName(String v) => _sorts.firstWhere((x) => x.$1 == v, orElse: () => _sorts.first).$2;

  /// AI 안내 ③ 에 쓰는 설명 ("AI 추천순 (높은가격순)")
  String _sortText(String v) {
    if (v != 'AI') return _sortName(v);
    final basis = _aiBasis.replaceFirst(RegExp(r'^.*→\s*'), '');
    return 'AI 추천순${basis.isEmpty ? '' : ' ($basis)'}';
  }

  static int _priceTier(Map<String, dynamic> l) => asBool(l['free'])
      ? 0
      : asInt(l['hourlyFee']) > 0
          ? 1
          : asInt(l['dailyFee']) > 0
              ? 2
              : 3;

  static int _priceValue(Map<String, dynamic> l) => asBool(l['free'])
      ? 0
      : asInt(l['hourlyFee']) > 0
          ? asInt(l['hourlyFee'])
          : asInt(l['dailyFee']);

  static int _distOf(Map<String, dynamic> l) => asIntOrNull(l['distanceM']) ?? 1 << 30;

  static const _descRank = {1: 0, 2: 1, 0: 2, 3: 3}; // 높은가격순: 1시간 요금 → 하루 요금만 → 무료 → 요금 정보 없음

  static int _compare(String sort, Map<String, dynamic> a, Map<String, dynamic> b) {
    int chain(List<int> xs) => xs.firstWhere((x) => x != 0, orElse: () => 0);
    switch (sort) {
      case 'PRICE_ASC':
        return chain([
          _priceTier(a).compareTo(_priceTier(b)),
          _priceValue(a).compareTo(_priceValue(b)),
          _distOf(a).compareTo(_distOf(b)),
        ]);
      case 'PRICE_DESC':
        return chain([
          _descRank[_priceTier(a)]!.compareTo(_descRank[_priceTier(b)]!),
          _priceValue(b).compareTo(_priceValue(a)),
          _distOf(a).compareTo(_distOf(b)),
        ]);
      default:
        return chain([
          _distOf(a).compareTo(_distOf(b)),
          _priceTier(a).compareTo(_priceTier(b)),
          _priceValue(a).compareTo(_priceValue(b)),
        ]);
    }
  }

  /// 지금 고른 순서로 늘어놓은 결과 (Dart 의 sort 는 안정 정렬이 아니라 원래 순번을 마지막 기준으로)
  List<Map<String, dynamic>> get _displayed {
    final sort = _effectiveSort;
    final indexed = [for (var i = 0; i < _results.length; i++) (i, _results[i])];
    if (sort == 'AI') {
      if (_aiOrder.isEmpty) return _results; // 서버가 보낸 AI 추천 순서 그대로
      final at = {for (var i = 0; i < _aiOrder.length; i++) _aiOrder[i]: i};
      indexed.sort((x, y) {
        final c = (at[asInt(x.$2['lotId'])] ?? 1 << 30).compareTo(at[asInt(y.$2['lotId'])] ?? 1 << 30);
        return c != 0 ? c : x.$1.compareTo(y.$1);
      });
    } else {
      indexed.sort((x, y) {
        final c = _compare(sort, x.$2, y.$2);
        return c != 0 ? c : x.$1.compareTo(y.$1);
      });
    }
    return [for (final e in indexed) e.$2];
  }

  void _chooseSort(String v) {
    setState(() => _sort = v);
    Store.setString('pnc.resultSort', v);
    if (_resultsKind == 'ai' && _aiNoteOpen) {
      // 안내 ③ 을 새 정렬로
      setState(() => _aiNoteBody = _aiNoteBody.replaceFirst(RegExp(r'→ ③ [^\n]*'), '→ ③ ${_sortText(v)}'));
    }
  }

  // ============================================================ 즐겨찾기
  Future<void> _loadFavorites() async {
    try {
      final list = asList(await Api.get('/favorite'));
      if (!mounted) return;
      setState(() {
        _favs = list;
        _favIds = {for (final f in list) asInt(asMap(f['lot'])['lotId'])};
      });
    } catch (_) {
      // 즐겨찾기를 못 불러와도 지도·검색은 그대로 사용 (로그인 전 등)
    }
  }

  Future<void> _toggleFavorite(int lotId) async {
    if (lotId == 0) return;
    final on = _favIds.contains(lotId);
    // 누르자마자 별 모양을 바꾸고, 실패하면 되돌림
    setState(() => on ? _favIds.remove(lotId) : _favIds.add(lotId));
    try {
      if (on) {
        await Api.delete('/favorite/$lotId');
        if (mounted) toast(context, '즐겨찾기에서 뺐습니다.');
      } else {
        await Api.post('/favorite', {'lotId': lotId});
        if (mounted) toast(context, '즐겨찾기에 저장했습니다.');
      }
      await _loadFavorites();
    } catch (e) {
      if (!mounted) return;
      setState(() => on ? _favIds.add(lotId) : _favIds.remove(lotId));
      toast(context, errorText(e), error: true);
    }
  }

  void _toggleFavPanel() {
    _qFocus.unfocus();
    setState(() {
      _favOpen = !_favOpen;
      if (_favOpen) _historyOpen = false;
    });
    if (_favOpen) _loadFavorites(); // 열 때마다 오늘 요금으로 새로 고침
  }

  /// 즐겨찾기에서 고른 주차장으로 지도를 옮기고 상세를 엶
  Future<void> _focusLot(Map<String, dynamic> l) async {
    setState(() => _favOpen = false);
    final map = _map;
    final id = asInt(l['lotId']);
    if (map != null) {
      _quietUntil = DateTime.now().add(const Duration(milliseconds: 1500));
      setState(() => _showArea = false);
      await map.updateCamera(NCameraUpdate.scrollAndZoomTo(target: NLatLng(asDouble(l['lat']), asDouble(l['lng'])), zoom: 16));
      if (!_markers.containsKey(id) && mounted) {
        final spec = PinSpec.of(l, selected: false);
        final marker = await _newMarker(l, spec);
        await map.addOverlay(marker);
      }
    }
    _openLot(id);
  }

  Widget _star(int lotId, {double size = 22}) {
    final on = _favIds.contains(lotId);
    return IconButton(
      tooltip: on ? '즐겨찾기에서 빼기' : '즐겨찾기에 저장',
      visualDensity: VisualDensity.compact,
      icon: Icon(on ? Icons.star_rounded : Icons.star_outline_rounded, size: size, color: on ? const Color(0xFFF5B301) : C.muted),
      onPressed: () => _toggleFavorite(lotId),
    );
  }

  // ============================================================ 최근 검색어 (이 휴대폰에만 저장)
  String get _historyKey {
    final p = Session.profile;
    return 'pnc.searchHistory.${p != null && p.id.isNotEmpty ? '${p.memberType.isEmpty ? 'U' : p.memberType}.${p.id}' : 'anon'}';
  }

  List<_Hist> _readHistory() {
    try {
      final raw = Store.getString(_historyKey);
      if (raw == null) return [];
      final v = jsonDecode(raw);
      if (v is! List) return [];
      return v
          .whereType<Map>()
          .map((h) => _Hist(asStr(h['q']) ?? '', asBool(h['ai']), asInt(h['at'])))
          .where((h) => h.q.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  void _writeHistory(List<_Hist> list) {
    Store.setString(_historyKey, jsonEncode(list.take(_historyMax).map((h) => h.toJson()).toList()));
  }

  void _addHistory(String q, bool ai) {
    final list = _readHistory().where((h) => !(h.q == q && h.ai == ai)).toList();
    list.insert(0, _Hist(q, ai, DateTime.now().millisecondsSinceEpoch));
    _writeHistory(list);
  }

  void _renderHistory() {
    final typed = _q.text.trim().toLowerCase();
    final items = _readHistory().where((h) => typed.isEmpty || h.q.toLowerCase().contains(typed)).toList();
    setState(() {
      _history = items;
      _historyOpen = items.isNotEmpty && _qFocus.hasFocus;
      if (_historyOpen) _favOpen = false;
    });
  }

  void _closeHistory() {
    if (_historyOpen) setState(() => _historyOpen = false);
  }

  void _chooseHistory(_Hist h) {
    _q.text = h.q;
    _setMode(h.ai);
    _runSearch(h.q);
  }

  void _deleteHistory(_Hist h) {
    _writeHistory(_readHistory().where((x) => !(x.q == h.q && x.ai == h.ai)).toList());
    _renderHistory();
  }

  // ============================================================ 주차장 상세
  Future<void> _openLot(int lotId) async {
    try {
      final d = asMap(await Api.get('/parking/$lotId'));
      if (!mounted) return;
      final fee = asMap(d['fee']);
      setState(() {
        _detail = d;
        _selectedLotId = lotId;
        _selectedDate = asText(fee['date']) ?? isoDate(DateTime.now());
        _selectedFee = fee;
        _sheetH = null; // 새 주차장은 기본 높이로
        _resultsOpen = false;
        _historyOpen = false;
        _statusText = null;
        _overtime = overtimeRuleText(d, PncConfig.cached);
      });
      _qFocus.unfocus();
      _refreshMarkerStyles();
      _loadStatus(lotId);
      PncConfig.load().then((c) {
        if (mounted && identical(_detail, d)) setState(() => _overtime = overtimeRuleText(d, c));
      }).catchError((_) {});
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _loadStatus(int lotId) async {
    try {
      final s = asMap(await Api.get('/parking/$lotId/status'));
      if (!mounted || _selectedLotId != lotId) return;
      final remain = asInt(s['remainingReservableNow']);
      var text = '지금 예약 가능 $remain면 / ${asInt(s['reservableSpaces'])}면';
      if (asStr(s['source']) == 'KOTSA_REALTIME' && s['realtimeAvailable'] != null) {
        text += ', 현장 잔여 ${asInt(s['realtimeAvailable'])}면 (실시간)';
      }
      setState(() {
        _statusText = text;
        _statusFull = remain <= 0;
      });
    } catch (_) {
      if (mounted && _selectedLotId == lotId) {
        setState(() {
          _statusText = '잔여 정보를 불러오지 못했습니다.';
          _statusFull = true;
        });
      }
    }
  }

  void _closeSheet() {
    setState(() {
      _detail = null;
      _selectedLotId = null;
      if (_hasResults) _resultsOpen = true;
    });
    _refreshMarkerStyles();
  }

  Future<void> _reserve(int lotId, String date) async {
    _qFocus.unfocus();
    await Navigator.of(context).pushNamed(Routes.reserve, arguments: ReserveArgs(lotId: lotId, date: date));
    final sel = _selectedLotId;
    if (sel != null && mounted) _loadStatus(sel);
  }

  Future<void> _openRoute(Map<String, dynamic> l) async {
    final name = (asStr(l['name']) ?? '').replaceAll(',', ' ');
    final url = Uri.parse(
        'https://map.kakao.com/link/to/${Uri.encodeComponent(name)},${asDouble(l['lat'])},${asDouble(l['lng'])}');
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok && mounted) toast(context, '길찾기를 열 수 없습니다.', error: true);
  }

  Future<void> _call(String phone) async {
    await launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^0-9+]'), '')));
  }

  // ============================================================ 화면
  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 지도 (없으면 회색 바탕)
          Positioned.fill(
            child: _mapAllowed
                ? NaverMap(
                    options: NaverMapViewOptions(
                      initialCameraPosition: NCameraPosition(target: _defaultCenter, zoom: 16),
                      scaleBarEnable: false,
                      indoorEnable: false,
                      consumeSymbolTapEvents: false,
                      rotationGesturesEnable: false,
                      tiltGesturesEnable: false,
                    ),
                    onMapReady: _onMapReady,
                    onCameraIdle: _onCameraIdle,
                    onMapTapped: (point, latLng) {
                      _qFocus.unfocus();
                      _closeHistory();
                    },
                  )
                : Container(
                    color: const Color(0xFFDFE4E8),
                    alignment: Alignment.center,
                    child: _initializing ? const CircularProgressIndicator(color: C.sign) : null,
                  ),
          ),
          // 위쪽: 검색창 + 최근 검색 + AI 안내 + 이 지역 검색
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 검색창 + 바로 오른쪽 즐겨찾기(별) 버튼
                  Row(children: [
                    Expanded(child: _searchBar()),
                    const SizedBox(width: 8),
                    _favButton(),
                  ]),
                  if (_favOpen) _favPanel() else if (_historyOpen) _historyPanel(),
                  if (_aiNoteOpen && _showAiNote && !_historyOpen && !_favOpen) _aiNote(),
                  if (_showArea && !_historyOpen && !_favOpen)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: _areaButton(),
                      ),
                    ),
                ],
              ),
            ),
          ),
          ),
          if (_fallbackTitle != null) _fallbackBox(),
          // 아래쪽: 주차장 상세 / 검색 결과
          if (_detail != null)
            Positioned(left: 0, right: 0, bottom: 0, child: _sheet(screenH * 0.68))
          else if (_resultsOpen)
            Positioned(left: 10, right: 10, bottom: 10, child: _resultsPanel(screenH * 0.46)),
        ],
      ),
    );
  }

  BoxDecoration get _floating => BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Color(0x2E172230), blurRadius: 24, offset: Offset(0, 6))],
      );

  Widget _searchBar() {
    return Container(
      height: 52,
      decoration: _floating,
      padding: const EdgeInsets.only(left: 6),
      child: Row(children: [
        // AI 자연어 검색 켜기/끄기
        GestureDetector(
          onTap: () {
            _setMode(!_aiMode);
            _qFocus.requestFocus();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: _aiMode ? C.sign : C.concrete,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text('AI 검색',
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w800, color: _aiMode ? Colors.white : C.muted)),
          ),
        ),
        Expanded(
          child: TextField(
            controller: _q,
            focusNode: _qFocus,
            textInputAction: TextInputAction.search,
            onChanged: (_) => _renderHistory(),
            onSubmitted: _runSearch,
            decoration: InputDecoration(
              hintText: _aiMode ? '예) 강남역 근처 대형차 가능한 저렴한 곳' : '지역·건물·장소 또는 주차장 이름',
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            ),
          ),
        ),
        Material(
          color: C.sign,
          borderRadius: const BorderRadius.horizontal(right: Radius.circular(14)),
          child: InkWell(
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(14)),
            // 검색 중에는 버튼에서 진행 중임을 보여 줌 (AI 분석 안내 박스를 숨겨도 알 수 있게)
            onTap: _searching ? null : () => _runSearch(_q.text),
            child: SizedBox(
              width: 54,
              height: 52,
              child: Center(
                child: _searching
                    ? const SizedBox(
                        width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : const Icon(Icons.search, color: Colors.white),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  /// 검색창 오른쪽 별: 즐겨찾기 목록 열기/닫기
  Widget _favButton() {
    final has = _favIds.isNotEmpty;
    return Container(
      width: 52,
      height: 52,
      decoration: _floating,
      child: IconButton(
        tooltip: _favOpen ? '즐겨찾기 목록 닫기' : '즐겨찾기 목록 열기',
        icon: Icon(has ? Icons.star_rounded : Icons.star_outline_rounded,
            color: has ? const Color(0xFFF5B301) : C.muted, size: 26),
        onPressed: _toggleFavPanel,
      ),
    );
  }

  /// 즐겨찾기 목록 (저장한 순서대로)
  Widget _favPanel() {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      decoration: _floating,
      constraints: const BoxConstraints(maxHeight: 360),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 4, 0),
          child: Row(children: [
            const Expanded(
              child: Text('즐겨찾기', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: C.muted)),
            ),
            if (_favs.isNotEmpty)
              Text('${_favs.length}곳 · 저장한 순서', style: const TextStyle(fontSize: 12.5, color: C.muted)),
            IconButton(
              tooltip: '즐겨찾기 목록 닫기',
              icon: const Icon(Icons.close, size: 18, color: C.muted),
              onPressed: () => setState(() => _favOpen = false),
            ),
          ]),
        ),
        if (_favs.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Text('아직 저장한 주차장이 없습니다. 검색 결과나 주차장 상세에서 별을 누르면 여기에 저장한 순서대로 모입니다.',
                style: TextStyle(fontSize: 13, color: C.muted, height: 1.45)),
          )
        else
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 6),
              children: [
                for (var i = 0; i < _favs.length; i++) _favItem(i, asMap(_favs[i]['lot'])),
              ],
            ),
          ),
      ]),
    );
  }

  Widget _favItem(int i, Map<String, dynamic> l) {
    final fee = asBool(l['free'])
        ? '무료'
        : asInt(l['hourlyFee']) > 0
            ? '1시간 ${won(l['hourlyFee'])}'
            : asInt(l['dailyFee']) > 0
                ? '종일 ${won(l['dailyFee'])}'
                : '요금 정보 없음';
    final meta = [asText(l['lotCategory']), asText(l['address'])].whereType<String>().join(' · ');
    return InkWell(
      onTap: () => _focusLot(l),
      child: Padding(
        padding: const EdgeInsets.only(left: 14),
        child: Row(children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: C.signTint, shape: BoxShape.circle),
            child: Text('${i + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: C.sign)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(asStr(l['name']) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(meta.isEmpty ? fee : '$fee · $meta', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: C.muted)),
              ]),
            ),
          ),
          _star(asInt(l['lotId'])),
        ]),
      ),
    );
  }

  Widget _historyPanel() {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      decoration: _floating,
      constraints: const BoxConstraints(maxHeight: 320),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 4, 0),
          child: Row(children: [
            const Expanded(
              child: Text('최근 검색', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: C.muted)),
            ),
            TextButton(
              onPressed: () {
                _writeHistory([]);
                _closeHistory();
              },
              child: const Text('전체 삭제', style: TextStyle(fontSize: 13)),
            ),
          ]),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 6),
            children: [
              for (final h in _history)
                InkWell(
                  onTap: () => _chooseHistory(h),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: Row(children: [
                      const Icon(Icons.history, size: 18, color: C.muted),
                      const SizedBox(width: 10),
                      Expanded(child: Text(h.q, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      if (h.ai) PncTag.sign('AI'),
                      IconButton(
                        tooltip: '${h.q} 기록 삭제',
                        icon: const Icon(Icons.close, size: 18, color: C.muted),
                        onPressed: () => _deleteHistory(h),
                      ),
                    ]),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _aiNote() {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      decoration: _floating.copyWith(color: C.signTint),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Text.rich(TextSpan(children: [
            if (_aiNoteHead != null)
              TextSpan(text: '$_aiNoteHead  ', style: const TextStyle(fontWeight: FontWeight.w900, color: C.sign)),
            TextSpan(text: _aiNoteBody),
          ]), style: const TextStyle(fontSize: 13.5, height: 1.45)),
        ),
        InkWell(
          onTap: () => setState(() => _aiNoteOpen = false),
          child: const Padding(padding: EdgeInsets.all(6), child: Icon(Icons.close, size: 18, color: C.muted)),
        ),
      ]),
    );
  }

  Widget _areaButton() {
    return Material(
      color: C.surface,
      elevation: 4,
      shadowColor: const Color(0x40172230),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: _areaLoading ? null : () => _loadArea('button'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _areaLoading
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh, size: 18, color: C.sign),
            const SizedBox(width: 6),
            const Text('이 지역 검색', style: TextStyle(color: C.sign, fontWeight: FontWeight.w800, fontSize: 15)),
          ]),
        ),
      ),
    );
  }

  Widget _fallbackBox() {
    return Positioned(
      left: 20,
      right: 20,
      top: MediaQuery.paddingOf(context).top + 120,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: _floating,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_fallbackTitle ?? '', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 6),
          Text(_fallbackText ?? '', style: const TextStyle(color: C.muted, fontSize: 13.5, height: 1.45)),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: PncButton('지도 연결 진단', small: true, kind: BtnKind.ghost,
                  onPressed: () => Navigator.of(context).pushNamed(Routes.mapCheck)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: !_mapAllowed
                  ? PncButton('다시 시도', small: true, onPressed: () {
                      PncConfig.reset();
                      _init();
                    })
                  : PncButton('닫기', small: true, kind: BtnKind.dark, onPressed: () => setState(() => _fallbackTitle = null)),
            ),
          ]),
        ]),
      ),
    );
  }

  // ------------------------------------------------------------ 검색 결과 목록
  Widget _resultsPanel(double maxH) {
    final shown = _displayed;
    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: _floating,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_resultsTitle, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                // 결과 설명 줄(개수 · 1km · AI 추천 기준)도 분석 안내와 같은 설정으로 숨김 (배포 버전은 숨김)
                if (_showAiNote && _resultsSub.isNotEmpty)
                  Text(
                      '$_resultsSub${_effectiveSort == 'AI' && _aiBasis.isNotEmpty ? ' · AI 추천 기준: $_aiBasis' : ''}',
                      style: const TextStyle(color: C.muted, fontSize: 12.5)),
              ]),
            ),
            if (_results.isNotEmpty) _sortMenu(),
            IconButton(tooltip: '검색 결과 닫기', icon: const Icon(Icons.close), onPressed: _closeResults),
          ]),
        ),
        const Divider(height: 1),
        Flexible(
          child: _results.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('이 지역에는 주차장 정보가 없습니다. 지도를 옮기거나 축소해 보세요.',
                      textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: shown.length,
                  separatorBuilder: (_, i) => const Divider(height: 1),
                  itemBuilder: (_, i) => _resultItem(shown[i]),
                ),
        ),
        const Divider(height: 1),
        InkWell(
          onTap: () => _setAutoUpdate(!_autoUpdate),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(children: [
              Checkbox(value: _autoUpdate, onChanged: (v) => _setAutoUpdate(v ?? false)),
              const Text('지도 이동 시 결과 업데이트', style: TextStyle(fontSize: 13.5)),
            ]),
          ),
        ),
      ]),
    );
  }

  /// 3단계 정렬 메뉴 (AI 추천순은 AI 검색 결과에만)
  Widget _sortMenu() {
    final cur = _effectiveSort;
    return PopupMenuButton<String>(
      tooltip: '정렬',
      initialValue: cur,
      onSelected: _chooseSort,
      itemBuilder: (_) => [
        for (final x in _sorts)
          if (x.$1 != 'AI' || _resultsKind == 'ai')
            CheckedPopupMenuItem<String>(value: x.$1, checked: x.$1 == cur, child: Text(x.$2)),
      ],
      child: Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        decoration: BoxDecoration(color: C.concrete, borderRadius: BorderRadius.circular(18)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(_sortName(cur), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
          const Icon(Icons.expand_more, size: 18),
        ]),
      ),
    );
  }

  void _setAutoUpdate(bool v) {
    setState(() => _autoUpdate = v);
    Store.setBool('pnc.autoUpdate', v);
    if (v && _showArea) _loadArea('auto');
  }

  /// 검색 결과 한 줄: 이름 / 요금·거리 / 구분·주소 / 운영 상태 / 전화 / 면수  +  오른쪽 [예약] [경로]
  Widget _resultItem(Map<String, dynamic> l) {
    final id = asInt(l['lotId']);
    final fees = <InlineSpan>[];
    if (asBool(l['free'])) {
      fees.add(const TextSpan(text: '무료', style: TextStyle(color: C.go, fontWeight: FontWeight.w800)));
    } else {
      final h = asInt(l['hourlyFee']);
      final d = asInt(l['dailyFee']);
      if (h > 0) {
        fees.add(TextSpan(children: [
          const TextSpan(text: '1시간 '),
          TextSpan(text: won(h), style: const TextStyle(fontWeight: FontWeight.w800)),
        ]));
      }
      if (d > 0) {
        if (fees.isNotEmpty) fees.add(const TextSpan(text: ' · ', style: TextStyle(color: C.muted)));
        fees.add(TextSpan(children: [
          const TextSpan(text: '종일 '),
          TextSpan(text: won(d), style: const TextStyle(fontWeight: FontWeight.w800)),
        ]));
      }
      if (fees.isEmpty) fees.add(const TextSpan(text: '요금 정보 없음', style: TextStyle(color: C.muted)));
    }
    final dist = distanceLabel(asIntOrNull(l['distanceM']));
    final meta = [asText(l['lotCategory']), asText(l['lotType']), asText(l['address'])].whereType<String>().join(' · ');
    final st = operStatus(asText(l['operInfo']), DateTime.now());
    final tags = <String>[
      if (asInt(l['totalSpaces']) > 0) '총 ${asInt(l['totalSpaces'])}면',
      '앱 예약 ${asInt(l['reservableSpaces'])}면',
      asBool(l['suvAllowed']) ? '대형차 가능' : '대형차 불가',
    ];
    final phone = asText(l['phone']);
    const small = TextStyle(fontSize: 12.5, color: C.muted, height: 1.4);

    Widget act(IconData icon, String label, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 38,
                height: 38,
                decoration: const BoxDecoration(color: C.signTint, shape: BoxShape.circle),
                child: Icon(icon, size: 20, color: C.sign),
              ),
              const SizedBox(height: 3),
              Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.sign)),
            ]),
          ),
        );

    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: InkWell(
          onTap: () => _openLot(id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(asStr(l['name']) ?? '', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              const SizedBox(height: 3),
              Text.rich(TextSpan(children: [
                ...fees,
                if (dist.isNotEmpty) TextSpan(text: '   $dist', style: const TextStyle(color: C.muted)),
              ]), style: const TextStyle(fontSize: 14)),
              if (meta.isNotEmpty) Text(meta, style: small),
              if (st != null)
                Text.rich(TextSpan(children: [
                  TextSpan(
                      text: st.head,
                      style: TextStyle(fontWeight: FontWeight.w800, color: st.open ? C.go : C.signal)),
                  if (st.tail.isNotEmpty) TextSpan(text: ' · ${st.tail}'),
                ]), style: const TextStyle(fontSize: 12.5)),
              if (phone != null)
                GestureDetector(
                  onTap: () => _call(phone),
                  child: Text(phone, style: const TextStyle(fontSize: 12.5, color: C.sign)),
                ),
              // 면수 줄 오른쪽 끝: 즐겨찾기 별
              Row(children: [
                Expanded(child: Text(tags.join(' · '), style: small)),
                SizedBox(height: 30, child: _star(id, size: 22)),
              ]),
            ]),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8, right: 6),
        child: Column(children: [
          act(Icons.confirmation_number_outlined, '예약', () => _reserve(id, isoDate(DateTime.now()))),
          act(Icons.directions, '경로', () => _openRoute(l)),
        ]),
      ),
    ]);
  }

  // ------------------------------------------------------------ 주차장 상세 (아래에서 올라오는 화면)
  /// 가장 작게: 손잡이 + 이름 + 주소 정도
  static const double _sheetMinH = 150;

  /// 가장 크게: 검색창 바로 아래까지
  double _sheetMaxH(double screenH) => screenH - MediaQuery.paddingOf(context).top - 76;

  /// 손을 뗐을 때 멈출 높이: 작게 / 중간 / 크게 중 가까운 곳. 빠르게 튕기면 그 방향으로 한 칸
  double _snapSheet(double h, double velocityY, double screenH) {
    final stops = [_sheetMinH, screenH * 0.5, _sheetMaxH(screenH)]..sort();
    if (velocityY < -700) return stops.firstWhere((x) => x > h + 1, orElse: () => stops.last);
    if (velocityY > 700) return stops.lastWhere((x) => x < h - 1, orElse: () => stops.first);
    return stops.reduce((a, b) => (a - h).abs() <= (b - h).abs() ? a : b);
  }

  Widget _sheet(double maxH) {
    final d = _detail!;
    final free = asBool(d['free']);
    final f = _selectedFee ?? asMap(d['fee']);
    final feeDate = asStr(f['date']) ?? _selectedDate;
    final today = isoDate(DateTime.now());
    final daily = asInt(f['dailyFee']);
    final badges = <Widget>[
      if (asText(d['lotCategory']) != null) PncTag.sign(asStr(d['lotCategory'])!),
      if (asText(d['lotType']) != null) PncTag(asStr(d['lotType'])!),
      PncTag('총 ${asInt(d['totalSpaces'])}면, 앱 예약 ${asInt(d['reservableSpaces'])}면'),
      asBool(d['suvAllowed']) ? PncTag.ok('대형차 가능') : PncTag.warn('대형차 불가'),
      if (asBool(d['realtimeLinked'])) PncTag.ok('실시간 잔여면'),
    ];

    Widget feeBox(String label, String value) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: C.concrete, borderRadius: BorderRadius.circular(10)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: C.muted, fontSize: 12.5)),
              const SizedBox(height: 2),
              Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
            ]),
          ),
        );

    final screenH = MediaQuery.sizeOf(context).height;
    final minH = _sheetMinH;
    final maxSheetH = _sheetMaxH(screenH);
    // 손잡이·제목 줄: 위로 끌면 커지고 아래로 끌면 작아짐 (별·닫기 버튼은 그대로 누를 수 있음)
    final header = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) {
        final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
        setState(() {
          _sheetDragging = true;
          _sheetH ??= box?.size.height ?? maxH;
        });
      },
      onVerticalDragUpdate: (e) => setState(() {
        _sheetH = ((_sheetH ?? maxH) - e.delta.dy).clamp(minH, maxSheetH);
      }),
      onVerticalDragEnd: (e) => setState(() {
        _sheetDragging = false;
        _sheetH = _snapSheet(_sheetH ?? maxH, e.velocity.pixelsPerSecond.dy, screenH);
      }),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            label: '상세 화면 크기 조절 손잡이 (위아래로 끌기)',
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 40),
                color: Colors.transparent,
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(color: C.line, borderRadius: BorderRadius.circular(3)),
                ),
              ),
            ),
          ),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(asStr(d['name']) ?? '', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
              ),
            ),
            _star(asInt(d['lotId']), size: 26),
            IconButton(tooltip: '상세 닫기', icon: const Icon(Icons.close), onPressed: _closeSheet),
          ]),
        ]),
      ),
    );

    return AnimatedContainer(
      key: _sheetKey,
      duration: _sheetDragging ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      height: _sheetH,
      constraints: BoxConstraints(maxHeight: _sheetH ?? maxH),
      decoration: const BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        boxShadow: [BoxShadow(color: Color(0x2E172230), blurRadius: 24, offset: Offset(0, -4))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (asText(d['address']) != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(asStr(d['address'])!, style: const TextStyle(color: C.muted, fontSize: 13.5)),
            ),
          Wrap(spacing: 6, runSpacing: 6, children: badges),
          const SizedBox(height: 10),
          if (_statusText != null)
            Row(children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(color: _statusFull ? C.signal : C.go, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Expanded(child: Text(_statusText!, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
            ]),
          const SizedBox(height: 10),
          Text('${feeDate == today ? '오늘' : dateLabel(feeDate)} 기준 요금',
              style: const TextStyle(color: C.muted, fontSize: 12.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Row(children: [
            feeBox('1시간 주차요금', free ? '무료' : won(f['hourlyFee'])),
            const SizedBox(width: 8),
            feeBox('종일 주차요금', free ? '무료' : (daily > 0 ? won(daily) : '종일권 없음')),
          ]),
          if (_overtime.isNotEmpty) Hint(_overtime),
          const SizedBox(height: 14),
          PncButton('예약하기', expand: true, onPressed: () => _reserve(asInt(d['lotId']), _selectedDate)),
        ]),
          ),
        ),
      ]),
    );
  }
}

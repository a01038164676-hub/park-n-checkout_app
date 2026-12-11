import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_naver_map/flutter_naver_map.dart';

import '../core/api.dart';
import '../core/json.dart';
import '../map/naver_map_service.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// 지도 연결 진단 (웹 map-check.html 의 앱 버전):
/// 앱 설정 읽기 → 지도 설정 → Client ID → 실제로 작은 지도를 띄워 네이버 인증 결과 확인
class MapCheckScreen extends StatefulWidget {
  const MapCheckScreen({super.key});

  @override
  State<MapCheckScreen> createState() => _MapCheckScreenState();
}

class _Row {
  const _Row(this.state, this.title, this.text);

  final String state;
  final String title;
  final String text;
}

class _MapCheckScreenState extends State<MapCheckScreen> {
  final List<_Row> _rows = [];
  String _advice = '확인 중…';
  bool _running = false;
  bool _probe = false;
  int _probeRun = 0;
  Completer<bool>? _ready;

  @override
  void initState() {
    super.initState();
    _run();
  }

  void _add(String state, String title, String text) => setState(() => _rows.add(_Row(state, title, text)));

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _rows.clear();
      _advice = '확인 중…';
      _probe = false;
    });
    final advice = <String>[];
    try {
      // 1. 앱 설정
      Map<String, dynamic> cfg;
      try {
        PncConfig.reset();
        cfg = await PncConfig.load();
        _add('ok', '앱 설정', 'assets/config 의 설정을 읽었습니다.');
      } catch (e) {
        _add('bad', '앱 설정', errorText(e));
        advice.add('앱을 완전히 끄고 다시 실행해 보세요.');
        return;
      }

      // 2. 지도 종류
      final provider = (asStr(cfg['mapProvider']) ?? 'naver').toLowerCase();
      if (provider == 'google') {
        _add('warn', '지도 설정',
            '설정(pnc.map.provider)은 Google 지도지만, 이 앱은 네이버 지도만 씁니다. 네이버 Client ID 가 있으면 그대로 동작합니다.');
      } else {
        _add('ok', '지도 설정', '네이버 지도 (pnc.map.provider: $provider)');
      }

      // 3. Client ID
      final clientId = asText(cfg['naverMapClientId']);
      if (clientId == null) {
        _add('bad', '네이버 지도 Client ID', '비어 있습니다. assets/config/pnc-secret.yml 의 pnc.naver.client-id 에 넣고 앱을 다시 실행(▶)하세요.');
        advice.add('Client ID 를 넣어야 지도가 나옵니다. 검색창으로는 계속 주차장을 찾을 수 있습니다.');
        return;
      }
      final masked = clientId.length <= 4 ? clientId : '${clientId.substring(0, 4)}${'*' * (clientId.length - 4)}';
      _add('ok', '네이버 지도 Client ID', '$masked (pnc-secret.yml)');

      // 4. 실제로 지도를 띄워 인증 확인
      _add('wait', '네이버 지도 인증', '작은 지도를 띄워 네이버 서버 인증 결과를 기다리는 중입니다 (최대 8초)…');
      try {
        await NaverMapService.ensureInit(clientId, force: true);
      } catch (e) {
        _rows.removeLast();
        _add('bad', '네이버 지도 인증', '지도 SDK 를 초기화하지 못했습니다: $e');
        return;
      }
      _ready = Completer<bool>();
      setState(() {
        _probe = true;
        _probeRun++;
      });
      final created = await _ready!.future.timeout(const Duration(seconds: 8), onTimeout: () => false);
      // 인증 실패 알림은 지도가 만들어진 뒤 조금 늦게 오므로 잠시 더 기다림
      await Future<void>.delayed(const Duration(seconds: 3));
      final fail = NaverMapService.authFailure.value;
      if (!mounted) return;
      setState(() => _rows.removeLast());
      if (fail != null) {
        _add('bad', '네이버 지도 인증', NaverMapService.describe(fail));
        advice.add('NCP 콘솔에서 Android 앱 패키지 이름 com.pnc.parkncheckout 을 등록하고 Dynamic Map 을 선택한 뒤, 몇 분 후 다시 확인하세요.');
      } else if (!created) {
        _add('warn', '네이버 지도 인증', '지도 화면이 만들어지지 않았습니다. 앱을 다시 실행해 보세요.');
      } else {
        _add('ok', '네이버 지도 인증', '인증을 통과했습니다. 아래 작은 지도가 보이면 정상입니다.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _advice = advice.isEmpty ? '지도 연결에 문제가 없습니다. 메인 화면 지도가 비어 보이면 지도를 조금 움직이거나 [이 지역 검색]을 눌러 보세요.' : advice.join(' ');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: pncAppBar(context, '지도 연결 진단'),
      body: ScreenBody(
        lead: '메인 화면 지도가 비어 보일 때 어디서 막혔는지 순서대로 확인합니다.',
        children: [
          for (final r in _rows) CheckRow(state: r.state, title: r.title, text: r.text),
          if (_probe)
            Container(
              height: 180,
              margin: const EdgeInsets.only(bottom: 14),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
              child: NaverMap(
                key: ValueKey(_probeRun),
                options: const NaverMapViewOptions(
                  initialCameraPosition: NCameraPosition(target: NLatLng(37.4979, 127.0276), zoom: 15),
                  scaleBarEnable: false,
                ),
                onMapReady: (_) {
                  final c = _ready;
                  if (c != null && !c.isCompleted) c.complete(true);
                },
              ),
            ),
          PncCard(title: '결론', children: [
            Text(_advice, style: const TextStyle(color: C.muted, height: 1.5)),
          ]),
          PncButton('다시 확인', kind: BtnKind.ghost, expand: true, busy: _running, onPressed: _run),
          const SizedBox(height: 16),
          const Hint(
            '네이버 지도 앱 등록 방법: NCP 콘솔 > Services > Application Services > Maps > Application 등록 → '
            'API 에서 Dynamic Map 선택 → 서비스 환경 등록의 Android 앱 패키지 이름에 com.pnc.parkncheckout 입력 → '
            '인증 정보의 Client ID 를 assets/config/pnc-secret.yml 의 pnc.naver.client-id 에 넣기.',
          ),
        ],
      ),
    );
  }
}

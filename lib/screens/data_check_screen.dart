import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/json.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// 공공데이터 연결 확인 (웹 data-check.html):
/// 키 → API 응답 → DB 적재 → 마지막 동기화 → (선택) 실시간 잔여면 API, [공공데이터 다시 받기]
class DataCheckScreen extends StatefulWidget {
  const DataCheckScreen({super.key});

  @override
  State<DataCheckScreen> createState() => _DataCheckScreenState();
}

class _DataCheckScreenState extends State<DataCheckScreen> {
  List<CheckRow> _rows = const [
    CheckRow(state: 'wait', title: '확인 중', text: '공공데이터포털에 1건만 요청해 보는 중입니다 (최대 1분).'),
  ];
  String _advice = '확인 중…';
  bool _running = false;
  Map<String, dynamic>? _progress;
  FieldNote? _syncNote;
  bool _syncing = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  String _n(dynamic v) => comma(asInt(v));

  String _when(dynamic v) {
    final s = asText(v);
    if (s == null) return '-';
    final d = DateTime.tryParse(s);
    if (d == null) return s;
    return '${d.month}/${d.day} ${pad2(d.hour)}:${pad2(d.minute)}';
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _rows = const [CheckRow(state: 'wait', title: '확인 중', text: '공공데이터포털에 1건만 요청해 보는 중입니다 (최대 1분).')];
      _advice = '확인 중…';
    });
    try {
      final s = asMap(await Api.get('/parking/data-status?check=true'));
      if (mounted) _render(s);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _rows = [CheckRow(state: 'bad', title: '앱 데이터', text: '${errorText(e)} — 앱을 완전히 끄고 다시 실행해 보세요.')];
        _advice = '앱 안 데이터(DB)를 읽지 못했습니다.';
      });
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  void _render(Map<String, dynamic> s) {
    final rows = <CheckRow>[];
    final advice = <String>[];
    final apiCheck = asMap(s['apiCheck']);
    final std = apiCheck['standard'] == null ? null : asMap(apiCheck['standard']);
    final kotsa = apiCheck['kotsa'] == null ? null : asMap(apiCheck['kotsa']);
    final db = asMap(s['db']);
    final last = s['lastSync'] == null ? null : asMap(s['lastSync']);
    final done = s['lastCompletedSync'] == null ? null : asMap(s['lastCompletedSync']);
    final progress = asMap(s['progress']);
    final running = asBool(progress['running']);
    final keyOk = asBool(s['keyConfigured']);

    // 1. 키
    rows.add(keyOk
        ? const CheckRow(state: 'ok', title: '서비스 키', text: 'assets/config/pnc-secret.yml 에 공공데이터 서비스 키가 들어 있습니다.')
        : const CheckRow(
            state: 'bad',
            title: '서비스 키',
            text: '비어 있습니다. assets/config/pnc-secret.yml 의 pnc.public-data.service-key 에 공공데이터포털 일반 인증키를 넣고 앱을 다시 실행(▶)하세요.'));
    if (!keyOk) advice.add('서비스 키를 넣고 앱을 다시 실행(▶)하세요.');

    // 2. 표준데이터 API
    if (std != null) {
      final ok = asBool(std['ok']);
      rows.add(CheckRow(
        state: ok ? 'ok' : 'bad',
        title: '전국주차장정보표준데이터 API',
        text: ok ? '정상 응답 (전체 ${_n(std['totalCount'])}건, ${_n(std['elapsedMs'])}ms)' : asStr(std['message']) ?? '-',
      ));
      if (!ok && keyOk) advice.add('API 호출이 실패했습니다: 위 오류 내용을 확인하세요. 인터넷·방화벽·키 승인 상태 문제일 수 있습니다.');
    }

    // 3. DB 적재
    final apiTotal = std != null && asBool(std['ok']) ? asInt(std['totalCount']) : (done != null ? asInt(done['totalCount']) : 0);
    final pub = asInt(db['publicData']);
    var dbText = '공공데이터 주차장 ${_n(pub)}건 (전체 ${_n(db['total'])}건)';
    if (apiTotal > 0) dbText += ' — API 전체 ${_n(apiTotal)}건 중 위치(위경도)가 없는 건은 지도에 못 올려 제외됩니다.';
    final dbOk = pub > 0 && (apiTotal == 0 || pub >= apiTotal * 0.5);
    rows.add(CheckRow(state: pub == 0 ? 'bad' : (dbOk ? 'ok' : 'warn'), title: 'DB 에 들어간 주차장', text: dbText));

    // 4. 마지막 동기화
    if (last != null) {
      var t = '시작 ${_when(last['startedAt'])}${asText(last['finishedAt']) != null ? ', 끝 ${_when(last['finishedAt'])}' : ' (진행 중이거나 중단됨)'}'
          ' · 받은 ${_n(last['fetched'])}건 / 새로 저장 ${_n(last['inserted'])} / 갱신 ${_n(last['updated'])} / 위치 없어 제외 ${_n(last['skipped'])}';
      if (asInt(last['failedPages']) > 0) t += ' · 실패한 페이지 ${asInt(last['failedPages'])}개';
      if (asText(last['error']) != null) t += '\n${asStr(last['error'])}';
      final completed = asBool(last['completed']);
      rows.add(CheckRow(
        state: completed ? 'ok' : 'bad',
        title: completed ? '마지막 동기화: 끝까지 완료' : '마지막 동기화: 끝까지 받지 못함',
        text: t,
      ));
      if (!completed && !running) {
        advice.add('마지막 동기화가 중간에 끊겼습니다. 아래 [공공데이터 다시 받기]를 누르면 이어서 받습니다(이미 있는 건은 갱신).');
      }
    } else {
      rows.add(CheckRow(
        state: running ? 'wait' : 'warn',
        title: '동기화 기록',
        text: '아직 기록이 없습니다. 앱 시작 시 자동으로 받거나 아래 [공공데이터 다시 받기]로 받을 수 있습니다.',
      ));
      if (pub == 0 && keyOk && !running) advice.add('아직 공공데이터를 받지 않았습니다. [공공데이터 다시 받기]를 누르세요.');
    }

    // 5. 실시간 잔여면 (선택)
    if (kotsa != null) {
      final ok = asBool(kotsa['ok']);
      rows.add(CheckRow(
        state: ok ? 'ok' : 'warn',
        title: '실시간 잔여면 API (선택)',
        text: ok
            ? '한국교통안전공단 API 정상 응답 — 연결된 주차장은 현장 잔여면이 표시됩니다.'
            : '${asStr(kotsa['message']) ?? ''}\n없어도 주차장 검색·예약은 정상 동작하며, 잔여면은 앱 예약 현황으로 표시됩니다.',
      ));
    }

    if (advice.isEmpty) {
      advice.add(pub > 0
          ? '공공데이터가 정상적으로 연결되어 있습니다. 메인 지도에서 원하는 지역으로 이동한 뒤 [이 지역 검색]을 누르면 주변 주차장이 나옵니다.'
          : '확인이 끝났습니다.');
    }
    setState(() {
      _rows = rows;
      _advice = advice.join(' ');
    });
    _showProgress(running ? progress : null);
  }

  void _showProgress(Map<String, dynamic>? p) {
    _poll?.cancel();
    setState(() => _progress = p);
    if (p != null) _poll = Timer(const Duration(seconds: 3), _pollNow);
  }

  Future<void> _pollNow() async {
    try {
      final s = asMap(await Api.get('/parking/data-status'));
      if (!mounted) return;
      final p = asMap(s['progress']);
      if (asBool(p['running'])) {
        _showProgress(p);
        return;
      }
      _showProgress(null);
      setState(() => _syncNote = FieldNote.good('받기가 끝났습니다. 결과를 다시 확인합니다.'));
      _run();
    } catch (_) {
      if (mounted) _poll = Timer(const Duration(seconds: 5), _pollNow);
    }
  }

  Future<void> _startSync() async {
    if (!Session.isLoggedIn) {
      setState(() => _syncNote = FieldNote.err('다시 받기는 로그인한 뒤에 할 수 있습니다.'));
      return;
    }
    setState(() => _syncing = true);
    try {
      final r = asMap(await Api.post('/admin/sync/parking/start'));
      final started = asBool(r['started']);
      setState(() => _syncNote = FieldNote(
          '${asStr(r['message']) ?? ''} 1~5분 걸립니다. 이 화면을 닫아도 앱이 켜져 있는 동안 계속 받습니다.',
          ok: started));
      _poll?.cancel();
      _poll = Timer(const Duration(milliseconds: 1500), _pollNow);
    } catch (e) {
      if (!mounted) return;
      setState(() => _syncNote = FieldNote.err(errorText(e)));
      toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _progress;
    final total = p == null ? 0 : asInt(p['totalCount']);
    final fetched = p == null ? 0 : asInt(p['fetched']);
    final pct = total > 0 ? (fetched * 100 / total).clamp(0, 100).round() : 3;
    return Scaffold(
      appBar: pncAppBar(context, '공공데이터 연결 확인'),
      body: ScreenBody(
        lead: '주차장 정보(전국주차장정보표준데이터)가 실제로 받아지고 DB 에 들어갔는지 순서대로 확인합니다.',
        children: [
          ..._rows,
          if (p != null)
            PncCard(title: '받는 중', children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: pct / 100, minHeight: 8, color: C.sign, backgroundColor: C.concrete),
              ),
              Hint('${asInt(p['page'])}페이지 받는 중 · ${_n(fetched)} / ${total > 0 ? _n(total) : '?'}건 ($pct%)'),
            ]),
          PncCard(title: '결론', children: [
            Text(_advice, style: const TextStyle(color: C.muted, height: 1.5)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: PncButton('공공데이터 다시 받기', busy: _syncing, onPressed: p != null ? null : _startSync),
              ),
              const SizedBox(width: 8),
              Expanded(child: PncButton('다시 확인', kind: BtnKind.ghost, busy: _running, onPressed: _run)),
            ]),
            NoteText(_syncNote),
          ]),
        ],
      ),
    );
  }
}

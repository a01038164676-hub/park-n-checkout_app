import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart';
import '../core/json.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// 카드 등록 결과
enum CardResult {
  /// 카드가 등록됨
  registered,

  /// 결과 화면(실패)을 이미 보여줌
  failed,

  /// 창을 열지 못했거나 사용자가 닫음
  notOpened,
}

/// 토스페이먼츠 결제창으로 카드(빌링키) 등록 → 결과 화면 (웹의 registerCard + billing-success/fail.html).
///
/// 1) /payment/card/prepare 에서 clientKey·customerKey 를 받고
/// 2) WebView 에서 토스 결제창(SDK)을 띄움
/// 3) 토스가 successUrl/failUrl 로 보내려는 순간 앱이 가로채서 authKey 를 꺼냄
/// 4) /payment/card 로 카드 저장 (토스 빌링키 발급은 앱 안 백엔드가 테스트 시크릿 키로 호출)
Future<CardResult> registerCard(BuildContext context, {bool afterSignup = false}) async {
  Map<String, dynamic> prep;
  try {
    prep = asMap(await Api.get('/payment/card/prepare'));
  } catch (e) {
    if (context.mounted) await showMessage(context, '카드 등록 창을 열지 못했습니다: ${errorText(e)}');
    return CardResult.notOpened;
  }
  if (!context.mounted) return CardResult.notOpened;
  if (asText(prep['clientKey']) == null) {
    await showMessage(context, '토스페이먼츠 클라이언트 키가 설정되지 않았습니다. (assets/config/pnc-secret.yml 의 pnc.toss.client-key)');
    return CardResult.notOpened;
  }

  final toss = await Navigator.of(context).push<TossResult>(
    MaterialPageRoute(builder: (_) => TossBillingPage(prep: prep)),
  );
  if (!context.mounted || toss == null) return CardResult.notOpened;

  if (toss.kind == TossResultKind.error) {
    if (toss.code != 'USER_CANCEL' && toss.code != 'PAY_PROCESS_CANCELED') {
      await showMessage(context, '카드 등록 창을 열지 못했습니다: ${toss.message ?? '알 수 없는 오류'}');
    }
    return CardResult.notOpened;
  }

  final ok = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => BillingResultScreen(result: toss, afterSignup: afterSignup)),
  );
  return ok == true ? CardResult.registered : CardResult.failed;
}

enum TossResultKind { success, fail, error }

class TossResult {
  const TossResult(this.kind, {this.authKey, this.customerKey, this.code, this.message});

  final TossResultKind kind;
  final String? authKey;
  final String? customerKey;
  final String? code;
  final String? message;
}

// =====================================================================================
// 토스 결제창 (WebView)
// =====================================================================================
class TossBillingPage extends StatefulWidget {
  const TossBillingPage({super.key, required this.prep});

  final Map<String, dynamic> prep;

  @override
  State<TossBillingPage> createState() => _TossBillingPageState();
}

class _TossBillingPageState extends State<TossBillingPage> {
  static const _intentChannel = MethodChannel('pnc/intent');

  late final WebViewController _web;
  bool _loading = true;
  bool _done = false;

  /// 토스가 돌려보낼 주소 (assets/config/application.yml 의 pnc.base-url). 실제로 열리지는 않고 앱이 가로챔
  static const _origin = 'https://pnc.app';

  String get _successUrl => asText(widget.prep['successUrl']) ?? '$_origin/billing-success.html';
  String get _failUrl => asText(widget.prep['failUrl']) ?? '$_origin/billing-fail.html';

  String get _baseUrl {
    final u = Uri.tryParse(_successUrl);
    return u == null || !u.hasScheme ? '$_origin/' : '${u.scheme}://${u.authority}/';
  }

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..addJavaScriptChannel('PNC', onMessageReceived: _onScriptMessage)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: _onNavigation,
        onPageFinished: (_) {
          if (mounted) setState(() => _loading = false);
        },
      ))
      // 토스 SDK 를 띄울 작은 페이지 (https 출처에서 실행)
      ..loadHtmlString(_html(), baseUrl: _baseUrl);
  }

  String _html() {
    final cfg = <String, dynamic>{
      'clientKey': asStr(widget.prep['clientKey']),
      'customerKey': asStr(widget.prep['customerKey']),
      'customerName': asText(widget.prep['customerName']) ?? 'PNC 고객',
      'customerEmail': asText(widget.prep['customerEmail']),
      'successUrl': _successUrl,
      'failUrl': _failUrl,
    };
    // 스크립트 안에 넣으므로 '<' 를 이스케이프 (</script> 로 끊기지 않게)
    final json = jsonEncode(cfg).replaceAll('<', r'<');
    return '''<!doctype html>
<html lang="ko"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  body{margin:0;font-family:sans-serif;color:#5f6a74;display:flex;align-items:center;justify-content:center;
       min-height:100vh;text-align:center;padding:24px;box-sizing:border-box}
</style></head>
<body><p id="msg">토스페이먼츠 카드 등록 창을 여는 중…</p>
<script>
  function report(code, message) {
    try { PNC.postMessage(JSON.stringify({ type: "error", code: code || "", message: message || "" })); } catch (e) {}
  }
</script>
<script src="https://js.tosspayments.com/v2/standard"
        onerror="report('SCRIPT_LOAD', '토스페이먼츠 스크립트를 받지 못했습니다. 에뮬레이터(휴대폰)의 인터넷 연결을 확인하세요.')"></script>
<script>
  (async function () {
    var cfg = $json;
    if (typeof TossPayments !== "function") return;
    try {
      var payment = TossPayments(cfg.clientKey).payment({ customerKey: cfg.customerKey });
      var req = { method: "CARD", successUrl: cfg.successUrl, failUrl: cfg.failUrl, customerName: cfg.customerName };
      if (cfg.customerEmail) req.customerEmail = cfg.customerEmail;
      await payment.requestBillingAuth(req);
    } catch (e) {
      report(e && e.code, (e && e.message) || String(e));
    }
  })();
</script>
</body></html>''';
  }

  void _finish(TossResult? r) {
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context).pop(r);
  }

  NavigationDecision _onNavigation(NavigationRequest req) {
    final url = req.url;
    if (url.startsWith(_successUrl) || url.startsWith(_failUrl)) {
      final q = Uri.tryParse(url)?.queryParameters ?? const <String, String>{};
      if (url.startsWith(_successUrl)) {
        _finish(TossResult(TossResultKind.success, authKey: q['authKey'], customerKey: q['customerKey']));
      } else {
        _finish(TossResult(TossResultKind.fail, code: q['code'], message: q['message']));
      }
      return NavigationDecision.prevent;
    }
    final scheme = Uri.tryParse(url)?.scheme.toLowerCase() ?? '';
    if (const {'http', 'https', 'about', 'data', 'blob', 'javascript'}.contains(scheme)) {
      return NavigationDecision.navigate;
    }
    // intent://, ispmobile:// 등 카드사 앱 → Android 쪽(MainActivity)에서 엶
    _openExternal(url);
    return NavigationDecision.prevent;
  }

  Future<void> _openExternal(String url) async {
    try {
      final r = await _intentChannel.invokeMethod<String>('open', {'url': url});
      if (r != null && r.startsWith('http')) {
        await _web.loadRequest(Uri.parse(r));
      } else if (r != 'opened' && mounted) {
        toast(context, '카드사 앱을 열 수 없습니다. 앱이 설치되어 있는지 확인하세요.', error: true);
      }
    } catch (_) {
      if (mounted) toast(context, '카드사 앱을 열 수 없습니다.', error: true);
    }
  }

  void _onScriptMessage(JavaScriptMessage m) {
    try {
      final d = asMap(jsonDecode(m.message));
      _finish(TossResult(TossResultKind.error, code: asStr(d['code']), message: asStr(d['message'])));
    } catch (_) {
      _finish(const TossResult(TossResultKind.error, message: '카드 등록 창에서 오류가 발생했습니다.'));
    }
  }

  Future<void> _back() async {
    if (await _web.canGoBack()) {
      await _web.goBack();
    } else {
      _finish(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: pncAppBar(
          context,
          '카드 등록',
          showBack: false,
          actions: [
            IconButton(tooltip: '닫기', icon: const Icon(Icons.close), onPressed: () => _finish(null)),
          ],
        ),
        body: Stack(
          children: [
            WebViewWidget(controller: _web),
            if (_loading) const LinearProgressIndicator(minHeight: 2, color: C.sign),
          ],
        ),
      ),
    );
  }
}

// =====================================================================================
// 카드 등록 결과 (웹의 billing-success.html / billing-fail.html)
// =====================================================================================
class BillingResultScreen extends StatefulWidget {
  const BillingResultScreen({super.key, required this.result, this.afterSignup = false});

  final TossResult result;

  /// 회원가입 직후 카드 등록이면 끝나고 로그인 화면으로
  final bool afterSignup;

  @override
  State<BillingResultScreen> createState() => _BillingResultScreenState();
}

class _BillingResultScreenState extends State<BillingResultScreen> {
  bool _busy = true;
  bool _ok = false;
  String _title = '카드를 등록하는 중…';
  String _msg = '잠시만 기다려 주세요.';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final r = widget.result;
    final signupTail = widget.afterSignup ? ' 카드는 로그인 후 설정 > 결제수단 관리에서 다시 등록할 수 있습니다.' : '';
    if (r.kind != TossResultKind.success) {
      final m = r.message;
      _done(false, '카드를 등록하지 못했습니다',
          (m != null && m.isNotEmpty ? '$m${r.code != null ? ' (${r.code})' : ''}' : '결제창에서 등록을 취소했거나 오류가 발생했습니다.') +
              signupTail);
      return;
    }
    if ((r.authKey ?? '').isEmpty || (r.customerKey ?? '').isEmpty) {
      _done(false, '카드 등록 정보가 없습니다', '결제창에서 다시 등록해 주세요.');
      return;
    }
    if (!Session.isLoggedIn) {
      _done(false, '로그인이 필요합니다', '로그인한 뒤 설정 > 결제수단 관리에서 카드를 다시 등록해 주세요.');
      return;
    }
    try {
      final c = asMap(await Api.post('/payment/card', {'authKey': r.authKey, 'customerKey': r.customerKey}));
      final name = '${asText(c['cardCompany']) ?? '카드'} ${asText(c['cardNumber']) ?? ''}'.trim();
      _done(
        true,
        '카드가 등록되었습니다',
        widget.afterSignup
            ? '$name 카드로 예약 결제와 출차 정산을 할 수 있습니다. 이제 로그인해 주세요.'
            : '$name 카드로 결제와 출차 정산을 할 수 있습니다.',
      );
    } catch (e) {
      _done(false, '카드를 등록하지 못했습니다', errorText(e) + signupTail);
    }
  }

  void _done(bool ok, String title, String msg) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = ok;
      _title = title;
      _msg = msg;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: pncAppBar(context, '카드 등록', showBack: false),
        body: ScreenBody(children: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 40, bottom: 12),
              child: Center(child: CircularProgressIndicator(color: C.sign)),
            ),
          ResultBox(ok: _busy || _ok, title: _title, reason: _msg),
        ]),
        bottomNavigationBar: _busy
            ? null
            : FootBar(children: [
                PncButton(
                  widget.afterSignup ? '로그인화면' : '계속하기',
                  onPressed: () => Navigator.of(context).pop(_ok),
                ),
              ]),
      ),
    );
  }
}

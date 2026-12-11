package com.pnc.parkncheckout

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.URISyntaxException

/**
 * Park N Checkout 앱 시작 화면 (Flutter).
 *
 * 앱 화면은 전부 Flutter(lib/) 이고, 여기서는 한 가지만 Android 쪽에서 처리합니다:
 * 토스 카드 등록 창(WebView)이 카드사 앱을 열려고 할 때 쓰는 intent:// · 카드사 전용 주소(ispmobile:// 등).
 * WebView 는 이런 주소를 직접 열지 못하므로 Flutter 가 채널 "pnc/intent" 로 넘겨주면 여기서 엽니다.
 */
class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pnc/intent")
            .setMethodCallHandler { call, result ->
                if (call.method == "open") {
                    result.success(openExternal(call.argument<String>("url") ?: ""))
                } else {
                    result.notImplemented()
                }
            }
    }

    /**
     * 외부 앱으로 연다.
     * @return "opened" = 열림, "http..." = 앱이 없어 대신 열 웹 주소(browser_fallback_url), "" = 열지 못함
     */
    private fun openExternal(url: String): String {
        if (url.isBlank()) return ""
        val intent: Intent = try {
            if (url.startsWith("intent:")) {
                Intent.parseUri(url, Intent.URI_INTENT_SCHEME).apply {
                    // 웹 페이지가 앱 내부 화면(컴포넌트)을 직접 지정하지 못하게 막음
                    addCategory(Intent.CATEGORY_BROWSABLE)
                    component = null
                    selector = null
                }
            } else {
                Intent(Intent.ACTION_VIEW, Uri.parse(url))
            }
        } catch (e: URISyntaxException) {
            return ""
        }
        return try {
            startActivity(intent)
            "opened"
        } catch (notInstalled: ActivityNotFoundException) {
            val fallback = intent.getStringExtra("browser_fallback_url")
            when {
                fallback != null && fallback.startsWith("http") -> fallback
                intent.`package` != null -> {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=" + intent.`package`)))
                        "opened"
                    } catch (e: ActivityNotFoundException) {
                        "" // Play 스토어도 없는 기기 (에뮬레이터 등)
                    }
                }
                else -> ""
            }
        }
    }
}

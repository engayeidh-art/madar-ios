package com.engayeidh.madar

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.HapticFeedbackConstants
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject

/**
 * مدار — أندرويد: غلاف WebView حول https://madar.mudawen.app
 * يستخدم نفس جسر الآيفون (IOS_BRIDGE.md في مستودع مدار):
 * الويب يرسل عبر window.webkit.messageHandlers.madar.postMessage، والتطبيق يرد عبر window.madarNative.
 */
class MainActivity : AppCompatActivity() {

    private lateinit var web: WebView
    private var pageReady = false
    private var pendingToken: String? = null
    private var fileCallback: ValueCallback<Array<Uri>>? = null

    private val pickFiles =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
            fileCallback?.onReceiveValue(
                WebChromeClient.FileChooserParams.parseResult(result.resultCode, result.data)
            )
            fileCallback = null
        }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)

        web = WebView(this)
        setContentView(web)

        // الشاشة لا تدخل تحت شريط الحالة أو شريط الرجوع أو الكيبورد.
        ViewCompat.setOnApplyWindowInsetsListener(web) { view, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or
                    WindowInsetsCompat.Type.displayCutout() or
                    WindowInsetsCompat.Type.ime()
            )
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            WindowInsetsCompat.CONSUMED
        }
        val night = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        WindowInsetsControllerCompat(window, web).apply {
            isAppearanceLightStatusBars = !night
            isAppearanceLightNavigationBars = !night
        }

        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            mediaPlaybackRequiresUserGesture = false
            // منع الزوم نهائياً، وتثبيت حجم الخط مهما كان إعداد خط الجوال.
            setSupportZoom(false)
            builtInZoomControls = false
            displayZoomControls = false
            textZoom = 100
            userAgentString = "$userAgentString MadarAndroid"
        }
        CookieManager.getInstance().apply {
            setAcceptCookie(true)
            setAcceptThirdPartyCookies(web, true)
        }

        installBridge()
        web.webViewClient = MadarClient()
        web.webChromeClient = MadarChrome()

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (web.canGoBack()) {
                    web.goBack()
                } else {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                    isEnabled = true
                }
            }
        })

        tokenFrom(intent)?.let { pendingToken = it }
        web.loadUrl(ORIGIN)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val token = tokenFrom(intent) ?: return
        if (pageReady) signIn(token) else pendingToken = token
    }

    override fun onResume() {
        super.onResume()
        web.onResume()
    }

    override fun onPause() {
        web.onPause()
        CookieManager.getInstance().flush()
        super.onPause()
    }

    // MARK: الجسر

    private fun installBridge() {
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            WebViewCompat.addWebMessageListener(web, "MadarAndroid", setOf(ORIGIN)) { _, message, _, isMainFrame, _ ->
                if (isMainFrame) handle(message.data)
            }
        }
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(web, BOOT_JS, setOf(ORIGIN))
        }
    }

    private fun handle(raw: String?) {
        val msg = try { JSONObject(raw ?: return) } catch (e: Exception) { return }
        when (msg.optString("type")) {
            "login" -> openLogin()
            "open" -> msg.optString("url").takeIf { it.isNotBlank() }?.let { openExternal(Uri.parse(it)) }
            "haptic" -> web.performHapticFeedback(
                if (msg.optString("style") == "success" && Build.VERSION.SDK_INT >= 30)
                    HapticFeedbackConstants.CONFIRM
                else HapticFeedbackConstants.VIRTUAL_KEY
            )
            "focusScreen" -> {
                if (msg.optBoolean("active")) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            // "sync": الإشعارات وتذكير الموقع في المرحلة الثانية.
        }
    }

    /** قوقل يمنع الدخول داخل WebView، فالدخول يصير في كروم ويرجع بـ madar://auth?token=… */
    private fun openLogin() {
        val uri = Uri.parse("$ORIGIN/native-login")
        try {
            CustomTabsIntent.Builder().setShowTitle(true).build().launchUrl(this, uri)
        } catch (e: ActivityNotFoundException) {
            openExternal(uri)
        }
    }

    private fun tokenFrom(intent: Intent?): String? {
        val data = intent?.data ?: return null
        if (data.scheme != "madar" || data.host != "auth") return null
        return data.getQueryParameter("token")?.takeIf { it.isNotBlank() }
    }

    private fun signIn(token: String) {
        val js = """
            (async () => {
              for (let i = 0; i < 40 && !(window.madarNative && window.madarNative.signIn); i++) {
                await new Promise(r => setTimeout(r, 250));
              }
              try { if (window.madarNative && window.madarNative.signIn) await window.madarNative.signIn(${JSONObject.quote(token)}); } catch (e) {}
            })();
        """.trimIndent()
        web.evaluateJavascript(js, null)
    }

    private fun openExternal(uri: Uri) {
        val intent = if (uri.scheme == "intent") {
            try { Intent.parseUri(uri.toString(), Intent.URI_INTENT_SCHEME) } catch (e: Exception) { return }
        } else {
            Intent(Intent.ACTION_VIEW, uri)
        }
        intent.addCategory(Intent.CATEGORY_BROWSABLE)
        try { startActivity(intent) } catch (e: ActivityNotFoundException) { /* لا يوجد تطبيق يفتحه */ }
    }

    private fun staysInside(uri: Uri): Boolean {
        val scheme = uri.scheme?.lowercase() ?: return true
        if (scheme == "about" || scheme == "blob" || scheme == "data") return true
        val host = uri.host?.lowercase() ?: return false
        return host == ORIGIN_HOST || host.endsWith(".firebaseapp.com") || host.endsWith("whoop.com")
    }

    private inner class MadarClient : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val uri = request.url
            if (uri.scheme == "madar") {
                tokenFrom(Intent(Intent.ACTION_VIEW, uri))?.let { signIn(it) }
                return true
            }
            if (staysInside(uri)) return false
            openExternal(uri)
            return true
        }

        override fun onPageFinished(view: WebView, url: String) {
            if (!url.startsWith(ORIGIN)) return
            pageReady = true
            pendingToken?.let { pendingToken = null; signIn(it) }
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (!request.isForMainFrame) return
            pageReady = false
            view.loadDataWithBaseURL(null, OFFLINE_HTML, "text/html", "utf-8", null)
        }
    }

    private inner class MadarChrome : WebChromeClient() {
        override fun onShowFileChooser(
            webView: WebView,
            callback: ValueCallback<Array<Uri>>,
            params: FileChooserParams
        ): Boolean {
            fileCallback?.onReceiveValue(null)
            fileCallback = callback
            return try {
                pickFiles.launch(params.createIntent())
                true
            } catch (e: Exception) {
                fileCallback = null
                false
            }
        }
    }

    companion object {
        const val ORIGIN = "https://madar.mudawen.app"
        const val ORIGIN_HOST = "madar.mudawen.app"

        /** يشتغل قبل أي سكربت في الصفحة: تفعيل وضع التطبيق + منع الزوم. */
        private val BOOT_JS = """
            (function () {
              window.__madarIOS = true;
              window.__madarAndroid = true;
              window.webkit = window.webkit || {};
              window.webkit.messageHandlers = window.webkit.messageHandlers || {};
              window.webkit.messageHandlers.madar = {
                postMessage: function (m) { try { MadarAndroid.postMessage(JSON.stringify(m)); } catch (e) {} }
              };
              var VIEWPORT = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
              function fix() {
                var head = document.head || document.documentElement;
                var m = document.querySelector('meta[name="viewport"]');
                if (!m) { m = document.createElement('meta'); m.name = 'viewport'; head.appendChild(m); }
                if (m.content !== VIEWPORT) m.content = VIEWPORT;
                if (!document.getElementById('madar-native-style')) {
                  var s = document.createElement('style');
                  s.id = 'madar-native-style';
                  s.textContent = 'input:not([type=checkbox]):not([type=radio]):not([type=range]),textarea,select{font-size:max(16px,1em)!important}';
                  head.appendChild(s);
                }
              }
              if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', fix); else fix();
            })();
        """.trimIndent()

        private val OFFLINE_HTML = """
            <!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
            <style>body{font-family:sans-serif;display:flex;flex-direction:column;align-items:center;justify-content:center;height:90vh;margin:0;color:#888}
            a{margin-top:16px;padding:12px 28px;border-radius:12px;background:#1B5E4B;color:#fff;text-decoration:none;font-size:16px}</style></head>
            <body><div>تعذّر الاتصال بمدار.</div><a href="$ORIGIN">إعادة المحاولة</a></body></html>
        """.trimIndent()
    }
}

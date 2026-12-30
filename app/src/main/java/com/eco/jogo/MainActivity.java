package com.eco.jogo;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.WindowManager;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

/** Abre o jogo (assets/index.html) numa WebView. Funciona sem internet. */
public class MainActivity extends Activity {
    private static final int ESCOLHER = 1;
    private WebView web;
    private ValueCallback<Uri[]> retorno;

    @Override protected void onCreate(Bundle estado) {
        super.onCreate(estado);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        web = new WebView(this);
        web.setBackgroundColor(0xFF070817);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);          // progresso salvo (localStorage)
        s.setTextZoom(100);
        web.setWebViewClient(new WebViewClient());
        web.setWebChromeClient(new WebChromeClient() {   // "tocar música do meu aparelho"
            @Override public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> cb, FileChooserParams p) {
                if (retorno != null) retorno.onReceiveValue(null);
                retorno = cb;
                try { startActivityForResult(p.createIntent(), ESCOLHER); }
                catch (ActivityNotFoundException e) { retorno = null; return false; }
                return true;
            }
        });
        setContentView(web);
        web.loadUrl("file:///android_asset/index.html");
    }

    @Override protected void onActivityResult(int pedido, int resultado, Intent dados) {
        if (pedido == ESCOLHER && retorno != null) {
            retorno.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(resultado, dados));
            retorno = null;
        }
    }

    @Override protected void onPause() { super.onPause(); web.onPause(); }
    @Override protected void onResume() { super.onResume(); web.onResume(); }
}

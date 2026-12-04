package org.jietu.android;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.webkit.CookieManager;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.util.Locale;

public final class EncyclopediaActivity extends Activity {
    private WebView web;
    private LinearLayout state;
    private TextView message;
    private Button retry;
    private Uri original;
    private int provider;
    private String regionName;
    private boolean failed;

    static Intent intent(Context context, RegionStore.Region region, int provider) {
        return new Intent(context, EncyclopediaActivity.class).putExtra("article", article(region, provider).toString())
            .putExtra("region", region.name()).putExtra("provider", provider);
    }

    static Uri article(RegionStore.Region region, int provider) {
        String city = region.parents().replace(" · ", " ");
        String search = city.isEmpty() ? region.name() : city + " " + region.name();
        String gulou = switch (region.code()) {
            case "320106" -> "15301";
            case "320302" -> "10574900";
            case "350102" -> "10574917";
            case "410204" -> "10574910";
            default -> null;
        };
        if (provider == 0) {
            Uri.Builder baidu = new Uri.Builder().scheme("https").authority("wapbaike.baidu.com");
            if (gulou != null) return baidu.appendPath("item").appendPath(region.name()).appendPath(gulou).build();
            return baidu.path("/search/word").appendQueryParameter("word", search).build();
        }
        Uri.Builder wiki = new Uri.Builder().scheme("https").authority("zh.wikipedia.org");
        if ("350527".equals(region.code())) return wiki.appendPath("wiki").appendPath("金门县_(中华人民共和国)").build();
        if ("710000".equals(region.code())) return wiki.appendPath("wiki").appendPath("台湾省_(中华人民共和国)").build();
        if (gulou != null) {
            String parent = region.parents().substring(region.parents().lastIndexOf('·') + 1).trim();
            return wiki.appendPath("wiki").appendPath(region.name() + "_(" + parent + ")").build();
        }
        return wiki.path("/w/index.php").appendQueryParameter("title", "Special:Search")
            .appendQueryParameter("search", search).build();
    }

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        String url = getIntent().getStringExtra("article");
        if (url == null) {
            finish();
            return;
        }
        original = Uri.parse(url);
        provider = getIntent().getIntExtra("provider", 0);
        regionName = getIntent().getStringExtra("region");
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(0xfff6f8f2);
        LinearLayout bar = new LinearLayout(this);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        Button close = new Button(this);
        close.setText("关闭");
        close.setOnClickListener(view -> finish());
        bar.addView(close);
        TextView title = new TextView(this);
        title.setText(MapPreferences.ENCYCLOPEDIAS[provider]);
        title.setTextSize(19);
        title.setGravity(Gravity.CENTER);
        bar.addView(title, new LinearLayout.LayoutParams(0, -2, 1));
        Button browser = new Button(this);
        browser.setText("在浏览器打开");
        browser.setOnClickListener(view -> openBrowser());
        bar.addView(browser);
        root.addView(bar);
        FrameLayout article = new FrameLayout(this);
        root.addView(article, new LinearLayout.LayoutParams(-1, 0, 1));
        web = new WebView(this);
        web.getSettings().setJavaScriptEnabled(true);
        web.getSettings().setDomStorageEnabled(true);
        web.getSettings().setAllowFileAccess(false);
        web.getSettings().setAllowContentAccess(false);
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false);
        article.addView(web, new FrameLayout.LayoutParams(-1, -1));
        state = new LinearLayout(this);
        state.setOrientation(LinearLayout.VERTICAL);
        state.setGravity(Gravity.CENTER);
        state.setBackgroundColor(0xfff6f8f2);
        message = new TextView(this);
        message.setGravity(Gravity.CENTER);
        message.setTextSize(16);
        state.addView(message);
        retry = new Button(this);
        retry.setText("重试");
        retry.setOnClickListener(view -> load());
        state.addView(retry);
        article.addView(state, new FrameLayout.LayoutParams(-1, -1));
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return !permitted(request.getUrl());
            }
            @Override public void onPageFinished(WebView view, String url) {
                if (!failed) state.setVisibility(View.GONE);
            }
            @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame()) showError();
            }
            @Override public void onReceivedHttpError(WebView view, WebResourceRequest request,
                                                       WebResourceResponse response) {
                if (request.isForMainFrame()) showError();
            }
        });
        setContentView(root);
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                var edges = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                view.setPadding(edges.left, edges.top, edges.right, edges.bottom);
            }
            return insets;
        });
        root.requestApplyInsets();
        load();
    }

    private void load() {
        failed = false;
        message.setText("正在打开词条…");
        retry.setVisibility(View.GONE);
        state.setVisibility(View.VISIBLE);
        web.loadUrl(original.toString());
    }

    private boolean permitted(Uri uri) {
        String host = uri.getHost();
        if (!"https".equals(uri.getScheme()) || host == null) return false;
        host = host.toLowerCase(Locale.ROOT);
        return provider == 0 ? host.equals("baidu.com") || host.endsWith(".baidu.com")
            : host.equals("wikipedia.org") || host.endsWith(".wikipedia.org");
    }

    private void showError() {
        failed = true;
        message.setText("百科暂时无法加载\n" + regionName);
        retry.setVisibility(View.VISIBLE);
        state.setVisibility(View.VISIBLE);
    }

    private void openBrowser() {
        Uri page = web.getUrl() == null ? original : Uri.parse(web.getUrl());
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, permitted(page) ? page : original));
        } catch (ActivityNotFoundException error) {
            Toast.makeText(this, "没有可用的浏览器", Toast.LENGTH_SHORT).show();
        }
    }

    @Override protected void onDestroy() {
        if (web != null) {
            web.stopLoading();
            ((FrameLayout) web.getParent()).removeView(web);
            web.destroy();
        }
        super.onDestroy();
    }
}

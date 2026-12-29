package org.jietu.android;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;

import java.util.function.Consumer;
import java.util.function.IntConsumer;

public final class SettingsActivity extends Activity {
    static final String PREFERENCES = "MapActivity";
    static final String SOURCES =
        "区划资料与对照\n区划界线和地名供浏览参考，不能用于定界。港澳行政区域包含海域，澳门堂区和填海区另作地方分区。核对行政区域请查阅相应的批准图。\n\n"
        + "中国地图（外交部）\nhttps://www.mfa.gov.cn/web/ziliao_674904/zgdt/\n\n"
        + "钓鱼岛及部分附属岛屿公布坐标\nhttps://www.fmprc.gov.cn/diaoyudao/chn/zrhj/201510/t20151009_8520998.htm\n\n"
        + "香港特别行政区行政区域图\nhttps://www.hmo.gov.cn/2026/08/21/ARTIQs4UPhwNh2jSc65woA4v260821.shtml\n\n"
        + "澳门特别行政区行政区域图\nhttps://www.hmo.gov.cn/2026/08/21/ARTILryBdEqoiIjAxVYDoRr1260821.shtml\n\n"
        + "底图\nProtomaps 2026-12-01 · © OpenStreetMap 贡献者（ODbL）与 Natural Earth。全国可离线浏览。福州和福清含街道详图，三沙及近海含岛礁底图。\n\n"
        + "省、市、县界线\nCTAmap v2.0（CC BY 4.0），对应 2025 年末区划。doi.org/10.5281/zenodo.22179207\n\n"
        + "乡镇街道、香港与澳门\n采用 OpenStreetMap 2026-11-30 快照，街镇沿用界图整理的区县归属与裁切数据。\n\n"
        + "台湾地区现行地方区划\n采用国土测绘中心 2025-03-18 版县市及乡镇市区图资。";
    private static final int INK = 0xff183b37;
    private static final int MUTED = 0xff4d6862;
    private static final int PAPER = 0xfff3f6ef;
    private SharedPreferences store;
    private LinearLayout root;
    private LinearLayout content;
    private SettingsMapPreview preview;
    private TextView previewTier;
    private TextView previewLess;
    private TextView previewMore;
    private ScrollView scroll;
    private boolean subpage;
    private int demoLevel = 3;
    private long temporaryNamesUntil;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        store = getSharedPreferences(PREFERENCES, MODE_PRIVATE);
        if (getIntent().getBooleanExtra("sources", false)) {
            subpage = true;
            showPage("数据来源", SOURCES);
        } else {
            buildSettings(0);
        }
    }

    private void buildSettings(int offset) {
        subpage = false;
        buildShell("设置");
        MapPreferences prefs = MapPreferences.read(store);
        LinearLayout previewCard = column();
        previewCard.setPadding(dp(14), dp(8), dp(14), dp(9));
        previewCard.setBackgroundColor(Color.WHITE);
        LinearLayout bar = new LinearLayout(this);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        TextView live = text("地图预览", 14, INK);
        live.setTypeface(null, Typeface.BOLD);
        bar.addView(live, new LinearLayout.LayoutParams(0, dp(43), 1));
        previewTier = text("", 12, MUTED);
        bar.addView(previewTier);
        previewLess = null;
        previewMore = null;
        if (prefs.layer() == MapPreferences.AUTO) {
            previewLess = action("−", () -> shiftPreview(-1));
            previewLess.setContentDescription("缩小预览");
            previewMore = action("+", () -> shiftPreview(1));
            previewMore.setContentDescription("放大预览");
            bar.addView(previewLess);
            bar.addView(previewMore);
        }
        previewCard.addView(bar);
        preview = new SettingsMapPreview(this);
        int height = getResources().getConfiguration().screenHeightDp < 440 ? 86 : 128;
        previewCard.addView(preview, new LinearLayout.LayoutParams(-1, dp(height)));
        root.addView(previewCard, 1);
        updatePreview();

        section("区划名称");
        toggle("始终显示区划名", prefs.names(), value -> setting("names", value, false));
        choice("地名密度", MapPreferences.DENSITIES, prefs.density(), value -> {
            temporaryNamesUntil = android.os.SystemClock.uptimeMillis() + 3000;
            setting("density", value);
            preview.postDelayed(this::updatePreview, 3050);
        });

        section("行政区界线");
        toggle("显示上级界线", prefs.parent(), value -> setting("parent", value, true));
        if (prefs.parent()) {
            choice("下级线型", MapPreferences.LINES, prefs.line(), value -> setting("line", value));
            toggle("中心聚焦模式", prefs.center(), value -> setting("center", value, false));
        }
        toggle("加粗界线", prefs.bold(), value -> setting("bold", value, false));
        toggle("高对比度", prefs.contrast(), value -> setting("contrast", value, false));
        toggle("区划着色", prefs.fill(), value -> setting("fill", value, true));
        if (prefs.fill()) buildTransparency(prefs.transparency());
        toggle("乡镇街道界线", prefs.townships(), value -> {
            SharedPreferences.Editor edit = store.edit().putBoolean("townships", value);
            if (!value && MapPreferences.read(store).layer() == 3) edit.putInt("layer", MapPreferences.AUTO);
            edit.apply();
            rebuild();
        });
        String[] levels = layerChoices(prefs.townships());
        choice("界线层级", levels, prefs.layer() + 2,
            value -> setting("layer", value - 2));

        section("底图");
        choice("底图样式", MapPreferences.THEMES, prefs.theme(), value -> setting("theme", value));
        section("区划详情");
        choice("百科来源", MapPreferences.ENCYCLOPEDIAS, prefs.encyclopedia(), value -> setting("encyclopedia", value));
        section("关于");
        row("设置项说明", "›", () -> showPage("设置项说明",
            "地图预览\n跟随设置实时更新。自动层级可用 + 和 − 切换预览。\n\n"
            + "区划名\n关闭常显后，按住地图上的「地名」可临时查看。地名密度控制同屏区划名的间距。\n\n"
            + "中心聚焦模式\n开启上级界线后可用。把地图中心移到一个区划，地图显示它的上一级及该范围内的同级界线。\n\n"
            + "线型和着色\n只显示一级时用实线。着色只应用于当前最细的区划，透明度可连续调整。\n\n"
            + "乡镇街道\n在适合的缩放范围展示已有图资。当地缺少街镇资料时，继续显示区县界线。\n\n"
            + "底图与百科\n切换底图样式可改变道路、建筑与标注的显示。百科默认百度百科，打开词条需要联网。"));
        row("数据来源", "›", () -> showPage("数据来源", SOURCES));
        row("GitHub", "↗", () -> openProject("https://github.com/herobrinein/JieTu"));
        row("Gitee", "↗", () -> openProject("https://gitee.com/herobrinein/JieTu"));
        row("版本", BuildConfig.VERSION_NAME, null);
        scroll.post(() -> scroll.scrollTo(0, offset));
    }

    static String[] layerChoices(boolean towns) {
        return towns
            ? new String[]{"随缩放切换", "隐藏界线", "省级界线", "地市级界线", "区县级界线", "乡镇街道界线"}
            : new String[]{"随缩放切换", "隐藏界线", "省级界线", "地市级界线", "区县级界线"};
    }

    private void showPage(String title, String body) {
        subpage = true;
        buildShell(title);
        TextView text = text(body, 16, INK);
        text.setLineSpacing(dp(3), 1);
        text.setPadding(dp(18), dp(18), dp(18), dp(26));
        android.text.util.Linkify.addLinks(text, android.text.util.Linkify.WEB_URLS);
        content.addView(text);
    }

    private void buildShell(String title) {
        root = column();
        root.setBackgroundColor(PAPER);
        LinearLayout toolbar = new LinearLayout(this);
        toolbar.setGravity(Gravity.CENTER_VERTICAL);
        toolbar.setPadding(dp(10), 0, dp(18), 0);
        TextView back = action("‹", this::onBackPressed);
        back.setContentDescription("返回");
        toolbar.addView(back);
        TextView label = text(title, 21, INK);
        label.setTypeface(null, Typeface.BOLD);
        toolbar.addView(label);
        root.addView(toolbar);
        scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        content = column();
        content.setPadding(dp(12), dp(8), dp(12), dp(22));
        scroll.addView(content);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        setContentView(root);
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                var edges = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                view.setPadding(edges.left, edges.top, edges.right, edges.bottom);
            }
            return insets;
        });
        root.requestApplyInsets();
    }

    private void section(String name) {
        TextView heading = text(name, 13, MUTED);
        heading.setTypeface(null, Typeface.BOLD);
        heading.setPadding(dp(14), dp(17), dp(14), dp(7));
        content.addView(heading);
    }

    private void toggle(String name, boolean checked, Consumer<Boolean> action) {
        Switch control = new Switch(this);
        control.setText(name);
        control.setTextColor(INK);
        control.setTextSize(16);
        control.setMinHeight(dp(54));
        control.setPadding(dp(14), 0, dp(14), 0);
        control.setBackgroundColor(Color.WHITE);
        control.setChecked(checked);
        control.setOnCheckedChangeListener((unused, enabled) -> action.accept(enabled));
        content.addView(control, new LinearLayout.LayoutParams(-1, -2));
    }

    private void choice(String name, String[] values, int selected, IntConsumer action) {
        int index = Math.min(Math.max(selected, 0), values.length - 1);
        row(name, values[index] + "  ›", () -> new AlertDialog.Builder(this).setTitle(name)
            .setSingleChoiceItems(values, index, (dialog, which) -> {
                dialog.dismiss();
                action.accept(which);
            }).setNegativeButton("取消", null).show());
    }

    private void openProject(String url) {
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
        } catch (ActivityNotFoundException | SecurityException error) {
            Toast.makeText(this, "无法打开项目页面，请检查浏览器设置", Toast.LENGTH_SHORT).show();
        }
    }

    private void row(String label, String value, Runnable click) {
        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(dp(53));
        row.setPadding(dp(14), 0, dp(14), 0);
        row.setBackgroundColor(Color.WHITE);
        row.addView(text(label, 16, INK), new LinearLayout.LayoutParams(0, -2, 1));
        row.addView(text(value, 14, MUTED));
        if (click != null) {
            row.setContentDescription(label + " " + value);
            row.setOnClickListener(view -> click.run());
        }
        content.addView(row);
    }

    private void buildTransparency(float initial) {
        LinearLayout area = column();
        area.setPadding(dp(14), dp(5), dp(14), dp(8));
        area.setBackgroundColor(Color.WHITE);
        TextView value = text(transparency(initial), 14, MUTED);
        area.addView(value);
        SeekBar slider = new SeekBar(this);
        slider.setMax(1000);
        slider.setProgress(Math.round(initial * 1000));
        slider.setContentDescription("着色透明度");
        slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar bar, int progress, boolean user) {
                float fraction = progress / 1000f;
                store.edit().putFloat("transparency", fraction).apply();
                value.setText(transparency(fraction));
                updatePreview();
            }
            @Override public void onStartTrackingTouch(SeekBar bar) {}
            @Override public void onStopTrackingTouch(SeekBar bar) {}
        });
        area.addView(slider);
        content.addView(area);
    }

    private static String transparency(float value) { return "着色透明度  " + Math.round(value * 100) + "%"; }

    private void setting(String key, boolean value, boolean dynamicRows) {
        store.edit().putBoolean(key, value).apply();
        if ("names".equals(key)) temporaryNamesUntil = 0;
        if (dynamicRows) rebuild();
        else updatePreview();
    }

    private void setting(String key, int value) {
        store.edit().putInt(key, value).apply();
        rebuild();
    }

    private void rebuild() { buildSettings(scroll.getScrollY()); }

    private void shiftPreview(int amount) {
        int max = MapPreferences.read(store).townships() ? 3 : 2;
        demoLevel = Math.max(0, Math.min(max, demoLevel + amount));
        updatePreview();
    }

    private void updatePreview() {
        MapPreferences prefs = MapPreferences.read(store);
        int max = prefs.townships() ? 3 : 2;
        int level = prefs.layer() == MapPreferences.AUTO ? Math.min(demoLevel, max) : prefs.layer();
        previewTier.setText(level < 0 ? "已隐藏界线" : MapPreferences.LEVELS[level]);
        if (previewLess != null && previewMore != null) {
            previewLess.setEnabled(level > 0);
            previewLess.setAlpha(level > 0 ? 1f : .40f);
            previewMore.setEnabled(level < max);
            previewMore.setAlpha(level < max ? 1f : .40f);
        }
        preview.update(prefs, level, prefs.names() || android.os.SystemClock.uptimeMillis() < temporaryNamesUntil);
    }

    private LinearLayout column() {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        return layout;
    }

    private TextView text(String title, int size, int color) {
        TextView view = new TextView(this);
        view.setText(title);
        view.setTextSize(size);
        view.setTextColor(color);
        view.setGravity(Gravity.CENTER_VERTICAL);
        return view;
    }

    private TextView action(String caption, Runnable click) {
        TextView view = text(caption, 24, INK);
        view.setGravity(Gravity.CENTER);
        view.setLayoutParams(new LinearLayout.LayoutParams(dp(49), dp(49)));
        view.setOnClickListener(ignored -> click.run());
        return view;
    }

    private int dp(float n) { return Math.round(n * getResources().getDisplayMetrics().density); }

    @Override public void onBackPressed() {
        if (subpage && !getIntent().getBooleanExtra("sources", false)) buildSettings(0);
        else finish();
    }
}

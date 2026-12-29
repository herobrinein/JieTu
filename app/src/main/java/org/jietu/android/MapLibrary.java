package org.jietu.android;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.text.Editable;
import android.text.TextWatcher;
import android.widget.ArrayAdapter;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.Toast;


import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.maplibre.android.camera.CameraPosition;

import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.Executor;
import java.util.function.Consumer;

final class MapLibrary {
    private static final String VIEWS = "saved-map-views";
    private static final String FAVORITES = "saved-regions";
    private final Activity activity;
    private final SharedPreferences preferences;

    record Bookmark(String title, double latitude, double longitude, double zoom, int layer) {}

    MapLibrary(Activity activity, SharedPreferences preferences) {
        this.activity = activity;
        this.preferences = preferences;
    }

    void search(Executor worker, RegionStore database, Consumer<RegionStore.Region> action) {
        LinearLayout view = form();
        EditText field = input("地名、拼音或区划代码", "");
        field.setSingleLine(true);
        field.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH
            | android.view.inputmethod.EditorInfo.IME_FLAG_NO_FULLSCREEN
            | android.view.inputmethod.EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        field.setOnEditorActionListener((v, actionId, event) -> {
            if (actionId != android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH) return false;
            var input = activity.getSystemService(android.view.inputmethod.InputMethodManager.class);
            if (input != null) input.hideSoftInputFromWindow(v.getWindowToken(), 0);
            return true;
        });
        view.addView(field);
        ListView list = new ListView(activity);
        view.addView(list, new LinearLayout.LayoutParams(-1, dp(285)));
        ArrayAdapter<String> adapter = new ArrayAdapter<>(activity, android.R.layout.simple_list_item_1);
        list.setAdapter(adapter);
        List<RegionStore.Region> results = new ArrayList<>();
        AlertDialog dialog = new AlertDialog.Builder(activity).setTitle("搜索行政区划")
            .setView(view).setNegativeButton("取消", null).create();
        list.setOnItemClickListener((parent, row, index, id) -> {
            if (index < results.size()) {
                dialog.dismiss();
                action.accept(results.get(index));
            }
        });
        field.addTextChangedListener(new TextWatcher() {
            private Runnable pending;
            @Override public void beforeTextChanged(CharSequence text, int start, int count, int after) {}
            @Override public void onTextChanged(CharSequence text, int start, int before, int count) {
                if (pending != null) field.removeCallbacks(pending);
                String term = text.toString().trim();
                adapter.clear();
                results.clear();
                if (term.isEmpty()) return;
                pending = () -> {
                    if (!dialog.isShowing()) return;
                    worker.execute(() -> {
                        List<RegionStore.Region> found = database.search(term);
                        activity.runOnUiThread(() -> {
                            if (!dialog.isShowing() || !field.getText().toString().trim().equals(term)) return;
                            adapter.clear();
                            results.clear();
                            results.addAll(found);
                            for (RegionStore.Region region : found) adapter.add(region.name() + "\n" + region.subtitle());
                        });
                    });
                };
                field.postDelayed(pending, 145);
            }
            @Override public void afterTextChanged(Editable text) {}
        });
        dialog.show();
    }

    void children(RegionStore.Region parent, List<RegionStore.Region> items, Consumer<RegionStore.Region> action) {
        boolean townshipSummary = parent.level() == 2 || parent.level() == 6;
        String title = parent.name() + (townshipSummary ? " · 街镇覆盖" : " · 下辖区划");
        if (items.isEmpty()) {
            message(title, "当前图资暂无可显示的下辖区划。");
            return;
        }
        String[] names = items.stream().map(item -> item.name() + "  " + item.kind()).toArray(String[]::new);
        new AlertDialog.Builder(activity).setTitle(title + "（" + items.size() + "）")
            .setItems(names, (dialog, item) -> action.accept(items.get(item))).setNegativeButton("关闭", null).show();
    }

    void saveView(CameraPosition position, int layer) {
        if (position.target == null) return;
        prompt("收藏当前视角", "名称", "", null, title -> {
            JSONObject item = new JSONObject();
            try {
                item.put("id", UUID.randomUUID().toString());
                item.put("title", title.isEmpty() ? "地图视角" : title);
                item.put("latitude", position.target.getLatitude());
                item.put("longitude", position.target.getLongitude());
                item.put("zoom", position.zoom);
                item.put("layer", layer);
            } catch (JSONException error) {
                message("无法收藏", "当前地图视角无效。");
                return;
            }
            append(VIEWS, item);
            Toast.makeText(activity, "已收藏视角", Toast.LENGTH_SHORT).show();
        });
    }

    void views(Consumer<Bookmark> action) {
        List<JSONObject> entries = items(VIEWS);
        if (entries.isEmpty()) {
            message("收藏的地图视角", "在图层菜单选择「收藏当前视角」。");
            return;
        }
        String[] titles = entries.stream().map(entry -> entry.optString("title")).toArray(String[]::new);
        new AlertDialog.Builder(activity).setTitle("收藏的地图视角")
            .setItems(titles, (dialog, index) -> {
                JSONObject entry = entries.get(index);
                new AlertDialog.Builder(activity).setTitle(titles[index]).setItems(new String[]{"打开", "删除"},
                    (actions, choice) -> {
                        if (choice == 0) action.accept(new Bookmark(titles[index], entry.optDouble("latitude"),
                            entry.optDouble("longitude"), entry.optDouble("zoom"), entry.optInt("layer", -2)));
                        else remove(VIEWS, entry.optString("id"));
                    }).setNegativeButton("取消", null).show();
            }).setNegativeButton("关闭", null).show();
    }

    boolean isFavorite(String code) {
        return items(FAVORITES).stream().anyMatch(item -> code.equals(item.optString("id")));
    }

    void toggleFavorite(RegionStore.Region region) {
        if (isFavorite(region.code())) {
            remove(FAVORITES, region.code());
            Toast.makeText(activity, "已取消收藏", Toast.LENGTH_SHORT).show();
            return;
        }
        prompt("收藏此区划", "分组（选填）", "", region.name(), group -> {
            try {
                JSONObject item = new JSONObject().put("id", region.code()).put("title", region.name()).put("group", group);
                append(FAVORITES, item);
                Toast.makeText(activity, "已收藏区划", Toast.LENGTH_SHORT).show();
            } catch (JSONException error) {
                message("无法收藏", region.name());
            }
        });
    }

    void favorites(Consumer<String> action) {
        List<JSONObject> entries = items(FAVORITES);
        if (entries.isEmpty()) {
            message("收藏的区划", "在区划详情的操作菜单中收藏。");
            return;
        }
        entries.sort(Comparator.comparing(entry -> entry.optString("group")));
        String[] titles = entries.stream().map(entry -> entry.optString("title") + " · "
            + (entry.optString("group").isEmpty() ? "未分组" : entry.optString("group"))).toArray(String[]::new);
        new AlertDialog.Builder(activity).setTitle("收藏的区划")
            .setItems(titles, (dialog, index) -> {
                JSONObject item = entries.get(index);
                String code = item.optString("id");
                new AlertDialog.Builder(activity).setTitle(item.optString("title"))
                    .setItems(new String[]{"打开", "移动分组", "取消收藏"}, (actions, choice) -> {
                        if (choice == 0) action.accept(code);
                        if (choice == 1) prompt("移动分组", "分组（选填）", item.optString("group"), null,
                            group -> {
                                try {
                                    item.put("group", group);
                                    append(FAVORITES, item);
                                } catch (JSONException ignored) {}
                            });
                        if (choice == 2) remove(FAVORITES, code);
                    }).setNegativeButton("取消", null).show();
            }).setNegativeButton("关闭", null).show();
    }

    void preview(Bitmap snapshot, String legend, String scale, SouthSeaInset southSea) {
        if (snapshot == null) {
            message("无法生成地图图片", "请等待地图加载完成。");
            return;
        }
        // The footer has its own pixels. No part of the map is painted over.
        int width = snapshot.getWidth(), height = snapshot.getHeight();
        float unit = Math.min(width, height) / 410f;
        String[] labels = (legend + "\n" + scale + "\n区划示意 · 仅供参考"
            + "\nCTAmap · NLSC · © OpenStreetMap · Protomaps").split("\n");
        int footer = (int) Math.ceil((18 * labels.length + 18) * unit);
        boolean inset = southSea.getVisibility() == android.view.View.VISIBLE;
        if (inset) footer = Math.max(footer, (int) Math.ceil((SouthSeaInset.HEIGHT + 16) * unit));
        Bitmap result = Bitmap.createBitmap(width, height + footer, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(result);
        canvas.drawColor(0xffffffff);
        canvas.drawBitmap(snapshot, 0, 0, null);
        if (inset) southSea.drawChart(canvas, width - (SouthSeaInset.WIDTH + 8) * unit, height + 8 * unit, unit, false);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(0xff123433);
        for (int i = 0; i < labels.length; i++) {
            paint.setTextSize((i == labels.length - 1 ? 11 : 13) * unit);
            float available = width - (26 + (inset ? SouthSeaInset.WIDTH + 8 : 0)) * unit;
            float length = paint.measureText(labels[i]);
            if (length > available) paint.setTextSize(paint.getTextSize() * available / length);
            canvas.drawText(labels[i], 13 * unit, height + (22 + 18 * i) * unit, paint);
        }
        android.widget.ImageView image = new android.widget.ImageView(activity);
        image.setImageBitmap(result);
        image.setAdjustViewBounds(true);
        image.setContentDescription("地图预览与独立图例");
        new AlertDialog.Builder(activity).setView(image).setPositiveButton("关闭", null).show();
    }

    private List<JSONObject> items(String key) {
        List<JSONObject> result = new ArrayList<>();
        try {
            JSONArray data = new JSONArray(preferences.getString(key, "[]"));
            for (int index = 0; index < data.length(); index++) {
                JSONObject item = data.optJSONObject(index);
                if (item != null) result.add(item);
            }
        } catch (JSONException ignored) {}
        return result;
    }

    private void remove(String key, String id) {
        List<JSONObject> entries = items(key);
        entries.removeIf(entry -> id.equals(entry.optString("id")));
        write(key, entries);
    }

    private void append(String key, JSONObject entry) {
        List<JSONObject> entries = items(key);
        entries.removeIf(item -> item.optString("id").equals(entry.optString("id")));
        entries.add(0, entry);
        write(key, entries);
    }

    private void write(String key, List<JSONObject> entries) {
        preferences.edit().putString(key, new JSONArray(entries).toString()).apply();
    }

    private void message(String title, String message) {
        new AlertDialog.Builder(activity).setTitle(title).setMessage(message).setPositiveButton("完成", null).show();
    }

    private void prompt(String title, String hint, String value, String message, Consumer<String> accepted) {
        LinearLayout view = form();
        EditText field = input(hint, value);
        view.addView(field);
        new AlertDialog.Builder(activity).setTitle(title).setMessage(message).setView(view)
            .setPositiveButton("保存", (dialog, which) -> accepted.accept(field.getText().toString().trim()))
            .setNegativeButton("取消", null).show();
    }

    private LinearLayout form() {
        LinearLayout view = new LinearLayout(activity);
        view.setPadding(dp(20), dp(6), dp(20), 0);
        view.setOrientation(LinearLayout.VERTICAL);
        return view;
    }

    private EditText input(String hint, String value) {
        EditText field = new EditText(activity);
        field.setHint(hint);
        field.setText(value);
        return field;
    }

    private int dp(float value) { return Math.round(value * activity.getResources().getDisplayMetrics().density); }
}

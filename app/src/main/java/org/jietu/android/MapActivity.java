package org.jietu.android;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PointF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
import android.util.Log;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.PopupMenu;
import android.widget.SeekBar;
import android.widget.TextView;

import org.maplibre.android.MapLibre;
import org.maplibre.android.camera.CameraPosition;
import org.maplibre.android.camera.CameraUpdateFactory;
import org.maplibre.android.geometry.LatLng;
import org.maplibre.android.geometry.LatLngBounds;
import org.maplibre.android.maps.MapLibreMap;
import org.maplibre.android.maps.MapLibreMapOptions;
import org.maplibre.android.maps.MapView;
import org.maplibre.android.maps.Style;
import org.maplibre.geojson.Feature;

import java.io.IOException;
import java.text.NumberFormat;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MapActivity extends Activity {
    private static final int INK = 0xff123433;
    private static final int MUTED = 0xff486765;
    private static final int TEAL = 0xff075c58;
    private static final int PAPER = 0xf7fcfdf9;
    private static final int LOCATION_REQUEST = 70;
    private static final String MAP_POINT_LATITUDE = "map-point-latitude";
    private static final String MAP_POINT_LONGITUDE = "map-point-longitude";
    private static final LatLng FUZHOU = new LatLng(26.0768, 119.3002);
    private static final LatLng HAIKOU = new LatLng(25.687942, 119.461221);
    private static final LatLngBounds NATIONAL_VIEW = LatLngBounds.from(54.1, 135.5, 3.3, 73.0);

    private static final LatLngBounds MAINLAND_AND_HAINAN = LatLngBounds.from(53.560901, 135.088511, 18.159389, 73.501142);
    private static final LatLngBounds TAIWAN = LatLngBounds.from(25.929135, 124.561154, 21.756144, 119.314446);

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final List<LatLng> measurePoints = new ArrayList<>(2);
    private final NumberFormat scaleNumber = NumberFormat.getNumberInstance(Locale.SIMPLIFIED_CHINESE);
    private final LocationListener locationListener = new LocationListener() {
        @Override public void onLocationChanged(Location location) { updateLocation(location); }
        @Override public void onProviderEnabled(String provider) {}
        @Override public void onProviderDisabled(String provider) {}
        @Override public void onStatusChanged(String provider, int status, Bundle extras) {}
    };
    private MapView mapView;
    private MapLibreMap map;
    private BoundaryOverlay overlay;
    private SouthSeaInset southSea;
    private List<BoundaryOverlay.Island> sites;
    private RegionStore regions;
    private OfflineMap.Assets assets;
    private MapPreferences preferences;
    private RegionStore.Frame frame;
    private int centerRanks;
    private RegionStore.Request lastRequest;
    private RegionStore.Region selected;
    private Feature selectedShape;
    private boolean selectedBySearch;
    private Feature focusShape;
    private RegionStore.Junction nearbyJunction;
    private RegionStore.Junction activeJunction;
    private LatLng pinnedLocation;
    private LatLng selectedMapPoint;
    private Location latestLocation;
    private boolean styleLoading;
    private boolean cameraMoving;
    private boolean flying;
    private OfflineMap.Basemap activeBasemap;
    private int styleTheme = -1;
    private boolean preparingFrame;
    private boolean frameDirty;
    private boolean heldNames;
    private int selectionChange;
    private MapLibrary library;
    private LocationManager locationManager;
    private boolean measuring;
    private boolean followingOnce;
    private boolean requestingLocation;
    private boolean resumed;
    private float defaultRulerPixels;
    private int rulerPixels;
    private View header, footer, shortcuts;
    private TextView notice;
    private TextView details;
    private LinearLayout detailPanel;
    private LinearLayout mapPointPanel;
    private LinearLayout scale;
    private TextView namesButton;
    private TextView levelText;
    private TextView scaleText;
    private TextView measureText;
    private TextView reset;
    private LinearLayout measurePanel;
    private Ruler ruler;

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        MapLibre.getInstance(this);
        locationManager = getSystemService(LocationManager.class);
        preferences = MapPreferences.read(getPreferences(0));
        library = new MapLibrary(this, getPreferences(0));
        float xdpi = getResources().getDisplayMetrics().xdpi;
        if (xdpi < 90 || xdpi > 900) xdpi = getResources().getDisplayMetrics().densityDpi;
        defaultRulerPixels = xdpi / 2.54f;
        rulerPixels = getPreferences(0).getInt("ruler-pixels", Math.round(defaultRulerPixels));
        if (saved != null && saved.containsKey(MAP_POINT_LATITUDE)) {
            selectedMapPoint = new LatLng(saved.getDouble(MAP_POINT_LATITUDE), saved.getDouble(MAP_POINT_LONGITUDE));
        }

        mapView = new MapView(this, new MapLibreMapOptions()
            .localIdeographFontFamily("sans-serif")
            .camera(new CameraPosition.Builder().target(FUZHOU).zoom(10.25).build())
            .minZoomPreference(1.0).maxZoomPreference(18)
            .textureMode(true).logoEnabled(false).attributionEnabled(false)
            .rotateGesturesEnabled(false).tiltGesturesEnabled(false));
        buildInterface();
        mapView.onCreate(saved);
        mapView.addOnDidFailLoadingMapListener(error -> {
            Log.e("JieTu", "Offline style failed: " + error);
            showNotice("离线底图加载失败");
        });
        worker.execute(() -> {
            try {
                OfflineMap.Assets installed = OfflineMap.install(getApplicationContext());
                RegionStore index = new RegionStore(installed.regions());
                var islandRings = index.southSeaRings();
                var labels = BoundaryOverlay.readSites(installed.placeLabels());
                runOnUiThread(() -> {
                    if (!isDestroyed()) {
                        assets = installed;
                        sites = labels;
                        southSea.setData(islandRings, labels);
                        regions = index;
                        mapView.getMapAsync(this::bindMap);
                    } else index.close();
                });
            } catch (IOException | RuntimeException error) {
                Log.e("JieTu", "Offline archive failed", error);
                runOnUiThread(() -> showNotice("离线底图安装失败，请检查可用存储空间"));
            }
        });
    }

    private void bindMap(MapLibreMap ready) {
        map = ready;
        syncStyle();
        map.addOnCameraMoveStartedListener(reason -> {
            cameraMoving = true;
            flying = reason == MapLibreMap.OnCameraMoveStartedListener.REASON_DEVELOPER_ANIMATION;
        });
        map.addOnCameraMoveListener(() -> {
            syncStyle();
            requestFrame(false);
        });
        map.addOnCameraIdleListener(() -> {
            cameraMoving = false;
            flying = false;
            syncStyle();
            requestFrame(preferences.parent() && preferences.center());
        });
        map.addOnMapClickListener(coordinate -> {
            if (measuring) {
                if (measurePoints.size() < 2) {
                    measurePoints.add(coordinate);
                    refreshMeasurement();
                }
            } else if (!locationDetails(coordinate)) {
                dismissRegion();
                setMapPoint(coordinate.wrap());
            }
            return true;
        });
        map.addOnMapLongClickListener(coordinate -> {
            RegionStore.Frame visible = frame;
            if (overlay == null || measuring || visible == null || visible.levels().isEmpty()) return false;
            setMapPoint(null);
            boolean clips = preferences.parent();
            double tolerance = Math.min(24000, map.getProjection().getMetersPerPixelAtLatitude(
                coordinate.getLatitude()) * dp(36));
            int generation = ++selectionChange;
            worker.execute(() -> {
                RegionStore.Region hit = regions.at(coordinate, visible.levels(), clips, visible.focusParent());
                Feature shape = hit == null ? null : regions.shape(hit, clips);
                RegionStore.Junction junction = hit == null ? null
                    : regions.junction(hit, coordinate, tolerance, clips, visible.focusParent());
                runOnUiThread(() -> {
                    if (!isDestroyed() && generation == selectionChange && visible.sameScope(frame)) {
                        if (hit == null) dismissRegion();
                        else {
                            nearbyJunction = junction;
                            presentRegion(hit, shape, false);
                        }
                    }
                });
            });
            return true;
        });
    }

    private void syncStyle() {
        if (map == null || styleLoading) return;
        int theme = preferences.theme();
        if (cameraMoving && activeBasemap == OfflineMap.Basemap.WORLD && styleTheme == theme) return;
        CameraPosition camera = map.getCameraPosition();
        if (camera.target == null) return;
        LatLngBounds visible = map.getProjection().getVisibleRegion().latLngBounds;
        // Keep a usable source while moving, then switch to finer tiles once the map settles.
        OfflineMap.Basemap basemap = cameraMoving && activeBasemap != null && activeBasemap.covers(camera.zoom, visible)
            ? activeBasemap : OfflineMap.Basemap.forViewport(camera.zoom, visible);
        if (activeBasemap == basemap && styleTheme == theme) return;
        boolean initial = styleTheme < 0;
        // The incoming style has its own sources, even for an unchanged camera.
        lastRequest = null;
        boolean dark = theme == 2;
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController controller = getWindow().getInsetsController();
            if (controller != null) controller.setSystemBarsAppearance(
                dark ? 0 : WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS,
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS);
        } else {
            View decor = getWindow().getDecorView();
            int flags = decor.getSystemUiVisibility();
            decor.setSystemUiVisibility(dark ? flags & ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
                : flags | View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR);
        }
        styleLoading = true;
        overlay = null;
        map.setStyle(new Style.Builder().fromJson(assets.style(theme, basemap)), style -> {
            overlay = new BoundaryOverlay(style, getDrawable(R.drawable.ic_map_pin), sites);
            styleLoading = false;
            activeBasemap = basemap;
            styleTheme = theme;
            showNotice(null);
            if (frame != null) overlay.render(frame, preferences);
            if (selectedShape != null) overlay.select(selectedShape);
            if (focusShape != null) overlay.focus(focusShape);
            if (activeJunction != null) overlay.junction(activeJunction);
            if (pinnedLocation != null) overlay.setLocation(pinnedLocation);
            if (selectedMapPoint != null) overlay.setMapPoint(selectedMapPoint);
            if (measuring) overlay.setMeasurement(measurePoints);
            requestFrame(true);
            if (initial && resumed && locationGranted()) {
                followingOnce = true;
                startLocation();
            }
            syncStyle();
        });
    }

    private void requestFrame(boolean force) {
        if (overlay == null || mapView.getWidth() == 0) return;
        var camera = map.getCameraPosition();
        if (camera.target == null) return;
        LatLngBounds visible = map.getProjection().getVisibleRegion().latLngBounds;
        int level = preferences.level(camera.zoom);
        // Geographic coverage is independent of the chosen administrative level.
        boolean national = visible.contains(MAINLAND_AND_HAINAN);
        boolean overview = national || visible.contains(SouthSeaInset.SANSHA);
        // A small or landscape window can fit the country below the usual cutoff.
        if (national && preferences.layer() == MapPreferences.AUTO && level == MapPreferences.HIDDEN
                && viewFraction(NATIONAL_VIEW) >= .42) level = 0;
        overlay.showOverview(overview);
        southSea.update(map.getProjection(), visible, preferences.theme() == 2);
        updateScale(visible);
        int ranks = overlay.centerRanks(visible);
        if (centerRanks != ranks) {
            centerRanks = ranks;
            if (frame != null) refreshLegend();
        }
        // A programmatic jump can traverse all four detail levels in 390 ms.
        // Do not queue invisible intermediate geometries ahead of its destination.
        if (flying) return;
        if (!force && lastRequest != null && level == lastRequest.level()
                && overview == lastRequest.protectedOverview() &&
            Math.abs(lastRequest.zoom() - camera.zoom) < .70 && contains(lastRequest.window(), visible)) return;
        if (preparingFrame) {
            frameDirty = true;
            return;
        }
        double x = (visible.getLonEast() - visible.getLonWest()) * .36;
        double y = (visible.getLatNorth() - visible.getLatSouth()) * .36;
        LatLngBounds padded = LatLngBounds.from(Math.min(85, visible.getLatNorth() + y),
            Math.min(180, visible.getLonEast() + x), Math.max(-85, visible.getLatSouth() - y),
            Math.max(-180, visible.getLonWest() - x));
        MapPreferences options = preferences;
        RegionStore.Request request = new RegionStore.Request(padded, camera.target, camera.zoom, level, options, overview);
        lastRequest = request;
        boolean temporary = heldNames;
        preparingFrame = true;
        worker.execute(() -> {
            RegionStore.Frame rendered = null;
            try {
                rendered = regions.load(request, temporary);
            } catch (RuntimeException error) {
                Log.e("JieTu", "Boundary viewport failed", error);
            }
            RegionStore.Frame ready = rendered;
            runOnUiThread(() -> {
                preparingFrame = false;
                if (isDestroyed()) return;
                if (ready != null && overlay != null && options.equals(preferences) && temporary == heldNames) {
                    if (selected != null && !selectedBySearch && frame != null && !ready.sameScope(frame)
                        && (!ready.levels().contains(selected.level())
                            || ready.focusParent() != null && !ready.focusParent().code().equals(selected.parent())))
                        dismissRegion();
                    frame = ready;
                    overlay.render(ready, options);
                    centerRanks = overlay.centerRanks(map.getProjection().getVisibleRegion().latLngBounds);
                    refreshLegend();
                }
                if (frameDirty) {
                    frameDirty = false;
                    requestFrame(true);
                }
            });
        });
    }

    private double viewFraction(LatLngBounds bounds) {
        PointF sw = map.getProjection().toScreenLocation(bounds.getSouthWest());
        PointF ne = map.getProjection().toScreenLocation(bounds.getNorthEast());
        return Math.max(Math.abs(ne.x - sw.x) / mapView.getWidth(), Math.abs(ne.y - sw.y) / mapView.getHeight());
    }

    private static boolean contains(LatLngBounds outer, LatLngBounds inner) {
        return outer.getLatNorth() >= inner.getLatNorth() && outer.getLatSouth() <= inner.getLatSouth()
            && outer.getLonEast() >= inner.getLonEast() && outer.getLonWest() <= inner.getLonWest();
    }

    private void buildInterface() {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(0xfff1f3ed);
        root.addView(mapView, new FrameLayout.LayoutParams(-1, -1));
        LinearLayout top = new LinearLayout(this);
        top.setGravity(Gravity.CENTER_VERTICAL);
        top.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout badge = card(true);
        TextView title = label("界图", 21, INK);
        title.setTypeface(null, Typeface.BOLD);
        badge.addView(title);
        top.addView(badge);
        top.addView(new View(this), new LinearLayout.LayoutParams(0, 1, 1));
        TextView locate = button("定位", ignored -> locate());
        TextView layers = button("图层", this::openMenu);
        top.addView(locate);
        LinearLayout.LayoutParams separate = new LinearLayout.LayoutParams(-2, -2);
        separate.leftMargin = dp(8);
        top.addView(layers, separate);
        LinearLayout.LayoutParams settingsGap = new LinearLayout.LayoutParams(-2, -2);
        settingsGap.leftMargin = dp(8);
        top.addView(button("设置", view -> startActivity(new Intent(this, SettingsActivity.class))), settingsGap);
        FrameLayout.LayoutParams topParams = new FrameLayout.LayoutParams(-1, -2, Gravity.TOP);
        root.addView(top, topParams);

        LinearLayout bottom = new LinearLayout(this);
        bottom.setOrientation(LinearLayout.VERTICAL);
        notice = label("正在准备离线地图…", 13, INK);
        addCardText(bottom, notice);
        mapPointPanel = card(false);
        mapPointPanel.setGravity(Gravity.CENTER_VERTICAL);
        mapPointPanel.addView(button("在地图中查看", ignored -> {
            if (selectedMapPoint != null) MapAppLauncher.open(this, selectedMapPoint);
        }));
        TextView clearPoint = button("×", ignored -> setMapPoint(null));
        clearPoint.setContentDescription("清除所选位置");
        mapPointPanel.addView(clearPoint);
        addBottom(bottom, mapPointPanel);
        mapPointPanel.setVisibility(selectedMapPoint == null ? View.GONE : View.VISIBLE);

        detailPanel = card(false);
        detailPanel.setGravity(Gravity.CENTER_VERTICAL);
        details = label("", 14, INK);
        details.setMaxWidth(dp(222));
        detailPanel.addView(details);
        detailPanel.addView(button("操作", this::openRegionMenu));
        TextView closeDetail = button("×", ignored -> dismissRegion());
        closeDetail.setContentDescription("关闭区划详情");
        detailPanel.addView(closeDetail);
        addBottom(bottom, detailPanel);
        detailPanel.setVisibility(View.GONE);

        measurePanel = card(true);
        measureText = label("", 15, INK);
        measurePanel.addView(measureText);
        LinearLayout actions = new LinearLayout(this);
        reset = button("重测", ignored -> {
            measurePoints.clear();
            refreshMeasurement();
        });
        actions.addView(reset);
        LinearLayout.LayoutParams actionGap = new LinearLayout.LayoutParams(-2, -2);
        actionGap.leftMargin = dp(8);
        actions.addView(button("结束", ignored -> endMeasurement()), actionGap);
        measurePanel.addView(actions);
        addBottom(bottom, measurePanel);
        measurePanel.setVisibility(View.GONE);

        LinearLayout legend = card(true);
        levelText = label("离线地图", 13, INK);
        levelText.setTypeface(null, Typeface.BOLD);
        levelText.setMaxWidth(dp(252));
        legend.addView(levelText, new LinearLayout.LayoutParams(-2, -2));
        scale = new LinearLayout(this);
        scale.setOrientation(LinearLayout.VERTICAL);
        scale.setGravity(Gravity.CENTER);
        scale.setMinimumHeight(dp(44));
        scale.setMinimumWidth(dp(48));
        scale.setContentDescription("比例尺，点击校准");
        scale.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
        scaleText = label("比例尺", 12, MUTED);
        scaleText.setFontFeatureSettings("tnum");
        scaleText.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        scale.addView(scaleText, new LinearLayout.LayoutParams(-2, -2));
        ruler = new Ruler();
        scale.addView(ruler, new LinearLayout.LayoutParams(rulerPixels + 2 * dp(1), dp(13)));
        scale.setOnClickListener(ignored -> calibrate());
        legend.addView(scale, new LinearLayout.LayoutParams(-2, -2));
        addBottom(bottom, legend);

        TextView credit = label("© OpenStreetMap  ·  Protomaps", 10, INK);
        credit.setBackground(surface(0xeafbfcf8, 7));
        credit.setPadding(dp(6), dp(3), dp(6), dp(3));
        credit.setOnClickListener(ignored -> showSources());
        addBottom(bottom, credit);
        FrameLayout.LayoutParams bottomParams = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.LEFT);
        root.addView(bottom, bottomParams);
        LinearLayout quick = new LinearLayout(this);
        quick.setOrientation(LinearLayout.VERTICAL);
        namesButton = button("地名", view -> {
            toggleHeldNames(true);
            view.postDelayed(() -> toggleHeldNames(false), 2000);
        });
        namesButton.setContentDescription("按住显示区划名");
        namesButton.setOnTouchListener((view, event) -> {
            if (event.getActionMasked() == MotionEvent.ACTION_DOWN) toggleHeldNames(true);
            if (event.getActionMasked() == MotionEvent.ACTION_UP || event.getActionMasked() == MotionEvent.ACTION_CANCEL)
                toggleHeldNames(false);
            return true;
        });
        namesButton.setVisibility(preferences.names() ? View.GONE : View.VISIBLE);
        quick.addView(namesButton);
        LinearLayout.LayoutParams quickGap = new LinearLayout.LayoutParams(-2, -2);
        quickGap.topMargin = dp(8);
        quick.addView(button("搜索", ignored -> search()), quickGap);
        FrameLayout.LayoutParams quickParams = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.RIGHT);
        root.addView(quick, quickParams);

        header = top;
        footer = bottom;
        shortcuts = quick;
        southSea = new SouthSeaInset(this, top, bottom, quick);
        root.addView(southSea, 1, new FrameLayout.LayoutParams(dp(SouthSeaInset.WIDTH), dp(SouthSeaInset.HEIGHT)));
        mapView.addOnLayoutChangeListener((view, l, t, r, b, oldL, oldT, oldR, oldB) -> {
            if (r - l != oldR - oldL || b - t != oldB - oldT) mapView.post(() -> requestFrame(true));
        });
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            int topInset, bottomInset, leftInset, rightInset;
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                topInset = safe.top;
                bottomInset = safe.bottom;
                leftInset = safe.left;
                rightInset = safe.right;
            } else {
                topInset = insets.getSystemWindowInsetTop();
                bottomInset = insets.getSystemWindowInsetBottom();
                leftInset = insets.getSystemWindowInsetLeft();
                rightInset = insets.getSystemWindowInsetRight();
            }
            topParams.setMargins(leftInset + dp(14), topInset + dp(10), rightInset + dp(14), 0);
            bottomParams.setMargins(leftInset + dp(14), 0, rightInset + dp(14), bottomInset + dp(10));
            quickParams.setMargins(0, 0, rightInset + dp(14), bottomInset + dp(42));
            top.setLayoutParams(topParams);
            bottom.setLayoutParams(bottomParams);
            quick.setLayoutParams(quickParams);
            return insets;
        });
        setContentView(root);
        root.requestApplyInsets();
    }

    private void openMenu(View anchor) {
        PopupMenu menu = new PopupMenu(this, anchor);
        menu.getMenu().add(0, 4, 0, "界线层级");
        menu.getMenu().add(0, 3, 1, "全国概览");
        menu.getMenu().add(0, 1, 2, "福州市区");
        menu.getMenu().add(0, 2, 3, "福清海口镇");
        menu.getMenu().add(0, 7, 4, measuring ? "结束测距" : "两点测距");
        menu.getMenu().add(0, 9, 5, "收藏当前视角");
        menu.getMenu().add(0, 10, 6, "收藏的地图视角");
        menu.getMenu().add(0, 11, 7, "收藏的区划");
        menu.getMenu().add(0, 12, 8, "预览地图图片");
        menu.getMenu().add(0, 8, 9, "数据来源");
        menu.setOnMenuItemClickListener(item -> {
            switch (item.getItemId()) {
                case 1 -> jump(FUZHOU, 10.25);
                case 2 -> jump(HAIKOU, 12.1);
                case 3 -> {
                    if (map != null) {
                        if (preferences.layer() != MapPreferences.AUTO && preferences.layer() != 0) {
                            getPreferences(0).edit().putInt("layer", MapPreferences.AUTO).apply();
                            syncPreferences();
                        }
                        dismissRegion();
                        setMapPoint(null);
                        focusShape = null;
                        if (overlay != null) overlay.focus(null);
                        fitOverview(NATIONAL_VIEW, false, false);
                    }
                }
                case 4 -> chooseLayer();
                case 7 -> {
                    if (measuring) endMeasurement();
                    else if (overlay != null) {
                        dismissRegion();
                        setMapPoint(null);
                        measuring = true;
                        refreshMeasurement();
                    }
                }
                case 8 -> showSources();
                case 9 -> {
                    if (map != null) library.saveView(map.getCameraPosition(), preferences.layer());
                }
                case 10 -> library.views(view -> {
                    if (view.layer() != 3 || preferences.townships()) {
                        getPreferences(0).edit().putInt("layer", view.layer()).apply();
                        syncPreferences();
                    }
                    jump(new LatLng(view.latitude(), view.longitude()), view.zoom());
                });
                case 11 -> library.favorites(this::showRegionByCode);
                case 12 -> {
                    if (overlay != null) map.snapshot(bitmap -> library.preview(bitmap, levelText.getText().toString(),
                        scaleText.getText().toString(), southSea));
                }
            }
            return true;
        });
        menu.show();
    }

    // Fit around fixed controls. In portrait, the selected-region card and
    // legend are below the map. In a short landscape window they sit to its left.
    private void fitOverview(LatLngBounds bounds, boolean detail, boolean taiwan) {
        int w = mapView.getWidth(), h = mapView.getHeight();
        int top = Math.min(header.getBottom() + dp(detail ? 23 : 8), h / 3);
        int left, right, bottom;
        if (w > h) {
            left = Math.min(header.getLeft() + dp(detail ? 222 : 123), w * 42 / 100);
            right = Math.min(w - shortcuts.getLeft() + dp(16), w / 4);
            bottom = Math.min(h - footer.getBottom() + dp(12), h / 5);
        } else {
            left = dp(taiwan ? 56 : detail ? 30 : 16);
            right = dp(detail ? 56 : 24);
            int reserve = detail ? h - footer.getBottom() + dp(taiwan ? 243 : 207)
                : h - shortcuts.getTop() + dp(8);
            bottom = Math.min(reserve, h * (detail ? 53 : 36) / 100);
        }
        map.animateCamera(CameraUpdateFactory.newLatLngBounds(bounds, left, top, right, bottom), 390);
    }

    private void jump(LatLng coordinate, double zoom) {
        if (map == null) return;
        dismissRegion();
        setMapPoint(null);
        map.animateCamera(CameraUpdateFactory.newLatLngZoom(coordinate, zoom), 390);
    }

    private void setMapPoint(LatLng point) {
        if (point == null && selectedMapPoint == null) return;
        selectedMapPoint = point;
        if (overlay != null) overlay.setMapPoint(point);
        mapPointPanel.setVisibility(point == null ? View.GONE : View.VISIBLE);
    }

    private void dismissRegion() {
        selectionChange++;
        selected = null;
        selectedShape = null;
        selectedBySearch = false;
        nearbyJunction = null;
        activeJunction = null;
        if (overlay != null) {
            overlay.clearSelection();
            overlay.junction(null);
        }
        detailPanel.setVisibility(View.GONE);
    }

    private void refreshLegend() {
        String caption;
        if (frame.levels().isEmpty()) {
            caption = preferences.layer() == MapPreferences.HIDDEN ? "界线已隐藏" : "离线地图";
            levelText.setTextColor(MUTED);
        } else {
            var rows = new ArrayList<String>();
            for (int parent : frame.parents())
                if (!frame.levels().contains(parent)) rows.add(MapPreferences.LEVELS[parent]);
            var current = new ArrayList<String>();
            for (int level : frame.levels()) current.add(MapPreferences.LEVELS[level] + "界线");
            if (current.size() == 1) rows.add(current.get(0));
            caption = current.size() == 1 ? String.join(" · ", rows) : String.join("\n", current);
            if (frame.focusName() != null) caption += "\n仅显示" + frame.focusName();
            levelText.setTextColor(BoundaryOverlay.COLORS[frame.levels().get(0)]);
        }
        if ((centerRanks & 1) != 0) caption += "\n◎ 省级行政中心";
        if ((centerRanks & 2) != 0) caption += "\n○ 地级行政中心";
        levelText.setText(caption);
    }

    private void toggleHeldNames(boolean show) {
        if (heldNames == show) return;
        heldNames = show;
        requestFrame(true);
    }

    private void chooseLayer() {
        String[] choices = SettingsActivity.layerChoices(preferences.townships());
        new AlertDialog.Builder(this).setTitle("界线层级")
            .setSingleChoiceItems(choices, preferences.layer() + 2, (dialog, index) -> {
                getPreferences(0).edit().putInt("layer", index - 2).apply();
                syncPreferences();
                dialog.dismiss();
            }).setNegativeButton("取消", null).show();
    }

    private void syncPreferences() {
        MapPreferences latest = MapPreferences.read(getPreferences(0));
        if (latest.equals(preferences)) return;
        preferences = latest;
        namesButton.setVisibility(latest.names() ? View.GONE : View.VISIBLE);
        if (overlay != null) overlay.applyAppearance(latest);
        syncStyle();
        requestFrame(true);
    }

    private void search() {
        if (regions != null) library.search(worker, regions, this::showRegion);
    }

    private void presentRegion(RegionStore.Region region, Feature shape, boolean searched) {
        selected = region;
        selectedShape = shape;
        selectedBySearch = searched;
        if (overlay != null) overlay.select(shape);
        details.setText(region.name() + "\n" + region.subtitle());
        detailPanel.setVisibility(View.VISIBLE);
    }

    private void showRegionByCode(String code) {
        if (regions == null) return;
        worker.execute(() -> {
            RegionStore.Region region = regions.find(code);
            runOnUiThread(() -> {
                if (!isDestroyed() && region != null) showRegion(region);
            });
        });
    }

    private void showRegion(RegionStore.Region region) {
        if (map == null) return;
        if (preferences.layer() == MapPreferences.HIDDEN || (region.level() == 3 && !preferences.townships())) {
            getPreferences(0).edit().putInt("layer", MapPreferences.AUTO).putBoolean("townships", true).apply();
            syncPreferences();
        }
        double zoom = switch (region.level()) {
            case 0 -> 6.9;
            case 1, 6 -> 8.75;
            case 2, 4, 5 -> 10.6;
            default -> 12.35;
        };
        if (region.level() == 0 || "460300".equals(region.code())
            || "460302".equals(region.code()) || "460303".equals(region.code())) {
            dismissRegion();
            setMapPoint(null);
            LatLngBounds fit = region.extent();
            // Also fit Dongsha on Hainan/Sansha overviews, without changing
            // Guangdong geometry, administrative membership or hit testing.
            if ("460000".equals(region.code()) || "460300".equals(region.code()))
                fit = fit.union(SouthSeaInset.ISLANDS);
            fitOverview(fit, true, "710000".equals(region.code()));
        } else {
            jump(region.anchor(), zoom);
        }
        int generation = ++selectionChange;
        boolean clips = preferences.parent();
        worker.execute(() -> {
            Feature shape = regions.shape(region, clips);
            runOnUiThread(() -> {
                if (!isDestroyed() && generation == selectionChange) presentRegion(region, shape, true);
            });
        });
    }

    private void openRegionMenu(View anchor) {
        RegionStore.Region region = selected;
        if (region == null) return;
        PopupMenu menu = new PopupMenu(this, anchor);
        menu.getMenu().add(0, 1, 0, "详细信息");
        menu.getMenu().add(0, 2, 1, library.isFavorite(region.code()) ? "取消收藏区划" : "收藏此区划");
        if (!region.parent().isEmpty()) menu.getMenu().add(0, 3, 2, "查看上一级");
        menu.getMenu().add(0, 4, 3, region.level() == 2 || region.level() == 6 ? "街镇覆盖" : "查看下辖区划");
        menu.getMenu().add(0, 5, 4, focusShape == null ? "专注着色" : "退出专注着色");
        if (nearbyJunction != null) menu.getMenu().add(0, 6, 5, "查看交界");
        menu.setOnMenuItemClickListener(item -> {
            switch (item.getItemId()) {
                case 1 -> startActivity(EncyclopediaActivity.intent(this, region, preferences.encyclopedia()));
                case 2 -> library.toggleFavorite(region);
                case 3 -> showRegionByCode(region.parent());
                case 4 -> worker.execute(() -> {
                    List<RegionStore.Region> children = regions.children(region.code());
                    runOnUiThread(() -> {
                        if (!isDestroyed()) library.children(region, children, this::showRegion);
                    });
                });
                case 5 -> {
                    focusShape = focusShape == null ? selectedShape : null;
                    if (overlay != null) overlay.focus(focusShape);
                    dismissRegion();
                }
                case 6 -> {
                    activeJunction = nearbyJunction;
                    if (overlay != null) {
                        overlay.clearSelection();
                        overlay.junction(activeJunction);
                    }
                    details.setText(region.name() + " · " + activeJunction.other().name() + "\n交界范围");
                }
            }
            return true;
        });
        menu.show();
    }

    private void refreshMeasurement() {
        if (overlay == null) return;
        overlay.setMeasurement(measurePoints);
        measurePanel.setVisibility(View.VISIBLE);
        reset.setVisibility(measurePoints.isEmpty() ? View.GONE : View.VISIBLE);
        String result = switch (measurePoints.size()) {
            case 0 -> "点选测距起点";
            case 1 -> "点选测距终点";
            default -> "直线距离  " + distance(measurePoints.get(0).distanceTo(measurePoints.get(1)));
        };
        measureText.setText(result);
    }

    private void endMeasurement() {
        measuring = false;
        measurePoints.clear();
        if (overlay != null) overlay.setMeasurement(measurePoints);
        measurePanel.setVisibility(View.GONE);
    }

    private void updateScale(LatLngBounds visible) {
        if (map == null || mapView.getWidth() < rulerPixels + 2) return;
        float x = mapView.getWidth() / 2f;
        float y = mapView.getHeight() / 2f;
        float half = rulerPixels / 2f;
        LatLng left = map.getProjection().fromScreenLocation(new PointF(x - half, y));
        LatLng right = map.getProjection().fromScreenLocation(new PointF(x + half, y));
        double meters = left.distanceTo(right);
        if (!Double.isFinite(meters) || meters <= 0) return;
        if (overlay != null) {
            boolean taiwan = visible.contains(TAIWAN)
                && viewFraction(TAIWAN) >= .22;
            boolean country = visible.contains(MAINLAND_AND_HAINAN) && viewFraction(NATIONAL_VIEW) >= .42;
            overlay.updateIslandLabels(meters * getResources().getDisplayMetrics().density / rulerPixels,
                meters, taiwan, country);
        }
        boolean kilometers = meters >= 1000;
        double length = kilometers ? meters / 1000 : meters;
        scaleNumber.setMaximumFractionDigits(length < 10 ? 2 : length < 100 ? 1 : 0);
        String value = scaleNumber.format(length) + (kilometers ? " km" : " m");
        if (!value.contentEquals(scaleText.getText())) {
            scaleText.setText(value);
            scale.setContentDescription("比例尺，" + value + "，点击校准");
        }
    }

    private void calibrate() {
        if (overlay == null) return;
        LinearLayout controls = new LinearLayout(this);
        controls.setOrientation(LinearLayout.VERTICAL);
        controls.setPadding(dp(23), dp(8), dp(23), dp(10));
        controls.addView(label("用实体尺量两端刻线，拖动滑块，让它们相距 1 厘米。", 14, MUTED));
        Ruler preview = new Ruler();
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(rulerPixels + 2 * dp(1), dp(26));
        params.topMargin = dp(12);
        controls.addView(preview, params);
        SeekBar slider = new SeekBar(this);
        int minimum = Math.max(16, Math.round(defaultRulerPixels * .5f));
        slider.setMax(Math.round(defaultRulerPixels * 1.65f) - minimum);
        slider.setProgress(rulerPixels - minimum);
        slider.setContentDescription("比例尺刻线长度");
        slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar bar, int progress, boolean user) {
                params.width = minimum + progress + 2 * dp(1);
                preview.setLayoutParams(params);
            }
            @Override public void onStartTrackingTouch(SeekBar bar) {}
            @Override public void onStopTrackingTouch(SeekBar bar) {}
        });
        controls.addView(slider);
        new AlertDialog.Builder(this).setTitle("比例尺校准").setView(controls)
            .setNegativeButton("取消", null)
            .setNeutralButton("恢复估算值", (dialog, which) -> saveRuler(Math.round(defaultRulerPixels)))
            .setPositiveButton("完成", (dialog, which) -> saveRuler(minimum + slider.getProgress())).show();
    }

    private void saveRuler(int width) {
        rulerPixels = width;
        getPreferences(0).edit().putInt("ruler-pixels", width).apply();
        ruler.getLayoutParams().width = width + 2 * dp(1);
        ruler.requestLayout();
        if (map != null) updateScale(map.getProjection().getVisibleRegion().latLngBounds);
    }

    private void locate() {
        if (!locationGranted()) {
            requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION}, LOCATION_REQUEST);
            return;
        }
        followingOnce = true;
        if (overlay != null) startLocation();
    }

    private boolean locationGranted() {
        return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
            || checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    private void startLocation() {
        if (!resumed) return;
        String provider = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
            ? LocationManager.GPS_PROVIDER : LocationManager.NETWORK_PROVIDER;
        try {
            if (!locationManager.isProviderEnabled(provider)) {
                if (followingOnce) showNotice("定位服务当前不可用");
                followingOnce = false;
                return;
            }
            Location previous = locationManager.getLastKnownLocation(provider);
            if (previous != null && System.currentTimeMillis() - previous.getTime() < 120_000) updateLocation(previous);
            if (followingOnce) showNotice("正在获取当前位置…");
            if (!requestingLocation) {
                locationManager.requestLocationUpdates(provider, 1600, 4f, locationListener);
                requestingLocation = true;
            }
        } catch (SecurityException | IllegalArgumentException error) {
            if (followingOnce) showNotice("定位服务当前不可用");
            followingOnce = false;
        }
    }

    private void updateLocation(Location position) {
        LatLng coordinate = new LatLng(position.getLatitude(), position.getLongitude());
        pinnedLocation = coordinate;
        latestLocation = position;
        if (overlay != null) overlay.setLocation(coordinate);
        if (!followingOnce) return;
        followingOnce = false;
        if (map == null) return;
        jump(coordinate, Math.max(13.2, map.getCameraPosition().zoom));
        showNotice(null);
    }

    private boolean locationDetails(LatLng coordinate) {
        if (pinnedLocation == null || latestLocation == null) return false;
        PointF tap = map.getProjection().toScreenLocation(coordinate);
        PointF dot = map.getProjection().toScreenLocation(pinnedLocation);
        if (Math.hypot(tap.x - dot.x, tap.y - dot.y) > dp(24)) return false;
        Location fix = latestLocation;
        LatLng point = pinnedLocation;
        worker.execute(() -> {
            RegionStore.Region area = regions.at(point,
                java.util.Arrays.asList(0, 1, 2, 3, 4, 5, 6, 7), true, null);
            runOnUiThread(() -> {
                if (isDestroyed()) return;
                String text = area == null ? "" : area.name() + "\n" + area.parents() + "\n\n";
                text += fix.hasAccuracy() ? "定位精度约 " + distance(fix.getAccuracy()) : "位置已更新";
                new AlertDialog.Builder(this).setTitle("当前位置").setMessage(text)
                    .setPositiveButton("完成", null).show();
            });
        });
        return true;
    }

    @Override public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(request, permissions, results);
        if (request != LOCATION_REQUEST) return;
        if (locationGranted()) {
            followingOnce = true;
            if (overlay != null) startLocation();
        } else {
            showNotice("未授权定位，仍可离线浏览");
        }
    }

    private void showNotice(String text) {
        notice.setText(text);
        notice.setVisibility(text == null ? View.GONE : View.VISIBLE);
    }

    private void showSources() {
        startActivity(new Intent(this, SettingsActivity.class).putExtra("sources", true));
    }

    private static String distance(double meters) {
        if (meters >= 1000) {
            double kilometers = meters / 1000;
            return String.format(java.util.Locale.SIMPLIFIED_CHINESE,
                kilometers < 10 ? "%.2f 公里" : kilometers < 100 ? "%.1f 公里" : "%.0f 公里", kilometers);
        }
        return Math.round(meters) + " 米";
    }

    private LinearLayout card(boolean vertical) {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(vertical ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
        layout.setPadding(dp(13), dp(8), dp(13), dp(8));
        layout.setBackground(surface(PAPER, 16));
        layout.setElevation(dp(3));
        return layout;
    }

    private void addCardText(LinearLayout container, TextView content) {
        content.setPadding(dp(12), dp(8), dp(12), dp(8));
        content.setBackground(surface(PAPER, 12));
        content.setElevation(dp(2));
        addBottom(container, content);
    }

    private void addBottom(LinearLayout container, View content) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-2, -2);
        params.topMargin = dp(7);
        container.addView(content, params);
    }

    private TextView label(String text, int size, int color) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextSize(size);
        view.setTextColor(color);
        return view;
    }

    private TextView button(String caption, View.OnClickListener listener) {
        TextView control = label(caption, 14, TEAL);
        control.setGravity(Gravity.CENTER);
        control.setMinWidth(dp(56));
        control.setMinHeight(dp(46));
        control.setPadding(dp(10), 0, dp(10), 0);
        control.setTypeface(null, Typeface.BOLD);
        control.setBackground(new RippleDrawable(ColorStateList.valueOf(0x36076b63), surface(PAPER, 15), null));
        control.setElevation(dp(2));
        control.setOnClickListener(listener);
        return control;
    }

    private GradientDrawable surface(int color, int radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        shape.setCornerRadius(dp(radius));
        shape.setStroke(dp(1), 0x22426557);
        return shape;
    }

    private int dp(float value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private final class Ruler extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

        Ruler() {
            super(MapActivity.this);
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            paint.setColor(TEAL);
            paint.setStrokeWidth(Math.max(1, dp(1.3f)));
        }

        @Override protected void onDraw(Canvas canvas) {
            float left = dp(1);
            float right = getWidth() - dp(1);
            float y = getHeight() / 2f + dp(2);
            canvas.drawLine(left, y, right, y, paint);
            canvas.drawLine(left, y - dp(5), left, y, paint);
            canvas.drawLine(right, y - dp(5), right, y, paint);
        }
    }

    @Override protected void onStart() { super.onStart(); mapView.onStart(); }
    @Override protected void onResume() {
        super.onResume();
        resumed = true;
        mapView.onResume();
        syncPreferences();
        if (overlay != null && locationGranted()) startLocation();
    }
    @Override protected void onPause() {
        resumed = false;
        if (requestingLocation) locationManager.removeUpdates(locationListener);
        requestingLocation = false;
        mapView.onPause();
        super.onPause();
    }
    @Override protected void onStop() { mapView.onStop(); super.onStop(); }
    @Override public void onLowMemory() { super.onLowMemory(); mapView.onLowMemory(); }
    @Override protected void onSaveInstanceState(Bundle state) {
        if (selectedMapPoint != null) {
            state.putDouble(MAP_POINT_LATITUDE, selectedMapPoint.getLatitude());
            state.putDouble(MAP_POINT_LONGITUDE, selectedMapPoint.getLongitude());
        }
        mapView.onSaveInstanceState(state);
        super.onSaveInstanceState(state);
    }
    @Override protected void onDestroy() {
        if (regions != null) worker.execute(regions::close);
        worker.shutdown();
        mapView.onDestroy();
        super.onDestroy();
    }
    @Override public void onBackPressed() {
        if (measuring) endMeasurement();
        else if (selectedMapPoint != null) setMapPoint(null);
        else if (detailPanel.getVisibility() == View.VISIBLE) dismissRegion();
        else if (focusShape != null) {
            focusShape = null;
            if (overlay != null) overlay.focus(null);
        }
        else super.onBackPressed();
    }
}

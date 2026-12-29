package org.jietu.android;

import android.graphics.Color;
import android.graphics.drawable.Drawable;

import org.maplibre.android.geometry.LatLng;
import org.maplibre.android.maps.Style;
import org.maplibre.android.style.expressions.Expression;
import org.maplibre.android.style.layers.BackgroundLayer;
import org.maplibre.android.geometry.LatLngBounds;
import org.maplibre.android.style.layers.CircleLayer;
import org.maplibre.android.style.layers.FillLayer;
import org.maplibre.android.style.layers.LineLayer;
import org.maplibre.android.style.layers.SymbolLayer;
import org.maplibre.android.style.sources.GeoJsonOptions;
import org.maplibre.android.style.sources.GeoJsonSource;
import org.maplibre.geojson.Feature;
import org.maplibre.geojson.FeatureCollection;
import org.maplibre.geojson.LineString;
import org.maplibre.geojson.Point;

import java.util.ArrayList;
import java.util.BitSet;
import java.util.List;
import java.util.Set;

import static org.maplibre.android.style.expressions.Expression.*;
import static org.maplibre.android.style.layers.Property.*;
import static org.maplibre.android.style.layers.PropertyFactory.*;

final class BoundaryOverlay {
    static final int[] COLORS = {0xff6646a5, 0xff0b6259, 0xff154e94, 0xff9a411d,
        0xff154e94, 0xff154e94, 0xff0b6259, 0xff9a411d};
    private static final int[] FILLS = {
        0xffe8ab58, 0xff79bba9, 0xffd884ae, 0xff7bade0,
        0xffdf926e, 0xffb1a7db, 0xff9ac481, 0xffafc0dc
    };
    private static final int GOLD = 0xffcf5417;
    private final GeoJsonSource edges = source("jietu-lines");
    private final GeoJsonSource areas = source("jietu-regions");
    private final GeoJsonSource names = source("jietu-labels");
    private final Style style;
    private final GeoJsonSource selection = new GeoJsonSource("selected-region");
    private final GeoJsonSource focused = new GeoJsonSource("focused-region");
    private final GeoJsonSource shared = new GeoJsonSource("junction");
    private final GeoJsonSource measurement = new GeoJsonSource("measurement");
    private final GeoJsonSource location = new GeoJsonSource("my-location");
    private final GeoJsonSource mapPoint = new GeoJsonSource("selected-map-point");
    private static final String[] BASE_LABELS = {"places_subplace", "places_locality"};
    private final BackgroundLayer overview = new BackgroundLayer("jietu-overview");
    private boolean overviewVisible;
    private static final String[][] BASE_KINDS = {{"neighbourhood", "macrohood"}, {"locality"}};

    private record Island(String name, double lon, double lat, int min, int max, int side, int rank, boolean northwest) {}
    private final List<Island> islands = new ArrayList<>();
    private final GeoJsonSource offshore = new GeoJsonSource("offshore-labels");
    // The first two flags control label layout, not island visibility.
    private static final int SITE_BITS = 2;
    private BitSet previousSubset;
    private final BitSet nextSubset = new BitSet();
    private boolean hideOffshore;
    private double metersPerPoint, calibratedMeters;

    BoundaryOverlay(Style style, Drawable mapPin, String placeLabels) {
        this.style = style;
        // Above the basemap but below all JieTu layers, including the location dot.
        style.addLayer(overview.withProperties(visibility(NONE), backgroundColor(0xffedf4fc)));
        style.addSource(edges);
        style.addSource(offshore);
        try {
            var records = new org.json.JSONArray(placeLabels);
            for (int i = 0; i < records.length(); i++) {
                var site = records.getJSONObject(i);
                islands.add(new Island(site.getString("name"), site.getDouble("lon"),
                    site.getDouble("lat"), site.getInt("minimum"), site.getInt("maximum"), site.getInt("side"), site.optInt("rank"),
                    "northwest".equals(site.optString("placement"))));
            }
        } catch (org.json.JSONException error) {
            throw new IllegalArgumentException("Invalid bundled place names", error);
        }
        style.addSource(areas);
        style.addSource(names);
        style.addSource(selection);
        style.addSource(focused);
        style.addSource(shared);
        style.addSource(measurement);
        style.addSource(location);
        style.addSource(mapPoint);

        Expression.Stop[] palette = new Expression.Stop[FILLS.length];
        for (int i = 0; i < palette.length; i++) palette[i] = stop(i, color(FILLS[i]));
        style.addLayer(new FillLayer("area-color", areas.getId())
            .withProperties(fillColor(match(get("color"), color(FILLS[0]), palette)), fillOpacity(0f)));
        style.addLayer(new FillLayer("selection-fill", selection.getId())
            .withProperties(fillColor(GOLD), fillOpacity(.24f)));
        style.addLayer(new FillLayer("focus-fill", focused.getId())
            .withProperties(fillColor(0xffe19737), fillOpacity(.40f)));

        for (int pass = 0; pass < 2; pass++) {
            Expression role = eq(get("secondary"), literal(pass == 1));
            style.addLayer(new LineLayer("edge-glow-" + pass, edges.getId())
                .withFilter(role)
                .withProperties(lineCap(LINE_CAP_ROUND), lineJoin(LINE_JOIN_ROUND)));
            style.addLayer(new LineLayer("edge-" + pass, edges.getId())
                .withFilter(role)
                .withProperties(lineCap(LINE_CAP_ROUND), lineJoin(LINE_JOIN_ROUND)));
        }
        style.addLayer(new LineLayer("selection-edge", selection.getId())
            .withProperties(lineColor(GOLD), lineWidth(2.8f)));
        style.addLayer(new FillLayer("junction-areas", shared.getId())
            .withFilter(eq(geometryType(), literal("Polygon")))
            .withProperties(fillColor(switchCase(eq(get("side"), literal(1)), color(0xffeb902a), color(0xff31a7b4))),
                fillOpacity(.42f)));
        style.addLayer(new LineLayer("junction-edge", shared.getId())
            .withFilter(eq(geometryType(), literal("LineString")))
            .withProperties(lineColor(0xfff54c00), lineWidth(5f), lineCap(LINE_CAP_ROUND)));

        style.addLayer(new CircleLayer("center-rings", offshore.getId())
            .withFilter(gt(get("rank"),literal(0)))
            .withProperties(circleColor(Color.WHITE), circleStrokeColor(0xff143c60), circleStrokeWidth(1.25f),
                circleRadius(switchCase(eq(get("rank"),literal(1)),literal(3.8f),literal(2.6f)))));
        style.addLayer(new CircleLayer("center-core", offshore.getId())
            .withFilter(eq(get("rank"),literal(1)))
            .withProperties(circleRadius(1.8f), circleColor(0xff143c60)));
        style.addLayer(new SymbolLayer("offshore-names", offshore.getId())
            .withProperties(textField(get("name")), textFont(new String[]{"Noto Sans Medium"}),
                textSize(11f), textColor(0xff143c60), textHaloColor(Color.WHITE), textHaloWidth(1.5f),
                textAnchor(get("anchor")), textRadialOffset(.9f), textMaxWidth(18f), textPadding(1f)));
        style.addLayer(new SymbolLayer("area-names", names.getId())
            .withProperties(textField(get("name")), textFont(new String[]{"Noto Sans Medium"}),
                textSize(13f), textHaloWidth(1.6f), textPadding(3f)));
        style.addLayer(new SymbolLayer("junction-names", shared.getId())
            .withFilter(eq(geometryType(), literal("Point")))
            .withProperties(textField(get("name")), textFont(new String[]{"Noto Sans Medium"}), textSize(13f),
                textColor(0xff143936), textHaloColor(Color.WHITE), textHaloWidth(2f), textAllowOverlap(true)));

        style.addLayer(new LineLayer("distance-line", measurement.getId())
            .withFilter(eq(geometryType(), literal("LineString")))
            .withProperties(lineColor(GOLD), lineWidth(3.2f), lineCap(LINE_CAP_ROUND)));
        style.addLayer(new CircleLayer("distance-marks", measurement.getId())
            .withFilter(eq(geometryType(), literal("Point")))
            .withProperties(circleRadius(11f), circleColor(GOLD), circleStrokeColor(Color.WHITE), circleStrokeWidth(1.8f)));
        style.addLayer(new SymbolLayer("distance-letters", measurement.getId())
            .withFilter(eq(geometryType(), literal("Point")))
            .withProperties(textField(get("letter")), textFont(new String[]{"Noto Sans Medium"}),
                textSize(12f), textColor(Color.WHITE), textAllowOverlap(true), textIgnorePlacement(true)));
        style.addLayer(new CircleLayer("position", location.getId())
            .withProperties(circleRadius(7f), circleColor(0xff148dff), circleStrokeWidth(2.5f),
                            circleStrokeColor(Color.WHITE)));
        style.addImage("map-pin", mapPin);
        style.addLayer(new SymbolLayer("map-point-pin", mapPoint.getId())
            .withProperties(iconImage("map-pin"), iconAnchor(ICON_ANCHOR_BOTTOM),
                iconAllowOverlap(true), iconIgnorePlacement(true)));
    }

    private static GeoJsonSource source(String id) {
        return new GeoJsonSource(id, new GeoJsonOptions().withMaxZoom(17).withTolerance(.25f).withBuffer(96));
    }

    void render(RegionStore.Frame frame, MapPreferences options) {
        edges.setGeoJson(frame.lines());
        areas.setGeoJson(frame.regions());
        names.setGeoJson(frame.names());
        applyAppearance(options);
        deduplicateNames(frame.labelNames());
        hideOffshore = frame.levels().isEmpty() || frame.focusParent() != null;
        updateIslandLabels(metersPerPoint, calibratedMeters);
    }

    // Name anchors are never exposed to the point picker or distance tool.
    void updateIslandLabels(double scale, double rulerDistance) {
        metersPerPoint = scale;
        calibratedMeters = rulerDistance;
        nextSubset.clear();
        nextSubset.set(0, rulerDistance < 40_000);
        nextSubset.set(1, scale > 2300);
        if (!hideOffshore && scale > 0) {
            for (int i = 0; i < islands.size(); i++) {
                Island point = islands.get(i);
                if (scale >= point.min && scale <= point.max) nextSubset.set(SITE_BITS + i);
            }
        }
        if (nextSubset.equals(previousSubset)) return;
        previousSubset = (BitSet) nextSubset.clone();
        List<Feature> names = new ArrayList<>();
        for (int i = 0; i < islands.size(); i++) {
            if (!nextSubset.get(SITE_BITS + i)) continue;
            Island site = islands.get(i);
            Feature mark = Feature.fromGeometry(Point.fromLngLat(site.lon, site.lat));
            String name = site.name.equals("黄岩岛") && rulerDistance < 40_000 ? "黄岩岛（民主礁）" : site.name;
            mark.addStringProperty("name", name);
            mark.addNumberProperty("rank", site.rank);
            String anchor = site.side > 0 ? "left" : "right";
            if (scale > 2300) {
                anchor = switch (site.name) {
                    case "赤尾屿", "中沙群岛" -> "bottom-left";
                    case "钓鱼岛", "黄岩岛" -> "top-left";
                    default -> anchor;
                };
            }
            if (site.rank != 0) {
                anchor = switch (site.name) {
                    case "台北市" -> "bottom-left";
                    case "新北市" -> "bottom-right";
                    case "桃园市" -> "top-right";
                    default -> anchor;
                };
            }
            if (site.northwest) anchor = "bottom-right";
            mark.addStringProperty("anchor",anchor);
            names.add(mark);
        }
        offshore.setGeoJson(FeatureCollection.fromFeatures(names));
    }

    int centerRanks(LatLngBounds visible) {
        int result = 0;
        if (hideOffshore || previousSubset == null) return result;
        for (int i = 0; i < islands.size(); i++) {
            Island point = islands.get(i);
            if (point.rank != 0 && previousSubset.get(SITE_BITS + i)
                && visible.getLatNorth() >= point.lat && visible.getLatSouth() <= point.lat
                && visible.getLonWest() <= point.lon && visible.getLonEast() >= point.lon)
                result |= point.rank;
        }
        return result;
    }

    void showOverview(boolean visible) {
        if (visible == overviewVisible) return;
        overviewVisible = visible;
        overview.setProperties(visibility(visible ? VISIBLE : NONE));
    }

    void applyAppearance(MapPreferences options) {
        boolean dark = options.theme() == 2;
        overview.setProperties(backgroundColor(dark ? 0xff172940 : 0xffedf4fc));
        Expression.Stop[] palette = new Expression.Stop[COLORS.length];
        for (int i = 0; i < palette.length; i++) palette[i] = stop(i, color(tint(i, dark, options.contrast())));
        Expression edgeColor = match(get("level"), color(COLORS[0]), palette);
        int halo = dark ? 0xff1b2631 : 0xfffcfdf9;
        for (int pass = 0; pass < 2; pass++) {
            float width = (pass == 0 ? 2.8f : 2.05f) + (options.bold() ? 1.5f : 0)
                + (options.contrast() ? .35f : 0);
            Float[] dash = pass == 0 || options.line() == 0 ? new Float[]{1f, 0f}
                : options.line() == 1 ? new Float[]{.08f, 1.7f} : new Float[]{2.3f, 1.55f};
            style.getLayer("edge-" + pass).setProperties(lineColor(edgeColor), lineWidth(width), lineDasharray(dash));
            style.getLayer("edge-glow-" + pass).setProperties(lineColor(halo), lineWidth(width + 1.6f),
                lineDasharray(dash));
        }
        style.getLayer("area-color").setProperties(fillOpacity(options.fill() ? 1 - options.transparency() : 0f));
        style.getLayer("area-names").setProperties(textColor(options.contrast() ? color(dark ? Color.WHITE : Color.BLACK)
                : edgeColor), textHaloColor(halo), textHaloWidth(options.contrast() ? 2.2f : 1.6f),
            textPadding(new float[]{23, 11, 3}[options.density()]));
    }

    private void deduplicateNames(Set<String> displayed) {
        Expression known = literal(displayed.toArray(new String[0]));
        for (int i = 0; i < BASE_LABELS.length; i++) {
            SymbolLayer layer = style.getLayerAs(BASE_LABELS[i]);
            if (layer == null) continue;
            Expression kinds = in(get("kind"), literal(BASE_KINDS[i]));
            layer.setFilter(displayed.isEmpty() ? kinds : all(kinds,
                not(in(coalesce(get("name:zh-Hans"), get("name"), literal("")), known)),
                not(in(coalesce(get("name"), literal("")), known))));
        }
    }

    static int tint(int level, boolean dark, boolean contrast) {
        int original = COLORS[level];
        if (dark) {
            return Color.rgb((Color.red(original) + 255) / 2, (Color.green(original) + 255) / 2,
                (Color.blue(original) + 255) / 2);
        }
        return contrast ? Color.rgb(Color.red(original) / 2, Color.green(original) / 2,
            Color.blue(original) / 2) : original;
    }

    static int areaTint(int index) { return FILLS[index]; }

    void select(Feature region) {
        if (region == null) clearSelection();
        else selection.setGeoJson(region);
    }

    void clearSelection() {
        selection.setGeoJson(FeatureCollection.fromFeatures(new Feature[0]));
    }

    void focus(Feature region) {
        if (region == null) focused.setGeoJson(FeatureCollection.fromFeatures(new Feature[0]));
        else focused.setGeoJson(region);
    }

    void junction(RegionStore.Junction value) {
        shared.setGeoJson(value == null ? FeatureCollection.fromFeatures(new Feature[0]) : value.highlights());
    }

    void setMeasurement(List<LatLng> coordinates) {
        List<Feature> marks = new ArrayList<>();
        List<Point> path = new ArrayList<>();
        for (int i = 0; i < coordinates.size(); i++) {
            Point point = point(coordinates.get(i));
            path.add(point);
            Feature marker = Feature.fromGeometry(point);
            marker.addStringProperty("letter", i == 0 ? "A" : "B");
            marks.add(marker);
        }
        if (path.size() == 2) marks.add(Feature.fromGeometry(LineString.fromLngLats(path)));
        measurement.setGeoJson(FeatureCollection.fromFeatures(marks));
    }

    void setLocation(LatLng coordinate) {
        location.setGeoJson(Feature.fromGeometry(point(coordinate)));
    }

    void setMapPoint(LatLng coordinate) {
        if (coordinate == null) mapPoint.setGeoJson(FeatureCollection.fromFeatures(new Feature[0]));
        else mapPoint.setGeoJson(Feature.fromGeometry(point(coordinate)));
    }

    private static Point point(LatLng coordinate) {
        return Point.fromLngLat(coordinate.getLongitude(), coordinate.getLatitude());
    }

}

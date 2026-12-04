package org.jietu.android;

import android.graphics.Color;
import android.graphics.drawable.Drawable;

import org.maplibre.android.geometry.LatLng;
import org.maplibre.android.maps.Style;
import org.maplibre.android.style.expressions.Expression;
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
    private static final String[] BASE_LABELS = {"places_subplace", "places_region", "places_locality"};
    private static final String[][] BASE_KINDS = {{"neighbourhood", "macrohood"}, {"region"}, {"locality"}};

    BoundaryOverlay(Style style, Drawable mapPin) {
        this.style = style;
        style.addSource(edges);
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
    }

    void applyAppearance(MapPreferences options) {
        boolean dark = options.theme() == 2;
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

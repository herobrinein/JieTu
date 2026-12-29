package org.jietu.android;

import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;

import org.maplibre.android.geometry.LatLng;
import org.maplibre.android.geometry.LatLngBounds;
import org.maplibre.geojson.Feature;
import org.maplibre.geojson.FeatureCollection;
import org.maplibre.geojson.Geometry;
import org.maplibre.geojson.MultiLineString;
import org.maplibre.geojson.MultiPolygon;
import org.maplibre.geojson.Point;

import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

final class RegionStore implements AutoCloseable {
    private static final String FIELDS =
        "r.code,r.level,r.name,r.kind,r.parents,r.parent,r.official,r.lon,r.lat,"
        + "r.north,r.east,r.south,r.west,r.color";
    private static final String REGIONS = " FROM region r ";
    private static final String IN_VIEW = " FROM region r "
        + " WHERE r.west<=? AND r.east>=? AND r.south<=? AND r.north>=? ";
    private static final String STROKES = "SELECT s.path,s.inherited FROM stroke_extent e "
        + "JOIN stroke s ON s.id=e.id WHERE e.west<=? AND e.east>=? AND e.south<=? AND e.north>=? AND s.level=? ";
    private static final int[] PARENT_LEVEL = {-1, 0, 1, 2, 0, 0, 0, 6};
    private final SQLiteDatabase database;

    record Region(String code, int level, String name, String kind, String parents, String parent,
                  String official, LatLng anchor, LatLngBounds extent, int color) {
        String subtitle() {
            if (code.equals("810000") || code.equals("820000")) return "特别行政区 · 含海域";
            return parents.isEmpty() ? kind : parents + " · " + kind;
        }
        Point point() { return Point.fromLngLat(anchor.getLongitude(), anchor.getLatitude()); }
    }

    record Request(LatLngBounds window, LatLng center, double zoom, int level, MapPreferences options,
                   boolean protectedOverview) {}
    record Junction(Region other, FeatureCollection highlights) {}
    record Frame(List<Integer> levels, List<Integer> parents, String focusName, Region focusParent,
                 FeatureCollection lines, FeatureCollection regions, FeatureCollection names,
                 Set<String> labelNames) {
        boolean sameScope(Frame previous) {
            return previous != null && java.util.Objects.equals(focusParent, previous.focusParent)
                && levels.equals(previous.levels);
        }
    }

    RegionStore(File file) {
        database = SQLiteDatabase.openDatabase(file.getPath(), null,
            SQLiteDatabase.OPEN_READONLY | SQLiteDatabase.NO_LOCALIZED_COLLATORS);
    }

    Region find(String code) {
        try (Cursor rows = database.rawQuery("SELECT " + FIELDS + REGIONS + "WHERE code=?", new String[]{code})) {
            return rows.moveToFirst() ? read(rows) : null;
        }
    }

    List<Region> children(String parent) {
        return query("SELECT " + FIELDS + REGIONS + "WHERE parent=? ORDER BY level,code", new String[]{parent});
    }

    List<Region> search(String query) {
        String term = java.text.Normalizer.normalize(query.trim().toLowerCase(Locale.ROOT), java.text.Normalizer.Form.NFKD)
            .replaceAll("\\p{M}|\\s+", "");
        if (term.isEmpty()) return Collections.emptyList();
        return query("SELECT " + FIELDS + REGIONS
                + "WHERE instr(name,?)>0 OR instr(pinyin,?)>0 OR instr(code,?)=1 OR official=? "
                + "ORDER BY CASE WHEN name=? OR code=? OR official=? THEN 0 "
                + "WHEN instr(name,?)=1 OR instr(pinyin,?)=1 THEN 1 ELSE 2 END,level,code LIMIT 80",
            new String[]{term,term,term,term,term,term,term,term,term});
    }

    Region at(LatLng coordinate, List<Integer> levels, boolean clipped, Region parent) {
        double lon = coordinate.getLongitude();
        double lat = coordinate.getLatitude();
        LatLngBounds point = LatLngBounds.from(lat, lon, lat, lon);
        List<Integer> finestFirst = new ArrayList<>(levels);
        finestFirst.sort(Comparator.reverseOrder());
        for (int level : finestFirst) {
            for (Region region : inView(point, level, 50, parent)) {
                boolean inside = false;
                for (List<Point> ring : paths(outline(region, clipped), 1))
                    if (contains(ring, lon, lat)) inside = !inside;
                if (inside) return region;
            }
        }
        return null;
    }

    Feature shape(Region region, boolean clipped) {
        return feature(MultiPolygon.fromLngLats(polygons(outline(region, clipped), 1, null)), region);
    }

    Junction junction(Region region, LatLng near, double tolerance, boolean clipped, Region scope) {
        if (region.level == 0 || tolerance <= 0) return null;
        double lon = near.getLongitude();
        double lat = near.getLatitude();
        double longitudeMeters = 111320 * Math.max(.18, Math.cos(Math.toRadians(lat)));
        double x = tolerance / longitudeMeters;
        double y = tolerance / 111320;
        LatLngBounds box = LatLngBounds.from(lat + y, lon + x, lat - y, lon - x);
        List<List<Point>> source = paths(outline(region, clipped), 1);
        Set<Edge> nearby = new java.util.HashSet<>();
        for (List<Point> ring : source) {
            for (int i = 1; i < ring.size(); i++) {
                Point first = ring.get(i - 1), second = ring.get(i);
                if (segmentDistance(first, second, lon, lat, longitudeMeters) <= tolerance)
                    nearby.add(Edge.between(first, second));
            }
        }
        if (nearby.isEmpty()) return null;
        Junction best = null;
        double nearest = tolerance;
        for (Region other : inView(box, region.level, 30, scope)) {
            if (other.code.equals(region.code)) continue;
            List<List<Point>> joined = new ArrayList<>();
            double distance = tolerance;
            for (List<Point> ring : paths(outline(other, clipped), 1)) {
                for (int i = 1; i < ring.size(); i++) {
                    Point first = ring.get(i - 1), second = ring.get(i);
                    if (nearby.contains(Edge.between(first, second))) {
                        distance = Math.min(distance, segmentDistance(first, second, lon, lat, longitudeMeters));
                        joined.add(java.util.Arrays.asList(first, second));
                    }
                }
            }
            if (!joined.isEmpty() && distance <= nearest) {
                Feature first = shape(region, clipped);
                first.addNumberProperty("side", 1);
                Feature second = shape(other, clipped);
                second.addNumberProperty("side", 2);
                Feature border = Feature.fromGeometry(MultiLineString.fromLngLats(joined));
                best = new Junction(other, FeatureCollection.fromFeatures(new Feature[]{first, second, border,
                    feature(region.point(), region), feature(other.point(), other)}));
                nearest = distance;
            }
        }
        return best;
    }

    private record Edge(Point first, Point second) {
        static Edge between(Point a, Point b) {
            if (a.longitude() < b.longitude() || a.longitude() == b.longitude() && a.latitude() < b.latitude())
                return new Edge(a, b);
            return new Edge(b, a);
        }
    }

    private static double segmentDistance(Point a, Point b, double lon, double lat, double longitudeMeters) {
        double ax = (a.longitude() - lon) * longitudeMeters, ay = (a.latitude() - lat) * 111320;
        double dx = (b.longitude() - a.longitude()) * longitudeMeters, dy = (b.latitude() - a.latitude()) * 111320;
        double square = dx * dx + dy * dy;
        double t = square == 0 ? 0 : Math.min(1, Math.max(0, -(ax * dx + ay * dy) / square));
        return Math.hypot(ax + t * dx, ay + t * dy);
    }

    List<List<Point>> southSeaRings() {
        // Dongsha belongs to the Guangdong feature. Only include its own
        // offshore ring, never the much larger mainland coastline.
        var rings = paths(outline(find("460000"), false), 1);
        LatLngBounds dongsha = LatLngBounds.from(20.72, 116.74, 20.69, 116.70);
        for (var ring : paths(outline(find("440000"), false), 1)) {
            if (ring.stream().allMatch(p -> p.latitude() >= dongsha.getLatSouth()
                    && p.latitude() <= dongsha.getLatNorth() && p.longitude() >= dongsha.getLonWest()
                    && p.longitude() <= dongsha.getLonEast())) rings.add(ring);
        }
        return rings;
    }

    Frame load(Request request, boolean transientNames) {
        MapPreferences options = request.options;
        LatLngBounds bounds = request.window;
        Set<Integer> primary = new LinkedHashSet<>();
        if (request.level >= 0) {
            int mainland = request.level == 3 && !covered(bounds, 3) ? 2 : request.level;
            if (covered(bounds, mainland) || mainland == 0) primary.add(mainland);
            if (request.level >= 2) {
                if (covered(bounds, 4)) primary.add(4);
                if (covered(bounds, 5)) primary.add(5);
            }
            if (request.level >= 1) {
                if (request.level == 3 && covered(bounds, 7)) primary.add(7);
                else if (covered(bounds, 6)) primary.add(6);
            }
            if (primary.isEmpty() && covered(bounds, 0)) primary.add(0);
        }
        Region focus = options.parent() && options.center()
            ? at(request.center, new ArrayList<>(primary), true, null) : null;
        Region parent = focus == null ? null : find(focus.parent);
        if (parent != null) primary.retainAll(Collections.singleton(focus.level));

        Set<Integer> uppers = new LinkedHashSet<>();
        List<Feature> lines = new ArrayList<>();
        List<Feature> areas = new ArrayList<>();
        List<Feature> labels = new ArrayList<>();
        Set<String> names = new LinkedHashSet<>();
        int detail = request.zoom >= 8 ? 2 : request.zoom >= 5 ? 1 : 0;
        // Use the same pre-cut coastal paths as iOS/Web. Otherwise both
        // the mainland placeholder and the local perimeter would be painted.
        int coast = primary.contains(6) || primary.contains(7) ? 4
            : (primary.contains(4) ? 1 : 0) + (primary.contains(5) ? 2 : 0);
        for (int level : primary) {
            int upper = parent == null ? PARENT_LEVEL[level] : parent.level;
            if (upper == 1 && !covered(bounds, 1)) upper = 0;
            boolean stacked = options.parent() && upper >= 0;
            if (stacked) uppers.add(upper);
            if (parent == null || !scopedLines(parent, level, lines, request.zoom)) {
                if (parent == null) {
                    appendLayer(bounds, level, level >= 3 ? 2 : detail, stacked, level, lines, coast);
                    if (stacked) appendLayer(bounds, level >= 4 && level <= 6 ? -level : upper,
                        upper >= 3 || level == 4 || level == 5 ? 2 : detail, false, upper, lines, coast);
                } else {
                    addLine(lines, outline(parent, true), parent.level, false, 1);
                    for (Region child : children(parent.code)) {
                        if (child.level == level) addLine(lines, outline(child, true), level, true, 1);
                    }
                }
            }
            if (options.fill() || options.names() || transientNames) {
                int limit = request.zoom < 5 && level > 0 ? 240 : 600;
                for (Region region : inView(bounds, level, limit, parent)) {
                    int stride = request.zoom < 5 ? 10 : request.zoom < 8 ? 4 : 1;
                    if (options.fill()) {
                        List<List<List<Point>>> rings = polygons(outline(region, stacked), stride, bounds);
                        if (!rings.isEmpty()) areas.add(feature(MultiPolygon.fromLngLats(rings), region));
                    }
                    if (options.names() || transientNames) {
                        labels.add(feature(region.point(), region));
                        names.add(region.name);
                    }
                }
            }
        }
        // Keep land visible when the user hides lines in a protected overview.
        // These neutral fills are not pickable administrative regions.
        if (request.level < 0 && request.protectedOverview) {
            for (Region region : inView(bounds, 0, 40, null)) {
                var rings = polygons(outline(region, false), 6, bounds);
                if (!rings.isEmpty()) areas.add(feature(MultiPolygon.fromLngLats(rings), region));
            }
        }
        return new Frame(new ArrayList<>(primary), new ArrayList<>(uppers), parent == null ? null : parent.name, parent,
            FeatureCollection.fromFeatures(lines), FeatureCollection.fromFeatures(areas),
            FeatureCollection.fromFeatures(labels), names);
    }

    private boolean scopedLines(Region parent, int level, List<Feature> lines, double zoom) {
        try (Cursor rows = database.rawQuery("SELECT outline,strokes FROM scope WHERE parent=? AND level=?",
            new String[]{parent.code, Integer.toString(level)})) {
            if (!rows.moveToFirst()) return false;
            int stride = zoom < 6 ? 3 : 1;
            byte[] outline = rows.getBlob(0);
            addLine(lines, outline == null ? outline(parent, true) : outline, parent.level, false, stride);
            addLine(lines, rows.getBlob(1), level, true, stride);
            return true;
        }
    }

    private void appendLayer(LatLngBounds b, int source, int detail, boolean secondary, int level,
                             List<Feature> lines, int coast) {
        // Cropped sets only cover their own vicinity. Do not drop distant
        // provinces when a user manually selects a layer at a small scale.
        boolean useCoast = coast == 4
            ? b.getLonWest() >= 105 && b.getLonEast() <= 137 && b.getLatSouth() >= 7 && b.getLatNorth() <= 41
            : coast > 0 && b.getLonWest() >= 111.5 && b.getLonEast() <= 117.5
                && b.getLatSouth() >= 19.5 && b.getLatNorth() <= 25.5;
        if (useCoast && source >= 0 && source < 3) {
            source += 10 * coast;
            if (coast < 4) detail = 2;
        }
        appendStrokes(b, source, detail, secondary, level, lines);
    }

    private void appendStrokes(LatLngBounds b, int source, int detail, boolean secondary, int level,
                               List<Feature> lines) {
        String[] arguments = withRect(b, source);
        int limit = source == 3 || source == 7 ? 32000 : 18000;
        String cells = "";
        if ((source == 3 || source == 7) && b.getLatitudeSpan() < 10 && b.getLongitudeSpan() < 10) {
            var crossed = new ArrayList<String>();
            for (int y = (int) Math.floor(b.getLatSouth()); y <= (int) Math.floor(b.getLatNorth()); y++)
                for (int x = (int) Math.floor(b.getLonWest()); x <= (int) Math.floor(b.getLonEast()); x++)
                    crossed.add(Integer.toString((y + 90) * 360 + x + 180));
            if (!crossed.isEmpty()) cells = " AND s.id IN (SELECT id FROM stroke_cell WHERE cell IN ("
                + String.join(",", crossed) + "))";
        }
        try (Cursor rows = database.rawQuery(STROKES + "AND s.detail=" + detail
                + (secondary ? " AND s.inherited=0" : "") + cells + " LIMIT " + limit, arguments)) {
            List<List<Point>> coordinates = new ArrayList<>();
            while (rows.moveToNext()) coordinates.addAll(paths(rows.getBlob(0), 1));
            pushLines(lines, coordinates, level, secondary);
        }
    }

    private boolean covered(LatLngBounds b, int level) {
        try (Cursor rows = database.rawQuery("SELECT 1" + IN_VIEW + "AND r.level=? LIMIT 1", withRect(b, level))) {
            return rows.moveToFirst();
        }
    }

    private List<Region> inView(LatLngBounds b, int level, int limit, Region parent) {
        String sql = "SELECT " + FIELDS + IN_VIEW + "AND r.level=?";
        String[] args = withRect(b, level);
        if (parent != null) {
            sql += " AND r.parent=?";
            args = java.util.Arrays.copyOf(args, args.length + 1);
            args[args.length - 1] = parent.code;
        }
        return query(sql + " LIMIT " + limit, args);
    }

    private List<Region> query(String sql, String[] arguments) {
        var result = new ArrayList<Region>();
        try (Cursor rows = database.rawQuery(sql, arguments)) {
            while (rows.moveToNext()) result.add(read(rows));
        }
        return result;
    }

    private byte[] outline(Region region, boolean clipped) {
        try (Cursor rows = database.rawQuery(
            "SELECT " + (clipped ? "COALESCE(clipped,outline)" : "outline") + " FROM region WHERE code=?",
            new String[]{region.code})) {
            return rows.moveToFirst() ? rows.getBlob(0) : null;
        }
    }

    private static Region read(Cursor row) {
        return new Region(row.getString(0), row.getInt(1), row.getString(2), row.getString(3),
            row.getString(4), row.getString(5), row.getString(6),
            new LatLng(row.getDouble(8), row.getDouble(7)),
            LatLngBounds.from(row.getDouble(9), row.getDouble(10), row.getDouble(11), row.getDouble(12)), row.getInt(13));
    }

    private static String[] withRect(LatLngBounds b, int level) {
        return new String[]{String.valueOf(b.getLonEast()), String.valueOf(b.getLonWest()),
            String.valueOf(b.getLatNorth()), String.valueOf(b.getLatSouth()), String.valueOf(level)};
    }

    private static Feature feature(Geometry geometry, Region region) {
        Feature feature = Feature.fromGeometry(geometry);
        feature.addNumberProperty("level", region.level);
        feature.addStringProperty("name", region.name);
        feature.addNumberProperty("color", region.color % 8);
        return feature;
    }

    private static void addLine(List<Feature> output, byte[] blob, int level, boolean secondary, int stride) {
        pushLines(output, paths(blob, stride), level, secondary);
    }

    private static void pushLines(List<Feature> output, List<List<Point>> coordinates, int level, boolean secondary) {
        if (coordinates.isEmpty()) return;
        // Individual batches keep GeoJSON tiling responsive at nationwide zoom.
        for (int i = 0; i < coordinates.size(); i += 384) {
            Feature line = Feature.fromGeometry(MultiLineString.fromLngLats(
                coordinates.subList(i, Math.min(i + 384, coordinates.size()))));
            line.addNumberProperty("level", level);
            line.addBooleanProperty("secondary", secondary);
            output.add(line);
        }
    }

    private static List<List<Point>> paths(byte[] bytes, int stride) {
        if (bytes == null || bytes.length == 0) return Collections.emptyList();
        List<List<Point>> output = new ArrayList<>();
        VarInts reader = new VarInts(bytes);
        for (int count = reader.read(); count > 0; count--) {
            int size = reader.read();
            var line = new ArrayList<Point>();
            int lon = 0, lat = 0;
            for (int i = 0; i < size; i++) {
                lon += reader.delta();
                lat += reader.delta();
                if (size < stride * 4 || i % stride == 0 || i == size - 1)
                    line.add(Point.fromLngLat(lon / 1e6, lat / 1e6));
            }
            if (line.size() >= 2) output.add(line);
        }
        return output;
    }

    private static List<List<List<Point>>> polygons(byte[] data, int stride, LatLngBounds bounds) {
        List<List<Point>> rings = paths(data, stride);
        var sorted = new ArrayList<List<Point>>();
        for (List<Point> ring : rings) if (ring.size() >= 4) sorted.add(ring);
        sorted.sort(Comparator.comparingDouble(RegionStore::area).reversed());
        var polygons = new ArrayList<List<List<Point>>>();
        for (List<Point> ring : sorted) {
            if (bounds != null && !touches(ring, bounds)) continue;
            Point first = ring.get(0);
            List<List<Point>> owner = null;
            for (List<List<Point>> candidate : polygons) {
                int contained = 0;
                for (List<Point> previous : candidate)
                    if (contains(previous, first.longitude(), first.latitude())) contained++;
                if (contained % 2 != 0) {
                    owner = candidate;
                    break;
                }
            }
            if (owner == null) {
                owner = new ArrayList<>();
                polygons.add(owner);
            }
            owner.add(ring);
        }
        return polygons;
    }

    private static boolean touches(List<Point> ring, LatLngBounds bounds) {
        double west = 180, east = -180, south = 90, north = -90;
        for (Point point : ring) {
            west = Math.min(west, point.longitude());
            east = Math.max(east, point.longitude());
            south = Math.min(south, point.latitude());
            north = Math.max(north, point.latitude());
        }
        return east >= bounds.getLonWest() && west <= bounds.getLonEast()
            && north >= bounds.getLatSouth() && south <= bounds.getLatNorth();
    }

    private static double area(List<Point> ring) {
        double area = 0;
        Point previous = ring.get(ring.size() - 1);
        for (Point point : ring) {
            area += previous.longitude() * point.latitude() - point.longitude() * previous.latitude();
            previous = point;
        }
        return Math.abs(area);
    }

    private static boolean contains(List<Point> ring, double lon, double lat) {
        boolean inside = false;
        Point previous = ring.get(ring.size() - 1);
        for (Point point : ring) {
            if ((point.latitude() > lat) != (previous.latitude() > lat)) {
                double at = point.longitude() + (lat - point.latitude())
                    * (previous.longitude() - point.longitude()) / (previous.latitude() - point.latitude());
                if (lon < at) inside = !inside;
            }
            previous = point;
        }
        return inside;
    }

    private static final class VarInts {
        private final byte[] bytes;
        private int offset;
        VarInts(byte[] bytes) { this.bytes = bytes; }
        int delta() { int raw = read(); return raw >>> 1 ^ -(raw & 1); }
        int read() {
            int value = 0;
            for (int shift = 0; shift < 35 && offset < bytes.length; shift += 7) {
                int next = bytes[offset++] & 255;
                value |= (next & 127) << shift;
                if (next < 128) return value;
            }
            throw new IllegalArgumentException("Malformed boundary geometry");
        }
    }

    @Override public void close() { database.close(); }
}

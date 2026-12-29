package org.jietu.android;

import android.content.Context;
import android.content.res.AssetFileDescriptor;

import org.maplibre.android.geometry.LatLngBounds;

import java.io.File;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;

final class OfflineMap {
    private static final String[] STYLE_ASSETS = {"style.json", "style-white.json", "style-dark.json"};

    enum Basemap {
        FUZHOU(9.25, LatLngBounds.from(27.25, 121.18, 24.75, 117.55)),
        SANSHA(9.25, LatLngBounds.from(20, 118.6, 3, 108.7)),
        OVERVIEW(0, LatLngBounds.from(56, 143, 2, 72)),
        WORLD(0, null);

        private final double minimumZoom;
        private final LatLngBounds coverage;

        Basemap(double minimumZoom, LatLngBounds coverage) {
            this.minimumZoom = minimumZoom;
            this.coverage = coverage;
        }

        boolean covers(double zoom, LatLngBounds visible) {
            if (this == WORLD) return true;
            return zoom >= minimumZoom && visible.getLonWest() <= visible.getLonEast()
                && coverage.getLatNorth() >= visible.getLatNorth() && coverage.getLatSouth() <= visible.getLatSouth()
                && coverage.getLonEast() >= visible.getLonEast() && coverage.getLonWest() <= visible.getLonWest();
        }

        static Basemap forViewport(double zoom, LatLngBounds visible) {
            if (FUZHOU.covers(zoom, visible)) return FUZHOU;
            if (SANSHA.covers(zoom, visible)) return SANSHA;
            if (OVERVIEW.covers(zoom, visible)) return OVERVIEW;
            return WORLD;
        }
    }

    record Assets(File regions, File overview, File world, File fuzhou, File sansha, String[] styles, String placeLabels) {
        String style(int theme, Basemap basemap) {
            File archive = switch (basemap) {
                case WORLD -> world;
                case OVERVIEW -> overview;
                case FUZHOU -> fuzhou;
                case SANSHA -> sansha;
            };
            return styles[theme].replace("__LOCAL_PMTILES__", "pmtiles://file://" + archive.getAbsolutePath());
        }
    }

    static Assets install(Context context) throws IOException {
        String[] styles = new String[STYLE_ASSETS.length];
        for (int i = 0; i < styles.length; i++) styles[i] = readText(context, "maps/" + STYLE_ASSETS[i]);
        long dataSize = Long.parseLong(readText(context, "maps/regions.size").trim());
        Assets assets = new Assets(unpack(context, "regions.sqlite", "regions-content-" + BuildConfig.REGION_CACHE_KEY + ".sqlite", dataSize),
            unpack(context, "overview.pmtiles", "overview-04.pmtiles", 0),
            unpack(context, "world-low.pmtiles", "world-low-04.pmtiles", 0),
            unpack(context, "fuzhou-detail.pmtiles", "fuzhou-detail-04.pmtiles", 0),
            unpack(context, "sansha-detail.pmtiles", "sansha-detail-04.pmtiles", 0), styles,
            readText(context, "maps/PlaceLabels.json"));
        new File(context.getNoBackupFilesDir(), "overview-02.pmtiles").delete();
        new File(context.getNoBackupFilesDir(), "fuzhou-20261201.pmtiles").delete();
        new File(context.getNoBackupFilesDir(), "regions-02.sqlite").delete();
        // Database size alone cannot distinguish two revisions of a SQLite file.
        // Remove obsolete bundled copies only after all replacements are ready.
        // Favorites, saved views, preferences and user data live elsewhere.
        for (String old : new String[]{"regions-v2.sqlite", "overview-03.pmtiles", "world-low-03.pmtiles",
                "fuzhou-detail-02.pmtiles", "sansha-detail-03.pmtiles"}) {
            new File(context.getNoBackupFilesDir(), old).delete();
        }
        File[] previous = context.getNoBackupFilesDir().listFiles((dir, name) ->
            name.matches("regions-content-[a-f0-9]{16}[.]sqlite"));
        if (previous != null) {
            for (File file : previous) if (!file.equals(assets.regions())) file.delete();
        }
        return assets;
    }

    private static File unpack(Context context, String asset, String filename, long size) throws IOException {
        File directory = context.getNoBackupFilesDir();
        File map = new File(directory, filename);
        String mapAsset = "maps/" + asset;
        if (size == 0) {
            try (AssetFileDescriptor descriptor = context.getAssets().openFd(mapAsset)) {
                size = descriptor.getLength();
            }
        }
        if (!map.isFile() || map.length() != size) {
            File temporary = File.createTempFile("tiles-", ".part", directory);
            try (InputStream stream = context.getAssets().open(mapAsset)) {
                Files.copy(stream, temporary.toPath(), StandardCopyOption.REPLACE_EXISTING);
                if (temporary.length() != size) throw new IOException("Incomplete map asset " + asset);
                Files.move(temporary.toPath(), map.toPath(),
                    StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } finally {
                Files.deleteIfExists(temporary.toPath());
            }
        }
        return map;
    }

    static String readText(Context context, String asset) throws IOException {
        try (InputStream stream = context.getAssets().open(asset)) {
            ByteArrayOutputStream contents = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            int count;
            while ((count = stream.read(buffer)) != -1) contents.write(buffer, 0, count);
            return new String(contents.toByteArray(), StandardCharsets.UTF_8);
        }
    }
}

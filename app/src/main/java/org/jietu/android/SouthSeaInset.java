package org.jietu.android;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PointF;
import android.view.View;

import org.maplibre.android.geometry.LatLngBounds;
import org.maplibre.android.maps.Projection;
import org.maplibre.geojson.Point;

import java.util.List;

/** A locator inset, independent of map style, selection and measurement. */
final class SouthSeaInset extends View {
    // Extents of the largest 460000 ring, all 460300 rings and Dongsha in the bundled database.
    static final LatLngBounds HAINAN = LatLngBounds.from(20.161460, 111.042195, 18.159389, 108.614575);
    static final LatLngBounds SANSHA = LatLngBounds.from(19.533255, 117.841853, 3.837902, 109.460191);
    static final LatLngBounds ISLANDS = LatLngBounds.from(20.710606, 117.841853, 3.837902, 109.460191);
    static final int WIDTH = 128, HEIGHT = 178;

    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final View top, bottom, quick;
    private final float density;
    private final Path land = new Path();
    private List<BoundaryOverlay.Island> sites;
    private boolean dark;
    private PointF northwest, southeast;

    SouthSeaInset(Context context, View top, View bottom, View quick) {
        super(context);
        this.top = top;
        this.bottom = bottom;
        this.quick = quick;
        density = getResources().getDisplayMetrics().density;
        setPivotX(0);
        setPivotY(0);
        setVisibility(INVISIBLE);
        setContentDescription("南海诸岛附图，东沙群岛、西沙群岛、中沙群岛、南沙群岛、黄岩岛、曾母暗沙");
        // Don't send a tap on an inset island to an unrelated point underneath it.
        setClickable(true);
        OnLayoutChangeListener changed = (v, l, t, r, b, oldL, oldT, oldR, oldB) -> position();
        top.addOnLayoutChangeListener(changed);
        bottom.addOnLayoutChangeListener(changed);
        quick.addOnLayoutChangeListener(changed);
    }

    // Uniform scale for the equirectangular locator, with a standard parallel near 12° N.
    private static float x(double lon) { return 62 + (float) (lon - 113) * 7.75f; }
    private static float y(double lat) { return 29 + (float) (21 - lat) * 7.92f; }

    void setData(List<List<Point>> rings, List<BoundaryOverlay.Island> sites) {
        this.sites = sites;
        land.setFillType(Path.FillType.EVEN_ODD);
        for (List<Point> ring : rings) {
            Point start = ring.get(0);
            land.moveTo(x(start.longitude()), y(start.latitude()));
            for (int i = 1; i < ring.size(); i++) {
                Point p = ring.get(i);
                land.lineTo(x(p.longitude()), y(p.latitude()));
            }
            land.close();
        }
    }

    void update(Projection projection, LatLngBounds visible, boolean dark) {
        if (!visible.contains(HAINAN) || visible.contains(ISLANDS)) {
            northwest = null;
            setVisibility(INVISIBLE);
            return;
        }
        if (this.dark != dark) {
            this.dark = dark;
            invalidate();
        }
        northwest = projection.toScreenLocation(HAINAN.getNorthWest());
        southeast = projection.toScreenLocation(HAINAN.getSouthEast());
        setVisibility(VISIBLE);
        position();
    }

    private void position() {
        if (northwest == null || top.getWidth() == 0 || quick.getTop() == 0) return;
        float gap = 8 * density;
        float high = top.getBottom() + gap;
        float best = Float.NEGATIVE_INFINITY;
        // Prefer the right side. In landscape, the lower-left legend can be
        // much taller than the search controls. Avoid the island itself too.
        for (int side = 0; side < 2; side++) {
            float low = (side == 0 ? quick.getTop() : bottom.getTop()) - gap;
            float size = Math.min(1, Math.min((low - high) / (HEIGHT * density),
                top.getWidth() / (WIDTH * density * 1.75f)));
            if (size <= 0) continue;
            float w = WIDTH * density * size, h = HEIGHT * density * size;
            float left = side == 0 ? top.getRight() - w : top.getLeft();
            if (left < bottom.getRight() + gap && side == 0 && low > bottom.getTop() - gap) {
                low = bottom.getTop() - gap;
                size = Math.min(size, (low - high) / (HEIGHT * density));
                if (size <= 0) continue;
                w = WIDTH * density * size;
                h = HEIGHT * density * size;
                left = top.getRight() - w;
            }
            for (float upper : new float[]{low - h, high}) {
                float dx = Math.max(0, Math.min(left + w, southeast.x) - Math.max(left, northwest.x));
                float dy = Math.max(0, Math.min(upper + h, southeast.y) - Math.max(upper, northwest.y));
                float score = size - 4 * dx * dy / (w * h);
                if (score <= best) continue;
                best = score;
                setTranslationX(left);
                setTranslationY(upper);
                setScaleX(size);
                setScaleY(size);
            }
        }
    }

    @Override protected void onDraw(Canvas canvas) {
        drawChart(canvas, 0, 0, density, dark);
    }

    // Preview draws the same chart in an independent footer, not over map pixels.
    void drawChart(Canvas canvas, float left, float top, float unit, boolean dark) {
        canvas.save();
        canvas.translate(left, top);
        canvas.scale(unit, unit);
        int ink = dark ? 0xffeaf6ff : 0xff113d56;
        paint.setStyle(Paint.Style.FILL);
        paint.setColor(dark ? 0xff172940 : 0xffedf4fc);
        canvas.drawRoundRect(1, 1, WIDTH - 1, HEIGHT - 1, 9, 9, paint);
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(.8f);
        paint.setColor(dark ? 0xff9fb3c8 : 0xff7b9eb5);
        canvas.drawRoundRect(1, 1, WIDTH - 1, HEIGHT - 1, 9, 9, paint);
        paint.setStyle(Paint.Style.FILL);
        paint.setColor(dark ? 0xff487975 : 0xff98cbc3);
        canvas.drawPath(land, paint);
        paint.setColor(dark ? 0xffb7f4e9 : 0xff196761);
        paint.setStyle(Paint.Style.STROKE);
        canvas.drawPath(land, paint);
        paint.setStyle(Paint.Style.FILL);
        paint.setColor(ink);
        paint.setTextAlign(Paint.Align.CENTER);
        paint.setFakeBoldText(true);
        paint.setTextSize(13);
        canvas.drawText("南海诸岛", WIDTH * .5f, 18, paint);
        paint.setFakeBoldText(false);
        paint.setTextSize(10.5f);
        for (var site : sites) {
            float x = x(site.lon()), y = y(site.lat());
            switch (site.name()) {
                case "东沙群岛", "西沙群岛", "南沙群岛" -> {
                    paint.setTextAlign(Paint.Align.RIGHT);
                    float gap = switch (site.name()) {
                        case "南沙群岛" -> 22;
                        case "西沙群岛" -> 8;
                        default -> 4;
                    };
                    canvas.drawText(site.name(), x - gap, y + 3, paint);
                }
                case "中沙群岛", "曾母暗沙" -> {
                    paint.setTextAlign(Paint.Align.LEFT);
                    canvas.drawText(site.name(), x + 4, y + 3, paint);
                }
                case "黄岩岛" -> {
                    paint.setTextAlign(Paint.Align.CENTER);
                    canvas.drawText(site.name(), x, y + 14, paint);
                }
                default -> { continue; }
            }
            canvas.drawCircle(x, y, 1.5f, paint);
        }
        canvas.restore();
    }
}

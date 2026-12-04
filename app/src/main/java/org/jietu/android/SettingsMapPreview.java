package org.jietu.android;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.DashPathEffect;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PointF;
import android.graphics.RectF;
import android.graphics.Region;
import android.graphics.Typeface;
import android.view.View;

import java.util.ArrayList;
import java.util.List;

final class SettingsMapPreview extends View {
    private static final float[] COLUMNS = {-.06f, .11f, .25f, .41f, .58f, .69f, .81f, .93f, 1.06f};
    private static final float[] ROWS = {-.05f, .21f, .53f, .78f, 1.05f};
    private static final Cell FULL_MAP = new Cell(0, 0, 8, 4);
    private static final Step[] STEPS = {new Step(4, 4), new Step(4, 2), new Step(2, 2), new Step(1, 1)};
    private static final int[][] THEMES = {
        {0xffeeeade, 0xffcadfba, 0xfffffcf6, 0xff9ed7e5, Color.WHITE},
        {0xffe9ebeb, 0xffdce2dd, 0xfff8f9f8, 0xffcbdce4, Color.WHITE},
        {0xff303b38, 0xff3f5842, 0xff59605b, 0xff366a81, 0xff8d8c79}
    };
    private static final String[][] FICTIONAL_NAMES = {
        {"甲域省", "乙域省"},
        {"甲域市", "乙域市", "丙域市", "丁域市"},
        {"甲区", "乙区", "丙区", "丁区", "戊区", "己区", "庚区", "辛区"},
        {"甲镇", "乙街道", "丙镇", "丁街道", "戊镇", "己街道", "庚镇", "辛街道"}
    };
    private static final float[][] PARKS = {
        {-.03f, 0, .19f, -.04f, .25f, .14f, .18f, .38f, .05f, .44f, -.03f, .65f},
        {.62f, .03f, .79f, -.05f, .93f, .17f, .80f, .31f, .72f, .25f},
        {.68f, .94f, .76f, .63f, .95f, .64f, 1.04f, .79f, 1.02f, 1.01f, .71f, 1.04f},
        {.18f, .85f, .29f, .71f, .39f, .78f, .41f, 1.03f, .22f, 1.03f}
    };

    private record Step(int columns, int rows) {}
    private record Cell(int col, int row, int width, int height) {
        int right() { return col + width; }
        int bottom() { return row + height; }
    }
    private record Badge(String name, PointF point, RectF bounds) {}

    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private MapPreferences options;
    private int level;
    private boolean showNames;

    SettingsMapPreview(Context context) {
        super(context);
        setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
    }

    void update(MapPreferences options, int level, boolean showNames) {
        this.options = options;
        this.level = level;
        this.showNames = showNames;
        String description = "模拟地图，" + MapPreferences.THEMES[options.theme()] + "底图，"
            + (level < 0 ? "已隐藏界线" : MapPreferences.LEVELS[level] + "界线");
        if (level > 0 && options.parent()) {
            description += "，上级实线，下级" + MapPreferences.LINES[options.line()];
            if (options.center()) description += "，中心聚焦";
        }
        if (level >= 0 && options.fill()) description += "，区划着色";
        if (level >= 0 && showNames) description += "，" + MapPreferences.DENSITIES[options.density()] + "示意地名";
        setContentDescription(description);
        invalidate();
    }

    @Override protected void onDraw(Canvas canvas) {
        if (options == null || getWidth() == 0 || getHeight() == 0) return;
        RectF bounds = new RectF(0, 0, getWidth(), getHeight());
        Path rounded = new Path();
        rounded.addRoundRect(bounds, dp(15), dp(15), Path.Direction.CW);
        canvas.save();
        canvas.clipPath(rounded);
        drawBasemap(canvas);
        if (level >= 0) drawBoundaries(canvas);
        canvas.restore();
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(dp(1));
        paint.setColor(0x22052b26);
        canvas.drawPath(rounded, paint);
    }

    private void drawBasemap(Canvas canvas) {
        int[] colors = THEMES[options.theme()];
        canvas.drawColor(colors[0]);
        paint.setStyle(Paint.Style.FILL);
        paint.setColor(colors[1]);
        for (float[] park : PARKS) canvas.drawPath(path(true, park), paint);
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeJoin(Paint.Join.ROUND);
        paint.setStrokeWidth(dp(.9f));
        paint.setColor(colors[2]);
        for (int i = 0; i < 14; i++) {
            float x = i * .081f;
            canvas.drawPath(path(false, x - .13f, 0, x - .045f, .22f, x, .55f, x + .09f, 1), paint);
        }
        for (int i = 1; i <= 7; i++) {
            float y = i / 8f;
            canvas.drawPath(path(false, 0, y + .12f, .34f, y + .01f, .62f, y - .07f, 1, y + .02f), paint);
        }
        Path river = new Path();
        for (int col = 0; col <= FULL_MAP.right(); col++) add(river, vertex(col, 2), col == 0);
        paint.setColor(colors[3]);
        paint.setStrokeWidth(dp(13));
        canvas.drawPath(river, paint);
        paint.setStrokeWidth(dp(1));
        paint.setColor(0x36ffffff);
        canvas.drawPath(river, paint);
        paint.setColor(colors[4]);
        paint.setStrokeWidth(dp(3));
        canvas.drawPath(path(false, .01f, .83f, .27f, .66f, .39f, .36f, .63f, .31f,
            .81f, .44f, 1.01f, .39f), paint);
    }

    private void drawBoundaries(Canvas canvas) {
        Step step = STEPS[level];
        Step parent = level > 0 && options.parent() ? STEPS[level - 1] : null;
        Cell focused = parent != null && options.center() ? focusedCell(parent) : null;
        Cell area = focused == null ? FULL_MAP : focused;
        List<Cell> parts = cells(step, area);
        if (options.fill()) {
            paint.setStyle(Paint.Style.FILL);
            for (Cell cell : parts) {
                int index = (cell.col / step.columns + 2 * cell.row / step.rows) % 4;
                paint.setColor(BoundaryOverlay.areaTint(index));
                paint.setAlpha(Math.round((1 - options.transparency()) * 255));
                canvas.drawPath(polygon(cell), paint);
            }
            paint.setAlpha(255);
        }

        drawStroke(canvas, boundaries(area, step, parent), level, parent != null);
        if (parent != null) drawStroke(canvas,
            focused == null ? boundaries(FULL_MAP, parent, null) : polygon(focused), level - 1, false);
        if (showNames) drawNames(canvas, step, parts);
        if (focused != null) {
            paint.setStyle(Paint.Style.FILL);
            paint.setColor(Color.WHITE);
            canvas.drawCircle(getWidth() / 2f, getHeight() / 2f, dp(4), paint);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(dp(1.7f));
            paint.setColor(BoundaryOverlay.tint(level - 1, options.theme() == 2, options.contrast()));
            canvas.drawCircle(getWidth() / 2f, getHeight() / 2f, dp(4), paint);
        }
    }

    private void drawStroke(Canvas canvas, Path path, int tier, boolean lower) {
        boolean dark = options.theme() == 2;
        float width = dp((lower ? 1.8f : 2.7f) + (options.bold() ? 1.25f : 0)
            + (options.contrast() ? .35f : 0));
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setStrokeJoin(Paint.Join.ROUND);
        if (lower && options.line() != 0) {
            float dash = dp(options.line() == 1 ? .3f : 4.4f);
            paint.setPathEffect(new DashPathEffect(new float[]{dash, width + dp(2.2f)}, 0));
        }
        paint.setStrokeWidth(width + dp(options.contrast() ? 1.9f : 1.4f));
        paint.setColor(dark ? 0xff25312d : Color.WHITE);
        canvas.drawPath(path, paint);
        paint.setStrokeWidth(width);
        paint.setColor(BoundaryOverlay.tint(tier, dark, options.contrast()));
        canvas.drawPath(path, paint);
        paint.setPathEffect(null);
    }

    private void drawNames(Canvas canvas, Step step, List<Cell> areas) {
        int limit = new int[]{2, 4, 8}[options.density()];
        String[] names = FICTIONAL_NAMES[level];
        paint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        paint.setTextSize(dp(level == 3 ? 8.8f : 10f));
        paint.setTextAlign(Paint.Align.CENTER);
        Paint.FontMetrics metrics = paint.getFontMetrics();
        RectF safe = new RectF(dp(5), dp(5), getWidth() - dp(5), getHeight() - dp(5));
        List<Badge> candidates = new ArrayList<>();
        for (Cell cell : areas) {
            PointF a = vertex(cell.col, cell.row), b = vertex(cell.right(), cell.bottom());
            PointF position = new PointF((a.x + b.x) / 2, (a.y + b.y) / 2);
            int stride = level == 3 ? 3 : 8 / step.columns;
            String name = names[(cell.col / step.columns + cell.row / step.rows * stride) % names.length];
            float halfWidth = paint.measureText(name) / 2 + dp(4);
            float halfHeight = (metrics.descent - metrics.ascent) / 2 + dp(1.5f);
            RectF box = new RectF(position.x - halfWidth, position.y - halfHeight, position.x + halfWidth,
                position.y + halfHeight);
            if (safe.contains(box)) candidates.add(new Badge(name, position, box));
        }
        List<PointF> placed = new ArrayList<>();
        while (!candidates.isEmpty() && placed.size() < limit) {
            Badge next = null;
            double greatestGap = Double.NEGATIVE_INFINITY;
            for (Badge badge : candidates) {
                double gap = placed.isEmpty() ? -distance(badge.point, point(.34f, .29f)) : Double.POSITIVE_INFINITY;
                for (PointF used : placed) gap = Math.min(gap, distance(badge.point, used));
                if (gap > greatestGap) {
                    greatestGap = gap;
                    next = badge;
                }
            }
            if (next == null) break;
            float round = next.bounds.height() / 2;
            paint.setStyle(Paint.Style.FILL);
            paint.setColor(options.contrast() ? Color.BLACK : 0xff113552);
            canvas.drawRoundRect(next.bounds, round, round, paint);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(dp(options.contrast() ? 1.5f : .75f));
            paint.setColor(Color.WHITE);
            canvas.drawRoundRect(next.bounds, round, round, paint);
            paint.setStyle(Paint.Style.FILL);
            canvas.drawText(next.name, next.point.x, next.point.y - (metrics.ascent + metrics.descent) / 2, paint);
            placed.add(next.point);
            Badge accepted = next;
            RectF gap = new RectF(next.bounds);
            gap.inset(-dp(2), -dp(2));
            candidates.removeIf(badge -> badge.name.equals(accepted.name) || RectF.intersects(gap, badge.bounds));
        }
        paint.setTextAlign(Paint.Align.LEFT);
    }

    private Cell focusedCell(Step step) {
        Region frame = new Region(0, 0, getWidth(), getHeight());
        for (Cell cell : cells(step, FULL_MAP)) {
            Region test = new Region();
            test.setPath(polygon(cell), frame);
            if (test.contains(getWidth() / 2, getHeight() / 2)) return cell;
        }
        return null;
    }

    private static List<Cell> cells(Step step, Cell area) {
        List<Cell> output = new ArrayList<>();
        for (int row = area.row; row < area.bottom(); row += step.rows)
            for (int col = area.col; col < area.right(); col += step.columns)
                output.add(new Cell(col, row, step.columns, step.rows));
        return output;
    }

    private Path boundaries(Cell area, Step step, Step omit) {
        Path lines = new Path();
        for (int col = area.col + step.columns; col < area.right(); col += step.columns) {
            if (omit != null && col % omit.columns == 0) continue;
            for (int row = area.row; row <= area.bottom(); row++) add(lines, vertex(col, row), row == area.row);
        }
        for (int row = area.row + step.rows; row < area.bottom(); row += step.rows) {
            if (omit != null && row % omit.rows == 0) continue;
            for (int col = area.col; col <= area.right(); col++) add(lines, vertex(col, row), col == area.col);
        }
        return lines;
    }

    private Path polygon(Cell cell) {
        Path path = new Path();
        for (int col = cell.col; col < cell.right(); col++) add(path, vertex(col, cell.row), col == cell.col);
        for (int row = cell.row; row < cell.bottom(); row++) add(path, vertex(cell.right(), row), false);
        for (int col = cell.right(); col > cell.col; col--) add(path, vertex(col, cell.bottom()), false);
        for (int row = cell.bottom(); row > cell.row; row--) add(path, vertex(cell.col, row), false);
        path.close();
        return path;
    }

    private Path path(boolean closed, float... values) {
        Path path = new Path();
        for (int i = 0; i < values.length; i += 2) add(path, point(values[i], values[i + 1]), i == 0);
        if (closed) path.close();
        return path;
    }

    private PointF vertex(int col, int row) {
        return point(COLUMNS[col] + ((col * 7 + row * 3) % 5 - 2) * .013f,
            ROWS[row] + ((col * 3 + row * 7) % 5 - 2) * .024f);
    }

    private PointF point(float x, float y) { return new PointF(x * getWidth(), y * getHeight()); }
    private float dp(float n) { return n * getResources().getDisplayMetrics().density; }
    private double distance(PointF a, PointF b) {
        return Math.hypot((a.x - b.x) / getWidth(), (a.y - b.y) / getHeight());
    }
    private static void add(Path path, PointF point, boolean starts) {
        if (starts) path.moveTo(point.x, point.y);
        else path.lineTo(point.x, point.y);
    }
}

package org.jietu.android;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;

import org.maplibre.android.geometry.LatLng;

import java.text.Collator;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

final class MapAppLauncher {
    private static final String POINT_NAME = "所选位置";

    private record Target(String label, Intent intent) {}

    static void open(Activity activity, LatLng point) {
        List<Target> targets = targets(activity, point);
        if (targets.isEmpty()) {
            new AlertDialog.Builder(activity).setTitle("未找到地图应用")
                .setMessage("安装支持打开地图位置的应用后即可使用。")
                .setPositiveButton("好", null).show();
        } else if (targets.size() == 1) {
            launch(activity, targets.get(0));
        } else {
            String[] labels = targets.stream().map(Target::label).toArray(String[]::new);
            new AlertDialog.Builder(activity).setTitle("选择地图应用")
                .setItems(labels, (dialog, index) -> launch(activity, targets.get(index)))
                .setNegativeButton("取消", null).show();
        }
    }

    private static List<Target> targets(Activity activity, LatLng point) {
        String latitude = String.format(Locale.ROOT, "%.7f", point.getLatitude());
        String longitude = String.format(Locale.ROOT, "%.7f", point.getLongitude());
        String coordinates = latitude + "," + longitude;
        String source = activity.getPackageName();
        PackageManager packages = activity.getPackageManager();
        Map<String, Target> targets = new LinkedHashMap<>();

        // The offline map's coordinates are WGS 84. Each native receiver handles its own conversion.
        addTargets(packages, targets, new Intent(Intent.ACTION_VIEW, Uri.parse("androidamap://viewMap")
            .buildUpon().appendQueryParameter("sourceApplication", "界图")
            .appendQueryParameter("poiname", POINT_NAME).appendQueryParameter("lat", latitude)
            .appendQueryParameter("lon", longitude).appendQueryParameter("dev", "1").build())
            .setPackage("com.autonavi.minimap"));
        addTargets(packages, targets, new Intent(Intent.ACTION_VIEW, Uri.parse("baidumap://map/marker")
            .buildUpon().appendQueryParameter("location", coordinates).appendQueryParameter("title", POINT_NAME)
            .appendQueryParameter("content", POINT_NAME).appendQueryParameter("coord_type", "wgs84")
            .appendQueryParameter("src", "andr.jietu." + source).build()).setPackage("com.baidu.BaiduMap"));
        addTargets(packages, targets, new Intent(Intent.ACTION_VIEW, Uri.parse("qqmap://map/marker")
            .buildUpon().appendQueryParameter("marker", "coord:" + coordinates + ";title:" + POINT_NAME)
            .appendQueryParameter("coord_type", "1").appendQueryParameter("referer", "界图").build())
            .setPackage("com.tencent.map"));

        Uri geo = Uri.parse("geo:" + coordinates + "?q=" + Uri.encode(coordinates + "(" + POINT_NAME + ")", ",()"));
        addTargets(packages, targets, new Intent(Intent.ACTION_VIEW, geo));

        List<Target> sorted = new ArrayList<>(targets.values());
        Collator labels = Collator.getInstance(Locale.SIMPLIFIED_CHINESE);
        sorted.sort((left, right) -> labels.compare(left.label(), right.label()));
        return sorted;
    }

    private static void addTargets(PackageManager packages, Map<String, Target> targets, Intent intent) {
        for (var match : packages.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)) {
            var receiver = match.activityInfo;
            if (receiver == null || !receiver.exported || targets.containsKey(receiver.packageName)) continue;
            String label = receiver.applicationInfo.loadLabel(packages).toString();
            Intent explicit = new Intent(intent).setClassName(receiver.packageName, receiver.name);
            targets.put(receiver.packageName, new Target(label, explicit));
        }
    }

    private static void launch(Activity activity, Target target) {
        try {
            activity.startActivity(target.intent());
        } catch (ActivityNotFoundException | SecurityException error) {
            new AlertDialog.Builder(activity).setTitle("暂时无法打开" + target.label())
                .setPositiveButton("好", null).show();
        }
    }
}

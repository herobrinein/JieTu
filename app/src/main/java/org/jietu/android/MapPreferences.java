package org.jietu.android;

import android.content.SharedPreferences;

record MapPreferences(int layer, boolean townships, boolean parent, boolean center, int line,
                      boolean bold, boolean contrast, boolean fill, float transparency,
                      boolean names, int density, int theme, int encyclopedia) {
    static final int AUTO = -2;
    static final int HIDDEN = -1;
    static final String[] LEVELS = {"省级", "地市级", "区县级", "乡镇街道",
        "香港十八区", "澳门堂区与填海区", "台湾地区县市", "台湾地区乡镇市区"};
    static final String[] LINES = {"实线", "点线", "短虚线"};
    static final String[] DENSITIES = {"精简", "适中", "密集"};
    static final String[] THEMES = {"标准", "简洁", "深色"};
    static final String[] ENCYCLOPEDIAS = {"百度百科", "维基百科"};

    static MapPreferences read(SharedPreferences settings) {
        return new MapPreferences(settings.getInt("layer", AUTO), settings.getBoolean("townships", true),
            settings.getBoolean("parent", true), settings.getBoolean("center", false),
            settings.getInt("line", 2), settings.getBoolean("bold", false),
            settings.getBoolean("contrast", false), settings.getBoolean("fill", false),
            settings.getFloat("transparency", .76f), settings.getBoolean("names", false),
            settings.getInt("density", 2), settings.getInt("theme", 0),
            settings.getInt("encyclopedia", 0));
    }

    int level(double zoom) {
        if (layer == HIDDEN) return HIDDEN;
        int automatic = zoom < 1.85 ? HIDDEN : zoom < 7.8 ? 0 : zoom < 9.55 ? 1 : 2;
        if (layer == AUTO) return townships && zoom >= 11 ? 3 : automatic;
        return layer == 3 && (!townships || zoom < 10.2) ? 2 : layer;
    }
}

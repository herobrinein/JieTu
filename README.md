# 界图 Android

使用 MapLibre Native 的原生 Android 版。Android 8.0 及以上系统可运行。底图、字体、图标及行政区划随 APK 分发，地图浏览无需网络或地图服务 Key。

## 试用

- 地图可浏览全国行政区划，以及香港十八区、澳门堂区和填海区、台湾地区县市与乡镇市区。福州和福清周边带街道详图，三沙及邻近海域带岛礁底图，其他地方可离线浏览概览底图。搜索「三沙市」可查看当地各片区。
- 设置页用虚构地名和示意地形实时预览区划名、密度、界线层级、乡镇街道、上级界线、下级线型、中心聚焦、加粗、高对比、填色和透明度。底图包含标准、简洁和深色样式。
- 在地图上长按查询当前可见层级，点按「操作」可查看上级或下辖、街镇覆盖、专注着色及收藏。靠近两个区划的共有线段长按时，可查看交界。搜索支持地名、拼音及区划代码。
- 「详细信息」在应用内打开百科，默认百度百科，可在设置中切换为维基百科。百科页提供浏览器入口并需要网络。
- 图层菜单可收藏或恢复视角、打开收藏的区划、分享地图 PNG，以及进行两点直线测距。比例尺在刻线上方显示 m 或 km，点按可校准 1 厘米刻线。
- 轻点地图放置标记，选择「在地图中查看」可用已安装的地图应用查看该位置。检测到一个兼容应用时直接打开，检测到多个时显示应用列表。
- 定位按钮使用 Android 定位权限，取得位置后地图会居中并显示蓝点。点按蓝点可查看所属区划和设备报告的精度。

## 编译

首次检出源码后，从 [GitHub 发布资源](https://github.com/herobrinein/JieTu/releases/tag/v1.0)恢复构建所需的地图数据。以下命令使用 Python 3，也可在命令末尾传入已经下载的 APK。

```sh
python3 tools/restore_map_data.py
```

Android Studio 打开本目录，使用 JDK 17、Android SDK 35 和 Build Tools 35.0.0。命令行也可运行 `./gradlew :app:assembleDebug`。生成的调试签名 APK 位于 `app/build/outputs/apk/debug`。

## 地图数据

底图来自 Protomaps 2026-12-01 构建，含 © OpenStreetMap contributors（ODbL）与 Natural Earth 数据。0–4 级保留全球背景，5–8 级覆盖全国及周边，9–15 级提供福州和福清详图，9–12 级提供三沙及邻近海域底图。应用根据视口选择离线瓦片覆盖，地图可自由拖动。地图风格来自 `@protomaps/basemaps` 5.7.2 的简体中文主题，行政区划使用 WGS 84 坐标与底图对齐。 [Protomaps 构建](https://maps.protomaps.com/builds/) · [字形和图标来源](https://github.com/protomaps/basemaps-assets)

安装 [go-pmtiles](https://github.com/protomaps/go-pmtiles)，可从同一天的官方存档重新提取底图。

```sh
pmtiles extract https://build.protomaps.com/20261201.pmtiles app/src/main/assets/maps/world-low.pmtiles \
  --minzoom=0 --maxzoom=4
pmtiles extract https://build.protomaps.com/20261201.pmtiles china-medium.pmtiles \
  --bbox=72,2,143,56 --minzoom=5 --maxzoom=8
pmtiles extract https://build.protomaps.com/20261201.pmtiles app/src/main/assets/maps/fuzhou-detail.pmtiles \
  --bbox=117.55,24.75,121.18,27.25 --minzoom=9 --maxzoom=15
pmtiles extract https://build.protomaps.com/20261201.pmtiles app/src/main/assets/maps/sansha-detail.pmtiles \
  --bbox=108.7,3,118.6,20 --minzoom=9 --maxzoom=12
pmtiles merge app/src/main/assets/maps/world-low.pmtiles china-medium.pmtiles app/src/main/assets/maps/overview.pmtiles
pmtiles verify app/src/main/assets/maps/world-low.pmtiles
pmtiles verify app/src/main/assets/maps/overview.pmtiles
pmtiles verify app/src/main/assets/maps/fuzhou-detail.pmtiles
pmtiles verify app/src/main/assets/maps/sansha-detail.pmtiles
```

全国区划沿用 iOS 版处理后的数据。安装 Python 3、Shapely 2 和 pypinyin 后，将 ios 分支检出到相邻的 JieTu-ios 目录并恢复地图数据，再在本目录运行下面的命令重建带空间网格索引的离线区划库。显示上级界线时，乡镇图层会按已有父区划归属和裁切信息处理。

```sh
python3 tools/build_region_store.py ../JieTu-ios/JieTu/Resources app/src/main/assets/maps/regions.sqlite
```

[区划来源与许可](https://github.com/herobrinein/JieTu/blob/ios/README.md#边界数据) · [OpenStreetMap 署名与许可](https://www.openstreetmap.org/copyright)

# 界图 · Android

[下载 Android APK](https://github.com/herobrinein/JieTu/releases/download/v1.0/JieTu-Android-1.0-Debug.apk) · [项目主页](https://github.com/herobrinein/JieTu)

使用 MapLibre Native 的原生 Android 版。Android 8.0 及以上系统可运行。底图、字体、图标及行政区划随 APK 分发，地图浏览无需网络或地图服务 Key。

## 使用

- 地图可浏览全国行政区划，以及香港十八区、澳门堂区和填海区、台湾地区县市与乡镇市区。福州和福清周边带街道详图，三沙及邻近海域带岛礁底图，其他地方可离线浏览概览底图。搜索「三沙市」可查看当地各片区。
- 设置页用虚构地名和示意地形实时预览区划名、密度、界线层级、乡镇街道、上级界线、下级线型、中心聚焦、加粗、高对比、填色和透明度。底图包含标准、简洁和深色样式。
- 在地图上长按查询当前可见层级，点按「操作」可查看上级或下辖、街镇覆盖、专注着色及收藏。靠近两个区划的共有线段长按时，可查看交界。搜索支持地名、拼音及区划代码。
- 「详细信息」在应用内打开百科，默认百度百科，可在设置中切换为维基百科。百科页提供浏览器入口并需要网络。
- 图层菜单可收藏或恢复视角、打开收藏的区划、预览包含独立图例的地图，以及进行两点直线测距。比例尺在刻线上方显示 m 或 km，点按可校准 1 厘米刻线。
- 轻点地图放置标记，选择「在地图中查看」可用已安装的地图应用查看该位置。检测到一个兼容应用时直接打开，检测到多个时显示应用列表。
- 定位按钮使用 Android 定位权限，取得位置后地图会居中并显示蓝点。点按蓝点可查看所属区划和设备报告的精度。
- 在「设置」的「关于」分组中，点按 [GitHub](https://github.com/herobrinein/JieTu) 和 [Gitee](https://gitee.com/herobrinein/JieTu) 对应的入口即可打开界图的项目仓库。

## 编译

使用 JDK 17、Android SDK 35 和 Build Tools 35.0.0。首次检出运行图资恢复脚本，从本项目 Releases 获取对应 APK。已有最新安装包时也可将其路径传给脚本。数据库缓存键包含文件指纹，避免相同文件大小的新旧数据库混用。Gradle 编译前会校验图资。

```sh
python3 tools/restore_map_data.py
python3 tools/restore_map_data.py --check
./gradlew :app:assembleDebug
```

应用标识为 org.jietu.android，输出使用调试签名。字体、样式和图标由源码工程提供。

## 图资处理

区划库与 iOS 版使用相同外界、下级轮廓、聚焦索引和海岸裁切线。离线底图使用 Protomaps、© OpenStreetMap 贡献者和 Natural Earth，需核实各自的署名和再分发条件。底图包已去除另一套国界、行政界及国家、地区级注记。全国和覆盖南海诸岛的概览使用单独的区划轮廓。街道详图覆盖有限，不能将离线包视为全国统一精度的权威底图。

如需从原始素材重建，先放置 world-low.pmtiles、overview.pmtiles、fuzhou-detail.pmtiles 和 sansha-detail.pmtiles 的**原始副本**。保留输入，输出到另一目录。

```sh
python3 tools/prepare_basemap.py /path/to/original-tiles /path/to/new-maps
python3 tools/build_region_store.py /path/to/checked-resources /path/to/new-maps/regions.sqlite
```

转换脚本使用 pmtiles、mapbox-vector-tile、Shapely 及 pypinyin。比对新版数据和检查最终画面后再更新本地清单。项目保留 [OpenStreetMap 署名与许可](https://www.openstreetmap.org/copyright)及[区划数据引用](https://doi.org/10.5281/zenodo.22179207)。

## 区划图层处理

- 全国概览由可见范围决定。切换到地市或区县时仍使用同一套全国轮廓，开启测距也会保留重要岛屿注记。
- 画面能容纳整个海南岛、南海诸岛未全部入镜时，地图会显示附图。搜索海南省或三沙市时，取景从东沙群岛延伸到曾母暗沙。
- 小屏查看台湾省全图时，图例与地图会同步显示省级和地级行政中心标记。
- 省、地市和区县的填色、选区与精细描边共用简化后保留的顶点。省界两侧即使以相反方向记录，也按同一条边着色。原始资料中的细微跨界差异仍需核实。

- 省级取景使用完整包围框，海南省、三沙市以及西沙区、南沙区保留离散岛礁。全国视图的南缘越过曾母暗沙。
- 小岛在多档简化中保留闭合轮廓。台湾省图层、县市图层与乡镇市区图层共用外缘来源，彭佳屿和钓鱼岛附近也能切换到地方图层。地名锚点独立于面数据，不参与点选或测距。台北市按省级行政中心显示，新北、桃园、台中、台南、高雄按地级行政中心显示。
- 香港、澳门的外界与地方分区分开处理。澳门特别行政区的外界包含海域，堂区及填海区仅覆盖相应地方区块。两侧相交点按同一网格编码，街道原始版与县界裁切版分别处理。
- 长白山天池使用“长白山天池（白头山天池）”全称。注记由两级水体相交部分与吉林省轮廓共同确定，位置只向西北排布。只有在预设比例尺内才显示。
- 区划资料来自不同时间和比例尺的公开数据。界线、着色与地名用于浏览和比较，不能据此认定行政管辖、土地权属或实地界址。图资来源链接和自动化检查结果不能替代地图审核，项目没有声明取得地图审图号。

## 资料对照

[国务院令第 221 号](https://www.hmo.gov.cn/2026/08/21/ARTIQs4UPhwNh2jSc65woA4v260821.shtml)和[国务院令第 665 号](https://www.hmo.gov.cn/2026/08/21/ARTILryBdEqoiIjAxVYDoRr1260821.shtml)用于行政区域控制点比对。[外交部公布的岛屿坐标](https://www.fmprc.gov.cn/diaoyudao/chn/zrhj/201510/t20151009_8520998.htm)用于资料对照，不用于构造岛屿轮廓。需要正式地图时可访问[自然资源部标准地图服务](https://bzdt.ch.mnr.gov.cn/)。

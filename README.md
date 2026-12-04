# 界图

界图是一款支持 iOS 26 和 iPadOS 26 或更新版本的行政区划地图，使用 SwiftUI、Liquid Glass、MapKit 和 Core Location。

- 首次打开后，允许「使用 App 时定位」，地图会在取得当前位置后居中，并显示 MapKit 原生蓝点。点按蓝点可查看所属行政区和系统报告的定位精度。
- 双指缩放可在省级、地市级及区县级界线之间自动切换。地市或区县视图默认叠加上一级界线，用颜色、粗细以及上级实线、下级点线或短虚线区分。只显示一级时使用实线。全国视图保留省界，缩远至大洲尺度时会自动收起界线。界线按视野筛选后由 Metal 以矢量绘制，保持屏幕线宽。渲染队列只保留最新待处理镜头。有些模拟器会使用后台 Core Graphics 绘制。
- 按住地图右下角的地名按钮，可在各区划内部显示当前最细一级的名称。地名平时固定在区划自己的中心，靠近画面边缘时平滑调整到可见部分，回到画面内侧后归位。打开「始终显示行政区名」后，地名常显，临时按钮随之收起。
- 「设置」提供区划着色、地名密度、下级线型和底图选项。「区划着色」默认关闭，开启时以半透明色填充当前显示的最细一级区划，并可调节透明度。图层菜单提供「查看全国」。
- 长按地图可查看该点所属的当前区划层级和上级名称，并高亮其边缘。
- 长按同级区划的共有界线附近，可在区划详情里选择「查看交界」。地图会用两色标出两侧范围，在区划内部标注名称，并突出两者相接的界线。
- 「高德底图界线校正」默认开启，适用于右下角署名为「高德地图」的底图。可在「设置 → 底图」调整。
- 搜索支持地名、拼音和六位区划代码。打开结果后，地图会移到该区划，并用橙线突出其边缘。
- 区划详情菜单可跳转上级、浏览下辖区划或专注着色。在 iPad 宽屏上，下辖列表和地图并排显示。专注着色可以在地图移动或关闭详情后继续查看。
- 区县详情提供「街镇覆盖」及当前图资已收录的列表。详情中也可以按分组收藏区划，从图层菜单打开后会按最新图资定位并高亮。
- 从区划详情菜单选择「详细信息」，可在 App 内查看百科网页，也可从工具栏用浏览器打开。默认百度百科，在「设置 → 区划详情 → 百科来源」可切换为中文维基百科。
- 图层菜单可收藏和恢复视角，或生成包含当前范围、行政区地名、界线、着色和图例的 PNG。设置中可开启高对比界线和地名。
- 比例尺在刻线上方显示地图距离，随缩放更新。点按可用实体尺校准刻线的实际长度。图层菜单的「两点测距」可在地图上点选起终点，查看地表直线距离。
- 单击地图放置图钉，再点「在『地图』中打开」可在 Apple 地图中查看该位置。
- 开启「乡镇街道界线」后，可在界线层级中选择固定的乡镇街道级界线，也可跟随缩放。地图按视野读取街镇数据。较远或缺少资料的视野继续显示区县界线。
- 打开「显示上级界线」后，可以在设置里开启「中心聚焦模式」。例如查看区县界线时，地图中心移到晋安区，会显示福州市边界及市内的区县界线。
- 设置页的示意地图会随地图设置即时更新。各选项的说明集中在「设置项说明」。
- 选择「随缩放切换」后，地图会显示视野内达到相应缩放范围的地方区划，珠海和澳门、深圳和香港的界线可同时出现在画面。地方图层支持区划名称、搜索、着色、长按详情和图片导出。
- 界线和搜索目录随 App 打包。Apple 底图由系统 MapKit 提供，在线可获得完整的底图内容。

## 编译

首次检出源码后，从 [GitHub 发布资源](https://github.com/herobrinein/JieTu/releases/tag/v1.0)恢复构建所需的地图数据。以下命令使用 Python 3，也可在命令末尾传入已经下载的 IPA。

```sh
python3 Tools/restore_map_data.py
```

用 Xcode 26 或更新版本打开 `JieTu.xcodeproj`，选择 iPhone 或 iPad 模拟器运行。真机开发可在 Xcode 的 Signing & Capabilities 中选择自己的开发团队，按需修改 Bundle ID。

更新任一界线数据库后，运行 `python3 Tools/build_center_scopes.py JieTu/Resources` 更新中心筛选所需的界线和归属索引。

在项目根目录执行以下命令，重新编译未签名 IPA。

```sh
./Tools/build_unsigned_ipa.sh
```

脚本默认在项目根目录生成 `JieTu-Unsigned.ipa`，也可传入自定义输出路径。需签名后才能安装到普通 iPhone 或 iPad。

### macOS

在 Xcode 选择 `My Mac (Mac Catalyst)` 运行。Mac 版需要 macOS 26.0，支持 Intel 和 Apple Silicon。可以右键查询区划，用 `⌘F` 查找区划，用 `⌘=` 和 `⌘-` 缩放地图。

在工程根目录执行 `bash Tools/build_macos.sh` 生成通用 DMG。此脚本使用本地临时签名，可供测试。若要让通过互联网下载的版本通过 macOS 的常规安全检查，可使用 Developer ID 签名并提交 Apple 公证。

## 边界数据

使用 Cheng, R., Xiao, C., Wang, Y. 和 Hu, Y. 的 **CTAmap v2.0** 2026 年快照，对应 2025 年末区划。公开许可为 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。原始数据的区域覆盖决定三级界线的覆盖。  
[官方数据下载](https://www.shengshixian.com/pages/d35ae5/) · [数据存档与引用](https://doi.org/10.5281/zenodo.22179207)

`Tools/import_boundaries.py` 从原始 WGS 84 GeoPackage 提取轮廓、合并重合线段，生成多套简化几何、区划内部的地名位置，以及按共用边界分配的着色编号。项目已包含处理后的数据库。要重新生成，将三个源文件存成 `province.gpkg`、`prefecture.gpkg`、`county.gpkg` 后执行以下命令。

```sh
python3 Tools/import_boundaries.py /path/to/geopackages JieTu/Resources/Boundaries.sqlite
```


### 乡镇街道界线

`Townships.sqlite` 从 Geofabrik 的 [OpenStreetMap 中国快照](https://download.geofabrik.de/asia/china/) `china-261130.osm.pbf` 提取并验证可识别的乡镇级边界。© OpenStreetMap 贡献者，采用 [ODbL](https://www.openstreetmap.org/copyright)。未通过首轮区县匹配的记录会复查整个多边形，并参考与 CTAmap 对齐的 OSM 区县关系、区划代码和行政中心。归属有依据且两套轮廓有实际相交的记录即可导入。原始边界和裁切后的显示轮廓均随库保存。同时显示上一级时，隐藏越出区县范围或过于接近区县实线的街镇线段。各地覆盖程度取决于来源快照。

福清市海口镇等沿海街镇的陆海范围在两份图资中存在差异。导入时根据[福建省行政区划名录](https://mzt.fujian.gov.cn/gk/tzgg/202601/t20260105_7071220.htm)确认这些关系的上级区划和区划代码。

安装 `osmium`、`numpy` 和 `shapely>=2`，提供上文的 CTAmap GeoPackage 目录，可用以下命令重新生成。在多次试算时可用 `--filtered` 和 `--filtered-parents` 保存同一快照中的街镇与上级区划关系。

```sh
python3 Tools/import_townships.py /path/to/china-261130.osm.pbf JieTu/Resources/Boundaries.sqlite /path/to/geopackages JieTu/Resources/Townships.sqlite
```

### 港澳台地方区划

`HongKongMacau.sqlite` 来自 Geofabrik 的 [香港](https://download.geofabrik.de/asia/china/hong-kong.html)和[澳门](https://download.geofabrik.de/asia/china/macau.html) 2026 年 11 月 30 日 OpenStreetMap 快照，© OpenStreetMap 贡献者，[ODbL](https://www.openstreetmap.org/copyright)。香港区名与[民政事务总署名录](https://data.gov.hk/sc-data/dataset/hk-had-json1-hong-kong-administrative-boundaries)核对，澳门堂区名称与[地籍资讯网](https://cadastre.gis.gov.mo/MGSP_Cad/chn/bak/main_20160628.html)核对。嘉模堂区采用补齐成员后的完整 OpenStreetMap 关系。

`TaiwanLocal.sqlite` 使用国土测绘中心 2025 年 3 月 18 日版[县市](https://data.gov.tw/dataset/7442)和[乡镇市区](https://data.gov.tw/dataset/7441)图资的 [GeoJSON 转换版](https://geo.maderaojen.me/en/)。采用[政府资料开放授权条款第 1 版](https://data.gov.tw/license)。导入时修复无效几何并整理台湾本岛及周边岛屿的轮廓。显示台湾地方区划时，以地方图资绘制当地轮廓，保留同一视野内的其他 CTAmap 界线。金门和马祖沿用 CTAmap 图层。

开启「显示上级界线」时，台湾地区县市模式以这套县市图资的共同外缘绘制省级实线。切换到乡镇市区时，显示县市实线和乡镇市区界线。

先安装 `osmium` 和 `shapely>=2`。源目录包含 Geofabrik 香港 `hong-kong-geofabrik.osm.pbf`、澳门 `macau.osm.pbf`、[嘉模堂区 OSM 关系](https://api.openstreetmap.org/api/0.6/relation/5758865/full) `carmo.osm`，以及转换版县市 `taiwan-counties-sample.geojson`、乡镇市区 `taiwan-townships-sample.geojson`。用以下命令重建两个独立数据库。

```sh
python3 Tools/import_local_boundaries.py /path/to/local-sources JieTu/Resources
```

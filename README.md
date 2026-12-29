# 界图 · iPhone、iPad 与 Mac

[下载未签名 IPA](https://github.com/herobrinein/JieTu/releases/download/v1.0/JieTu-1.0-Unsigned.ipa) · [项目主页](https://github.com/herobrinein/JieTu)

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
- 图层菜单可收藏和恢复视角，或预览当前范围、地名、着色和图例。图例放在图面下方。设置中可开启高对比界线和地名。
- 比例尺在刻线上方显示地图距离，随缩放更新。点按可用实体尺校准刻线的实际长度。图层菜单的「两点测距」可在地图上点选起终点，查看地表直线距离。
- 单击地图放置图钉，再点「在『地图』中打开」可在 Apple 地图中查看该位置。
- 开启「乡镇街道界线」后，可在界线层级中选择固定的乡镇街道级界线，也可跟随缩放。地图按视野读取街镇数据。较远或缺少资料的视野继续显示区县界线。
- 打开「显示上级界线」后，可以在设置里开启「中心聚焦模式」。例如查看区县界线时，地图中心移到晋安区，会显示福州市边界及市内的区县界线。
- 设置页的示意地图会随地图设置即时更新。各选项的说明集中在「设置项说明」。
- 选择「随缩放切换」后，地图会显示视野内达到相应缩放范围的地方区划，珠海和澳门、深圳和香港的界线可同时出现在画面。地方图层支持区划名称、搜索、着色、长按详情和地图预览。
- 界线和搜索目录随 App 打包。Apple 底图由系统 MapKit 提供，在线可获得完整的底图内容。
- 在「设置」的「关于」分组中，点按 [GitHub](https://github.com/herobrinein/JieTu) 和 [Gitee](https://gitee.com/herobrinein/JieTu) 对应的入口即可打开界图的项目仓库。

## 编译与运行

需要 Xcode 26 及以上版本和 Python 3。首次检出后运行恢复脚本，从本项目 Releases 下载与清单匹配的 IPA 并取出 4 个数据库和注记文件。已有最新安装包也可以将其路径传给脚本。恢复前会逐个校验 SHA-256，缺失或不匹配时不会写入。

```sh
python3 Tools/restore_map_data.py
python3 Tools/restore_map_data.py --check
bash Tools/build_unsigned_ipa.sh
```

以上脚本默认在工程根目录生成未签名 IPA。可在 Xcode 打开 JieTu.xcodeproj 运行模拟器，真机安装需使用自身可用的签名。Mac Catalyst 可执行 `bash Tools/build_macos.sh` 生成本地临时签名的通用 DMG。两种构建脚本都会先核对本地清单。

## 区划图层处理

- 全国视图会收细省界，减轻描边对 Apple 地图国名和小岛的遮挡。测距、聚焦和查看交界时，重要岛屿注记会避让操作面板。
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

## 边界数据

使用 Cheng, R., Xiao, C., Wang, Y. 和 Hu, Y. 的 **CTAmap v2.0** 2026 年快照，对应 2025 年末区划。公开许可为 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。原始数据的区域覆盖决定三级界线的覆盖。
[官方数据下载](https://www.shengshixian.com/pages/d35ae5/) · [数据存档与引用](https://doi.org/10.5281/zenodo.22179207)

`Townships.sqlite` 从 Geofabrik 的 [OpenStreetMap 中国快照](https://download.geofabrik.de/asia/china/) `china-261130.osm.pbf` 提取并验证可识别的乡镇级边界。© OpenStreetMap 贡献者，采用 [ODbL](https://www.openstreetmap.org/copyright)。未通过首轮区县匹配的记录会复查整个多边形，并参考与 CTAmap 对齐的 OSM 区县关系、区划代码和行政中心。归属有依据且两套轮廓有实际相交的记录即可导入。原始边界和裁切后的显示轮廓均随库保存。同时显示上一级时，隐藏越出区县范围或过于接近区县实线的街镇线段。各地覆盖程度取决于来源快照。

福清市海口镇等沿海街镇的陆海范围在两份图资中存在差异。导入时根据[福建省行政区划名录](https://mzt.fujian.gov.cn/gk/tzgg/202601/t20260105_7071220.htm)确认这些关系的上级区划和区划代码。

`HongKongMacau.sqlite` 来自 Geofabrik 的 [香港](https://download.geofabrik.de/asia/china/hong-kong.html)和[澳门](https://download.geofabrik.de/asia/china/macau.html) 2026 年 11 月 30 日 OpenStreetMap 快照，© OpenStreetMap 贡献者，[ODbL](https://www.openstreetmap.org/copyright)。香港区名与[民政事务总署名录](https://data.gov.hk/sc-data/dataset/hk-had-json1-hong-kong-administrative-boundaries)核对，澳门堂区名称与[地籍资讯网](https://cadastre.gis.gov.mo/MGSP_Cad/chn/bak/main_20160628.html)核对。嘉模堂区采用补齐成员后的完整 OpenStreetMap 关系。

`TaiwanLocal.sqlite` 使用国土测绘中心 2025 年 3 月 18 日版[县市](https://data.gov.tw/dataset/7442)和[乡镇市区](https://data.gov.tw/dataset/7441)图资的 [GeoJSON 转换版](https://geo.maderaojen.me/en/)。采用[政府资料开放授权条款第 1 版](https://data.gov.tw/license)。导入时修复无效几何并整理台湾本岛及周边岛屿的轮廓。显示台湾地方区划时，以地方图资绘制当地轮廓，保留同一视野内的其他 CTAmap 界线。金门和马祖沿用 CTAmap 图层。

上游快照仅用于复现输入。新版本还使用 OpenStreetMap 关系 1867188 的主面补充弧墙与口岸局部，使用 Protomaps 快照中的城市和水体资料辅助放置名称。城市位置是概化地名位置，不能作为政府驻地或导航定位点。澳门另行授权管辖范围需要单列比对。

完整重建只使用 `Tools/build_review_data.py` 作为入口。需要 Python 3.11 以上、Shapely 2.1 以上、osmium、pmtiles、numpy 和 mapbox-vector-tile。输入应放在只读的独立目录，输出指向新目录。

```sh
python3 Tools/build_review_data.py --source /path/to/ctamap --local /path/to/local-layers \
  --resources /path/to/source-resources --refs /path/to/references --output /path/to/new-build
```

1. source 包含 province.gpkg、prefecture.gpkg 和 county.gpkg。
2. local 包含 hong-kong-geofabrik.osm.pbf、macau.osm.pbf、carmo.osm、taiwan-counties-sample.geojson 以及 taiwan-townships-sample.geojson。
3. resources 包含输入版 Townships.sqlite。不要使用已经处理过的输出库代替输入快照。
4. refs 包含 hk-points.json、mo2-points.json、macao-full.osm、cities.json、dy-compare.json 和 shared-lake.json。用本地保存的令文纯文本 hk.txt、mo2.txt 与 overview.pmtiles 可运行 `python3 Tools/prepare_reference_points.py 文本目录 瓦片路径 输出目录` 复核控制点和水体输入。
5. 核对新目录中的四个 SQLite 和注记后，再从该目录生成其他端的资源。控制点、图层开关、取景和实机检查通过之前，请保留上一份可验证的图资清单。

已准备好核查参考文件时，可执行下列检查。它会核对同级填色重叠、轮廓闭合、省级完整取景、岛屿层级、行政中心、港澳控制点、共边以及两种街道轮廓。更新数据快照时，请先核实覆盖差异并复查对应场景。

```sh
python3 Tools/verify_review_data.py JieTu/Resources /path/to/references --source /path/to/ctamap
```

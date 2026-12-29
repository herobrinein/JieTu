# 界图 · macOS

[下载通用版 DMG](https://github.com/herobrinein/JieTu/releases/download/v1.0/JieTu-1.0-macOS-Universal.dmg) · [项目主页](https://github.com/herobrinein/JieTu) · [网页版与桌面启动器](https://github.com/herobrinein/JieTu/tree/web)

本分支提供原生 Mac Catalyst 应用。要求 macOS 26 或更新系统，同时支持 Apple 芯片与 Intel Mac。地图由 Apple MapKit 提供，界线和行政区搜索目录保存在应用中。地图底图与百科需要联网。

## 安装与更新

1. 在发布页下载 JieTu-1.0-macOS-Universal.dmg。可以使用同页 SHA256SUMS.txt 核对文件。
2. 退出正在运行的界图。打开磁盘映像，将「界图」拖入「应用程序」文件夹。更新已有应用时，仅替换原有的「界图.app」。
3. 本次发布沿用原生版的应用标识 maccatalyst.org.jietu.boundarymap。早期开发包的版本号为 1.8.2，构建号 18。本次与其他平台统一采用 1.0，构建号 25。

此构建使用本地临时签名，未使用 Developer ID 签名或经过 Apple 公证。系统可能拦截首次启动。需要自行构建时，请按下方说明使用 Xcode 和自己的签名身份。

## 使用方法

| 操作 | 效果 |
| --- | --- |
| 按 ⌘F | 用区划名称、拼音或代码查找 |
| 按 ⌘= 或 ⌘− | 放大或缩小，也可以用地图右侧的缩放按钮 |
| 右键单击地图 | 查询当前可见层级的区划和相邻关系 |
| 单击地图 | 标记地点，可交给 Apple 地图打开 |
| 打开图层菜单 | 切换层级、查看全国、测距或预览带图例的地图 |
| 打开「设置」中的「关于」分组 | 前往 [GitHub 主仓库](https://github.com/herobrinein/JieTu) 或 [Gitee 镜像](https://gitee.com/herobrinein/JieTu) |

本次同步了全国与多岛区划取景、沿海共边、港澳地方图层、台湾省离岛与行政中心注记，以及长白山天池的全称和注记方向。设置中可以用虚构区块查看聚焦、下级线型和着色效果。

## 构建

在安装了 Xcode 26 和 Python 3 的 Mac 上，检出本分支后运行以下命令。

```sh
bash Tools/build_macos.sh
```

首次运行缺少图资时，脚本会从同一发布页的 IPA 取出通用数据库，并用清单校验全部文件。已有对应 IPA 时，可先执行 `python3 Tools/restore_map_data.py /path/to/JieTu-1.0-Unsigned.ipa`。也可以直接打开 JieTu.xcodeproj，选择 JieTu 方案与 My Mac (Mac Catalyst) 运行。

打包脚本会检查应用标识、两个处理器架构、签名、四个数据库、注记和磁盘映像。默认输出文件为 JieTu-1.0-macOS-Universal.dmg，命令末尾可以传入自定义输出路径。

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

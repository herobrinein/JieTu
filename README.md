# 界图 JieTu

**界图是一款用来看清行政区划界线的地图。** 它起于一个日常问题。地图上标出了相邻区县的名字，两地究竟在哪里分开？打开界图，可以从全国省界一路放大到地市、区县，以及有图资覆盖的乡镇街道，查看一个地方的范围、归属和相邻关系。

比如，想知道福州市辖哪些区县，可以先搜索福州市，再从下辖列表进入晋安区。想看看晋安区与鼓楼区在哪里相接，可以放大到区县级，沿着界线查看两侧的范围。

界图的代码由 **OpenAI Codex 辅助完成**。

## 下载与在线使用

[![下载 iOS 版](https://img.shields.io/badge/iOS-下载-1677ff?style=for-the-badge)](https://github.com/herobrinein/JieTu/releases/tag/v1.0#ios)
[![下载 Android 版](https://img.shields.io/badge/Android-下载-198754?style=for-the-badge)](https://github.com/herobrinein/JieTu/releases/tag/v1.0#android)
[![下载 Mac 原生版](https://img.shields.io/badge/macOS-原生版-2b4661?style=for-the-badge)](https://github.com/herobrinein/JieTu/releases/tag/v1.0#macos)
[![下载 Web 版](https://img.shields.io/badge/Web-下载-6f42c1?style=for-the-badge)](https://github.com/herobrinein/JieTu/releases/tag/v1.0#web)

[**在线打开界图 · GitHub Pages**](https://herobrinein.github.io/JieTu/) · [查看全部发布资源](https://github.com/herobrinein/JieTu/releases)

| 平台 | 1.0 版本特点 | 源码与构建说明 |
| --- | --- | --- |
| iOS / iPadOS | 适用于 iOS 26、iPadOS 26 及以上，使用 Apple MapKit 底图和系统定位蓝点。区划数据随应用打包，底图完整加载需要联网。点选的位置可在 Apple 地图打开。发布的 IPA 需自行签名。 | [ios 分支](https://github.com/herobrinein/JieTu/tree/ios) |
| Android | 适用于 Android 8.0 及以上，使用 MapLibre Native。全国概览底图和区划可离线浏览，福州及福清周边有街道详图，三沙及邻近海域有岛礁底图。点选的位置可以交给已安装的地图应用打开。发布的 APK 使用调试签名。 | [android 分支](https://github.com/herobrinein/JieTu/tree/android) |
| macOS 原生版 | 支持 macOS 26 及以上的 Apple 芯片和 Intel Mac。使用 Mac Catalyst、Apple 地图和本地行政区划数据。支持右键查区划、⌘F 搜索及快捷键缩放。DMG 使用本地临时签名，未经 Apple 公证。 | [macos 分支](https://github.com/herobrinein/JieTu/tree/macos) |
| Web | 浏览器直接打开，手机使用可折叠面板，平板和桌面使用侧栏。也提供 macOS 通用版与 Windows x64 / ARM64 启动包，解压后通过默认浏览器运行。在线底图和百科需要联网。 | [web 分支](https://github.com/herobrinein/JieTu/tree/web) |

### 在 Mac 上选择版本

[原生版 DMG](https://github.com/herobrinein/JieTu/releases/download/v1.0/JieTu-1.0-macOS-Universal.dmg) 使用 Apple 地图。早期 1.8.2 开发版的构建号为 18，此次统一版为 1.0，构建号 25。macOS 12 至 15 或希望在浏览器中使用时，可以选 [Mac 网页启动包](https://github.com/herobrinein/JieTu/releases/download/v1.0/JieTu-Web-1.0-macOS-Universal.zip)。

## 1.0 地图更新

- 全国视图中，手动切换到地市或区县、打开测距时仍能看到重点岛屿注记。使用 Apple 地图时，全国范围的省界会随缩小变细。
- 画面能容纳整个海南岛、南海诸岛未全部入镜时，地图会显示附图。搜索海南省或三沙市时，取景从东沙群岛延伸到曾母暗沙。
- 小屏查看台湾省全图时，图例与地图会同步显示省级和地级行政中心标记。
- **省界两侧的颜色更贴合。** 省、地市和区县的填色与点选共用精细描边上的顶点，减少两侧各自简化造成的重叠和缝隙。
- 打开全国、海南省或三沙市时，地图会为离散岛礁留出取景空间。台湾省视图也会将钓鱼岛、赤尾屿等纳入范围。继续放大时，地方区划与岛屿外缘使用同一组数据。
- 香港和澳门的行政区域外界与地方分区分别绘制。澳门堂区和填海区的陆地范围不能代替整个特别行政区的范围。深圳、珠海相邻区划和街道共用交界点。
- Android 和网页端减少了底图与区划图层重复画线的问题。网页在窄屏上选中区域后会收起详情，点击底部区划名称可以重新展开。
- 这次更新保留原安装包名称。Android 用户可在原调试签名版本上直接更新。iPhone 和 iPad 用户需重新签名安装。

## 看懂界线与区划关系

- **随缩放深入查看。** 大范围看省级界线，放大后查看地市和区县。开启「乡镇街道界线」后，有图资的地方还可继续放大到街镇。图层也可以固定在某一级，便于跨地区对照。
- **同时分辨两级。** 开启「显示上级界线」后，上级用较粗的实线，下级可用短虚线或点线。开启「区划着色」还能给当前最细一级的区划填上半透明色。线型、地名密度和填色都可在设置预览里对照调整。
- **只看一个上级区划。** 在同时显示上下级界线时开启「中心聚焦模式」，显示的界线会随地图中心所在的上级区划自动切换。例如在区县视图把中心移到晋安区，就能集中查看福州市轮廓与市内各区县。选中单个区划后，还可用专注着色突出它的范围。
- **沿上下级和交界查找。** 搜索支持地名、拼音和区划代码。打开详情可以回到上一级、浏览下辖区划，或在共有界线附近使用「查看交界」，同时看清两侧范围与共用的界线。区县的下辖信息还可用来查看已收录的街镇。

## 第一次使用

1. 在地图里搜索「福州市」或输入区划代码 `350100`。打开结果后，地图会移到福州并高亮它的轮廓。
2. 放大到区县级，从下辖列表打开「晋安区」，也可以直接查询地图上的位置。iOS 和 Android 版长按地图查询区划，网页版可直接点按。
3. 打开「两点测距」，在地图上选 A、B 两点即可得到地表直线距离。比例尺会跟随缩放变化，点按可用实体尺校准刻线长度。
4. 常看的区域可以按组收藏，也可以保存当前视角。使用「预览地图图片」可查看当前区划和图例。

点击定位按钮可回到当前位置，需要授予系统或浏览器定位权限。手机端可点定位蓝点查看所属区划和定位精度。区划详情还提供百科入口，可选百度百科或中文维基百科，内容由相应网站提供。

## 设置与预览

在设置页的「数据来源」下方，可通过 [GitHub](https://github.com/herobrinein/JieTu) 和 [Gitee](https://gitee.com/herobrinein/JieTu) 直接查看项目代码。网页和桌面网页启动包会在新标签页中打开仓库。

设置页用虚构区块演示线型、着色、中心聚焦和地名密度。打开「显示上级界线」后，可以切换下级线型。打开「区划着色」后，可以连续调整透明度。

<table>
  <tr><th>iPhone</th><th>Android</th></tr>
  <tr>
    <td><img src="docs/screenshots/ios.png" width="325" alt="iPhone 设置与行政区划样式示意"></td>
    <td><img src="docs/screenshots/android.png" width="325" alt="Android 设置与行政区划样式示意"></td>
  </tr>
</table>

**网页版**

<img src="docs/screenshots/web.png" width="760" alt="网页设置与实时样式预览">

## 图资覆盖与来源

- **省级、地市级和区县级。** 主要使用 CTAmap v2.0。区划名称、归属与边界反映所用数据快照。[CTAmap 数据集](https://doi.org/10.5281/zenodo.22179207)
- **乡镇街道及港澳地方区划。** 主要来自 OpenStreetMap，包含香港十八区、澳门堂区与填海区。各地乡镇街道的收录程度随图资而异，缺少街镇图资时可继续查看区县。[OpenStreetMap 署名与许可](https://www.openstreetmap.org/copyright)
- **台湾地区地方区划。** 县市与乡镇市区图层使用地方区划开放数据。[县市界线](https://data.gov.tw/dataset/7442) · [乡镇市区界线](https://data.gov.tw/dataset/7441)

图资与底图分别来自不同数据源。各平台所用的数据快照、底图署名、许可与构建方法可在对应分支中查看。 [iOS 数据说明](https://github.com/herobrinein/JieTu/blob/ios/README.md#边界数据) · [Android 数据说明](https://github.com/herobrinein/JieTu/blob/android/README.md#地图数据) · [Web 数据说明](https://github.com/herobrinein/JieTu/blob/web/README.md#数据与底图)


## 使用范围

区划资料来自不同时间和比例尺的公开数据。界线、着色与地名用于浏览和比较，不能据此认定行政管辖、土地权属或实地界址。图资来源链接和自动化检查结果不能替代地图审核，项目没有声明取得地图审图号。

如需核对国家版图，请查阅[自然资源部标准地图服务](https://bzdt.ch.mnr.gov.cn/)和[外交部中国地图](https://www.mfa.gov.cn/web/ziliao_674904/zgdt/)。有些小岛的公布位置与现有轮廓存在差异。港澳水陆交界、授权管辖区域以及各地街镇的覆盖仍需逐项核对。实际地图中出现的系统地名和第三方底图也会随地区、设备及数据更新发生变化。

对外展示、转载、镜像或提供地图服务前，应针对实际内容核实数据许可、审核与标注要求。可参考[《地图管理条例》](https://xzfg.moj.gov.cn/front/law/detail?LawID=421)、[《公开地图内容表示规范》](https://ghzyj.gz.gov.cn/zwgk/newzcfg/ywly/content/post_9466245.html)及[两部门关于移动应用登载使用地图的通知](https://hnca.miit.gov.cn/zwgk/tzgg/tz/art/2024/art_270c90866b994bb69a020ce812de6278.html)。

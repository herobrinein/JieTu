# 界图 JieTu

界图是一款行政区划地图。缩放时可以从全国省级区划一路看到地市、区县和有图资覆盖的乡镇街道。上下级界线可同时显示，用颜色、粗细和线型区分，也可给区域着色，或仅查看屏幕中心所在的上级区划。

地图支持按名称、拼音或区划代码查询，查看区划详情和下辖区域，并提供比例尺校准、两点直线测距、收藏及地图图片导出。各端的底图和部分功能随平台而异。界图的代码由 **OpenAI Codex 辅助完成**。

## 下载与在线使用

[![下载 iOS 版](https://img.shields.io/badge/iOS-下载-1677ff?style=for-the-badge)](https://github.com/herobrinein/JieTu/releases/tag/v1.0#ios)
[![下载 Android 版](https://img.shields.io/badge/Android-下载-198754?style=for-the-badge)](https://github.com/herobrinein/JieTu/releases/tag/v1.0#android)
[![下载 Web 版](https://img.shields.io/badge/Web-下载-6f42c1?style=for-the-badge)](https://github.com/herobrinein/JieTu/releases/tag/v1.0#web)

[**在线打开界图 · GitHub Pages**](https://herobrinein.github.io/JieTu/) · [查看全部发布资源](https://github.com/herobrinein/JieTu/releases)

| 版本 | 当前发布 | 源码 |
| --- | --- | --- |
| iOS / iPadOS | 1.0，适用于 iOS 26 或 iPadOS 26 及以上。随包提供区划数据，底图由 MapKit 提供。IPA 需要自行签名。 | [ios 分支](https://github.com/herobrinein/JieTu/tree/ios) |
| Android | 1.0，适用于 Android 8.0 及以上。APK 使用调试签名，内置离线底图与区划数据。 | [android 分支](https://github.com/herobrinein/JieTu/tree/android) |
| Web | 1.0，可在线使用，也提供通过浏览器打开的 macOS 通用版和 Windows 启动包。 | [web 分支](https://github.com/herobrinein/JieTu/tree/web) |

## 软件截图

<table>
  <tr><th>iOS · 两点测距</th><th>Android · 地图选点</th></tr>
  <tr>
    <td><img src="docs/screenshots/ios.png" width="325" alt="界图 iOS 版在福州进行两点测距"></td>
    <td><img src="docs/screenshots/android.png" width="325" alt="界图 Android 版的比例尺和地图选点"></td>
  </tr>
</table>

**Web · 行政区划浏览**

![界图网页版的福州市地图与下辖区划面板](docs/screenshots/web.png)

## 数据来源

行政区划使用 CTAmap、OpenStreetMap 和台湾地区地方区划开放数据，各项目 README 有快照、处理方式及署名。地图上的覆盖和精度受各处图资影响。

[iOS 数据说明](https://github.com/herobrinein/JieTu/blob/ios/README.md#边界数据) · [Android 数据说明](https://github.com/herobrinein/JieTu/blob/android/README.md#地图数据) · [Web 数据说明](https://github.com/herobrinein/JieTu/blob/web/README.md#数据与底图)

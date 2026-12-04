# 界图网页版

浏览器版本沿用 iOS 1.8.2 的区划数据。手机使用底部可折叠面板，平板和桌面使用侧栏。

比例尺随视野更新，点击后可用实体尺校准。点击地图右侧的尺子，用 A、B 两个点测量直线距离。地图设置里的预览可切换不同缩放层级，并实时反映线型、着色、地名和中心聚焦。

[在线使用界图](https://herobrinein.github.io/JieTu/) · [下载桌面启动包](https://github.com/herobrinein/JieTu/releases/tag/v1.0#web)

## 本地运行

桌面分发包提供 Mac 通用版和 Windows x64、ARM64 双架构版。解压后双击 `JieTu Web.app` 或 `Start JieTu.cmd`，即可通过默认浏览器打开。打包脚本在 `launcher/package.sh`，可在装有 Go 1.26 与 Xcode 命令行工具的 Mac 上运行 `bash launcher/package.sh`。

在此目录执行 `python3 -m http.server 4173 --directory dist`，打开 [本地界图](http://127.0.0.1:4173/)。`dist/` 可以部署到支持 HTTPS 的静态托管。浏览器定位需要安全来源和用户授权，设置、区划收藏和视角保存在当前浏览器。

## 数据与底图

区划索引、几何和聚焦数据按视野拆分加载。需要从原版重新生成时，使用 Python 3.10 或更新版本，按需安装 `pypinyin` 以补全拼音，把匹配快照的 iOS 数据放到同级 JieTu-ios 目录，然后在此目录执行

```sh
python3 tools/export_data.py ../JieTu-ios/JieTu/Resources dist/data
```

区划数据来自 [CTAmap](https://doi.org/10.5281/zenodo.22179207)、[OpenStreetMap](https://www.openstreetmap.org/copyright) 和 [台湾地区地方区划开放数据](https://data.gov.tw/dataset/7442)。标准、简洁和深色使用 [OpenFreeMap 矢量底图](https://openfreemap.org/quick_start/)，原生瓦片最高 14 级。矢量渲染不可用或初始加载失败时，自动切换到 [OpenStreetMap 栅格底图](https://operations.osmfoundation.org/policies/tiles/)。卫星底图使用 [Esri](https://www.esri.com/en-us/legal/terms/data-attributions)。网页底图、定位和测距使用 WGS84。百科从区划详情打开，由所选外部网站显示。

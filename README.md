# 界图 · 网页与桌面启动器

[在线打开界图](https://herobrinein.github.io/JieTu/) · [下载 macOS 与 Windows 启动包](https://github.com/herobrinein/JieTu/releases/tag/v1.0#web)

界线来自与移动端相同的数据快照。顶部搜索框可查找区划，长按地图查看当前最细层级，右侧尺子支持两点测距。小屏搜索后收起详情，点底部区划名可展开。图例、工具和详情面板保留独立空间，离线状态显示在图例里。

## 本机运行

```sh
python3 -m http.server 4173 --bind 127.0.0.1 --directory dist
```

在浏览器打开 [本机网页](http://127.0.0.1:4173/)。若目录缺少 dist/data，先从相同版本的 iOS 版资源生成。桌面启动包中的 site.zip 也包含同一份 data 目录。

```sh
python3 tools/export_data.py /path/to/checked-resources dist/data
```

macOS 与 Windows 启动包由 `bash launcher/package.sh 输出目录` 在安装了 Go 和 Xcode 的 Mac 上生成。本地启动器只监听回环地址。Web 预览不能代替真机检查。

## 数据与底图

[CTAmap](https://doi.org/10.5281/zenodo.22179207)、[OpenStreetMap](https://www.openstreetmap.org/copyright) 与 [NLSC](https://data.gov.tw/dataset/7442) 参与区划数据整理。接入 [OpenFreeMap](https://openfreemap.org/) 的矢量底图时，绘制前筛选图层，避免把两套行政界叠加。底图和百科仍涉及外部服务。当前版本不加载旧版卫星或非筛选的栅格回退，无法获取底图时仍可看本地区划。图片入口在本机预览地图。地图资料、第三方软件和底图的授权范围需分别核对。

## 区划图层处理

- 省级取景使用完整包围框，海南省、三沙市以及西沙区、南沙区保留离散岛礁。全国视图的南缘越过曾母暗沙。全国视图与缩放到中国大陆局部是两个不同的使用场景。
- 小岛在多档简化中保留闭合轮廓。台湾省图层、县市图层与乡镇市区图层共用外缘来源，彭佳屿和钓鱼岛附近也能切换到地方图层。地名锚点独立于面数据，不参与点选或测距。台北市按省级行政中心显示，另五市按地级行政中心显示。
- 香港、澳门的外界与地方分区分开处理。澳门特别行政区的外界包含海域，堂区及填海区仅覆盖相应地方区块。两侧相交点按同一网格编码，街道原始版与县界裁切版分别处理。
- 长白山天池使用“长白山天池（白头山天池）”全称。注记由两级水体相交部分与吉林省轮廓共同确定，位置只向西北排布。只有在预设比例尺内才显示。
- 区划资料来自不同时间和比例尺的公开数据。界线、着色与地名用于浏览和比较，不能据此认定行政管辖、土地权属或实地界址。图资来源链接和自动化检查结果不能替代地图审核，项目没有声明取得地图审图号。

## 资料对照

[国务院令第 221 号](https://www.hmo.gov.cn/2026/08/21/ARTIQs4UPhwNh2jSc65woA4v260821.shtml)和[国务院令第 665 号](https://www.hmo.gov.cn/2026/08/21/ARTILryBdEqoiIjAxVYDoRr1260821.shtml)用于行政区域控制点比对。[外交部公布的岛屿坐标](https://www.fmprc.gov.cn/diaoyudao/chn/zrhj/201510/t20151009_8520998.htm)用于资料对照，不用于构造岛屿轮廓。需要正式地图时可访问[自然资源部标准地图服务](https://bzdt.ch.mnr.gov.cn/)。

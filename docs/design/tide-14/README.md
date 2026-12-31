# 汐页 · 14 种首页版式

[English](README.en.md) | 简体中文 · [双端对照](../README.md) · [字段与状态规范](DATA-CONTRACT.md)

下载 [tide-14-offline.html](tide-14-offline.html)，在现代浏览器直接打开。单文件内嵌脚本、样式和图片，禁止联网。刷新即恢复样例。要单独研究底栏，请打开 [Neon V3 原稿](../v3-demo/tide-v3-minimal-demo-v3.html)。

## 怎么试

1. 顶部编号或左下导航里的齿轮打开版式菜单。可用方向键选中、`Enter` 确认、`Esc` 关闭，也可用 `PageUp` / `PageDown` 直接切版。每套版式按筛选组合记住滚动位置、选中作品和当前册、组或栏。
2. 左上切类型，右上切来源或集合。默认「推荐」有 9 部，「全部来源」有 10 部。右下搜索「云海」有 3 部，限定漫画后有 2 部。展开搜索筛选并清空关键词，先显示 6 部，点「显示更多」看全部。
3. 搜索「零点放映」，分别打开夜航影视和岛上图书的同名样例。点下一页、快进或收藏只改当前样例，换版后仍可见。追更状态只读。搜索为共享工具，不占版式编号。
4. 进入 14，在右上切换来源后，横滑或点箭头到第三栏「新更」。夜航影视显示未知，岛上图书确认 0 部，晴空漫画有 2 部，其中《游春记》未追更。切换视图不会清除新更。

## 视觉与交互规范

| V3 浅色导航 | V3 深色搜索 |
|:---:|:---:|
| [<img src="../preview/nav.webp" width="184" alt="浅色瀑布流上的展开导航">](../preview/nav.webp) | [<img src="../preview/search.webp" width="184" alt="海报上的云海搜索结果">](../preview/search.webp) |

- **层级**　01 用暗色海报与底部渐隐，其他版式用浅底和 `#0B1F30` 墨色。主标题优先用宋体，工具和辅助信息用系统无衬线体。图片按容器裁切，标题和进度保持可辨。
- **材质**　V3 的 `.lg-surface` 以 10.5 px 背景模糊和 228% 饱和度为基础，用内缘高光、顶部反光和投影分离前后景。按压时沿用原图标，避免在收起瞬间替换节点。
- **空间**　底栏两侧各留 20 px，收起时两端直径 54 px，展开目标间隔 14 px，互切至少留 12 px。版式按钮高 44 px，菜单选项至少 44 px。上下让出安全区，宽屏原型内容框最宽 650 px。原生 iPad 另有侧栏。
- **动效**　导航和搜索互斥，可在过渡中反向切换。次级图标随胶囊收起淡出。减少动效时关闭拉伸和翻页装饰，保留位置与选中反馈。上述尺寸使用 CSS 像素。

## 重建与验证

在仓库根目录运行。重建单文件只需 Python 标准库。验证另需 Playwright、Chromium 和 Pillow，首次安装依赖需要联网。已验证的环境为 Python 3.15、Playwright 1.66.1、Pillow 13.0.0。

```sh
python -B docs/design/tide-14/build_tide_14.py
python -m pip install playwright Pillow
python -m playwright install chromium
python -B docs/design/v3-demo/verify_demo_v3.py
python -B docs/design/tide-14/verify_tide_14.py
```

[生成器](build_tide_14.py) 读取 V3 HTML、[样式](layouts.css)、[内存样例](sample_data.js) 和[版式交互](layouts.js)，重算脚本的 CSP 哈希，只写入 `tide-14-offline.html`。修改源文件后重建，勿直接编辑生成页。

[V3 检查](../v3-demo/verify_demo_v3.py) 逐帧检查收起、按压与互切。[14 版检查](verify_tide_14.py) 将生成页单独复制至临时目录，以 Chromium 离线打开，在 320×480、393×852、820×1180 三档检查全部版式、图片解码与安全区。另测触摸、键盘、无障碍树、减少动效、搜索、同名隔离和看板状态。输出位于 `build/design/`。图库中的原型图由 393×852 的双倍像素截图等比缩小并转为 WebP。浏览器测试不涵盖原生 WebKit、真实键盘或真机性能。

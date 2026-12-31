# 汐页 · Neon 极简液态玻璃 V3

[English](README.en.md) | 简体中文

[正式设计原稿（公开副本）](v3-demo/tide-v3-minimal-demo-v3.html) · [14 版离线演示](tide-14/tide-14-offline.html) · [交互与复现](tide-14/README.md) · [数据与状态规范](tide-14/DATA-CONTRACT.md)

**看动效选 V3，看完整布局选 14 版。** 在 GitHub 打开相应 HTML，点 **Download raw file**，保存后用浏览器直接打开。每份 HTML 都能单文件离线运行。V3 顶部四点依次切到 01、02、03、09。14 版点顶部编号，或用 `PageUp` / `PageDown` 切换。

## 14 版对照

点图可放大。左列为浏览器原型，右两列为 2026-12-29 原生应用模拟器实测，分别使用虚构目录和「山海书房」测试夹具。请对照构图、控件与信息层级。作品、数量、进度和可用字段随数据集变化。

| 版式 | 原型 | iPhone 竖屏 | iPad 横屏 |
|---|:---:|:---:|:---:|
| **01**<br>电影海报 | [<img src="preview/01.webp" height="192" alt="原型 电影海报">](preview/01.webp) | [<img src="native/iphone-01.webp" height="192" alt="iPhone 电影海报">](native/iphone-01.webp) | [<img src="native/ipad-01.webp" height="192" alt="iPad 电影海报">](native/ipad-01.webp) |
| **02**<br>立体叠片 | [<img src="preview/02.webp" height="192" alt="原型 立体叠片">](preview/02.webp) | [<img src="native/iphone-02.webp" height="192" alt="iPhone 立体叠片">](native/iphone-02.webp) | [<img src="native/ipad-02.webp" height="192" alt="iPad 立体叠片">](native/ipad-02.webp) |
| **03**<br>瀑布流 | [<img src="preview/03.webp" height="192" alt="原型 瀑布流">](preview/03.webp) | [<img src="native/iphone-03.webp" height="192" alt="iPhone 瀑布流">](native/iphone-03.webp) | [<img src="native/ipad-03.webp" height="192" alt="iPad 瀑布流">](native/ipad-03.webp) |
| **04**<br>漫画分镜 | [<img src="preview/04.webp" height="192" alt="原型 漫画分镜">](preview/04.webp) | [<img src="native/iphone-04.webp" height="192" alt="iPhone 漫画分镜">](native/iphone-04.webp) | [<img src="native/ipad-04.webp" height="192" alt="iPad 漫画分镜">](native/ipad-04.webp) |
| **05**<br>更新时刻 | [<img src="preview/05.webp" height="192" alt="原型 更新时刻">](preview/05.webp) | [<img src="native/iphone-05.webp" height="192" alt="iPhone 更新时刻">](native/iphone-05.webp) | [<img src="native/ipad-05.webp" height="192" alt="iPad 更新时刻">](native/ipad-05.webp) |
| **06**<br>杂志特刊 | [<img src="preview/06.webp" height="192" alt="原型 杂志特刊">](preview/06.webp) | [<img src="native/iphone-06.webp" height="192" alt="iPhone 杂志特刊">](native/iphone-06.webp) | [<img src="native/ipad-06.webp" height="192" alt="iPad 杂志特刊">](native/ipad-06.webp) |
| **07**<br>横向胶片 | [<img src="preview/07.webp" height="192" alt="原型 横向胶片">](preview/07.webp) | [<img src="native/iphone-07.webp" height="192" alt="iPhone 横向胶片">](native/iphone-07.webp) | [<img src="native/ipad-07.webp" height="192" alt="iPad 横向胶片">](native/ipad-07.webp) |
| **08**<br>更新日历 | [<img src="preview/08.webp" height="192" alt="原型 更新日历">](preview/08.webp) | [<img src="native/iphone-08.webp" height="192" alt="iPhone 更新日历">](native/iphone-08.webp) | [<img src="native/ipad-08.webp" height="192" alt="iPad 更新日历">](native/ipad-08.webp) |
| **09**<br>书脊长廊 | [<img src="preview/09.webp" height="192" alt="原型 书脊长廊">](preview/09.webp) | [<img src="native/iphone-09.webp" height="192" alt="iPhone 书脊长廊">](native/iphone-09.webp) | [<img src="native/ipad-09.webp" height="192" alt="iPad 书脊长廊">](native/ipad-09.webp) |
| **10**<br>环形封面廊 | [<img src="preview/10.webp" height="192" alt="原型 环形封面廊">](preview/10.webp) | [<img src="native/iphone-10.webp" height="192" alt="iPhone 环形封面廊">](native/iphone-10.webp) | [<img src="native/ipad-10.webp" height="192" alt="iPad 环形封面廊">](native/ipad-10.webp) |
| **11**<br>精装画册 | [<img src="preview/11.webp" height="192" alt="原型 精装画册">](preview/11.webp) | [<img src="native/iphone-11.webp" height="192" alt="iPhone 精装画册">](native/iphone-11.webp) | [<img src="native/ipad-11.webp" height="192" alt="iPad 精装画册">](native/ipad-11.webp) |
| **12**<br>悬浮留影墙 | [<img src="preview/12.webp" height="192" alt="原型 悬浮留影墙">](preview/12.webp) | [<img src="native/iphone-12.webp" height="192" alt="iPhone 悬浮留影墙">](native/iphone-12.webp) | [<img src="native/ipad-12.webp" height="192" alt="iPad 悬浮留影墙">](native/ipad-12.webp) |
| **13**<br>极简索引 | [<img src="preview/13.webp" height="192" alt="原型 极简索引">](preview/13.webp) | [<img src="native/iphone-13.webp" height="192" alt="iPhone 极简索引">](native/iphone-13.webp) | [<img src="native/ipad-13.webp" height="192" alt="iPad 极简索引">](native/ipad-13.webp) |
| **14**<br>连载看板 | [<img src="preview/14.webp" height="192" alt="原型 连载看板">](preview/14.webp) | [<img src="native/iphone-14.webp" height="192" alt="iPhone 连载看板">](native/iphone-14.webp) | [<img src="native/ipad-14.webp" height="192" alt="iPad 连载看板">](native/ipad-14.webp) |

## 原生画面的版本

使用 Xcode 27.3（27C47）和 iOS 27.3 模拟器运行时（24C64）。下表用采集构建的提交短号标识各组，截图经过等比缩小、WebP 转码和元数据清除。各组来自不同开发构建，不能据此判断当前发行版的表现。

| 设备 | 版式 | 采集构建与观察点 |
|---|---|---|
| iPhone 17e | 除 08 外 | `199b64bb`，竖屏默认字号 |
| iPad Air 11 英寸（M4） | 除 01、02、06、08 外 | `fa95e5a1`，横屏侧栏与内容区 |
| iPad Air 11 英寸（M4） | 01、02、06 | `9f1237d4`，首尾循环、左右邻片、深色底白序号 |
| 两端 | 08 | `1be13adf`，双列等宽与进度可读，保留日期未知 |

## 看板里的新更

新更覆盖整个书架，无需追更。下图来自另一组受控漫画源测试，在 iPhone 17 Pro 模拟器（iOS 27.3）运行，客户端基于 `68f47433` 加汐页、书架接线和看板保位补丁，Core 为 `adb4a579`。右图的 1 部作品有 1 话新增，这两个数字单独计算。

| 尚无可靠目录 | 建立基线，确认 0 部 | 未追更的书架作品新增 1 话 |
|:---:|:---:|:---:|
| [<img src="native/arrival-unknown.webp" height="285" alt="新更未知">](native/arrival-unknown.webp) | [<img src="native/arrival-baseline.webp" height="285" alt="新更为零">](native/arrival-baseline.webp) | [<img src="native/arrival-positive.webp" height="285" alt="新更一部">](native/arrival-positive.webp) |

## 原稿与素材范围

Neon V3 是唯一正式视觉与动效基准。14 版延用其玻璃、按压反馈和底栏动画。切换界面只改显示，追更和已看完仅显示已有记录。原型的日期、排期、预览和翻页均使用内存样例。模拟器画面不能代替实体设备、VoiceOver 实听、服务可用性或性能验证。

公开副本保留 V3 的交互与版面，将 8 张未确认再分发授权的位图换成[仓库测试插画](../../UITests/Fixtures/media/)中的 `visual-coast.jpg` 和 `visual-cover-1/2/3/5/6/7/8.jpg`，按原画幅裁切内嵌。另两张封面和控件使用原稿的内联 SVG。字体由系统提供。设计文件沿用[仓库许可证](../../LICENSE)，不附带第三方字体、图标包或用户数据。

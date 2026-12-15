# Eyewear 3.1 · 眼镜设计 CAD 插件

[![Windows 安装包](https://github.com/kiseding/Eyewear_CADplugin/actions/workflows/build.yml/badge.svg)](https://github.com/kiseding/Eyewear_CADplugin/actions/workflows/build.yml)

在 Windows CAD 顶部的 **Eyewear** 菜单中选择镜片标注、三视图、样条转圆弧和锤纹阵列等工具。日常使用无需背命令。默认以毫米为单位。

## 下载与安装

1. 登录 GitHub，打开 [Windows installers](https://github.com/kiseding/Eyewear_CADplugin/actions/workflows/build.yml)，进入最近一次成功的构建，在 **Artifacts** 下载 `Eyewear-Setup-x64` 或 `Eyewear-Setup-x86`。64 位 Windows 推荐 x64，32 位 Windows 用 x86。两者安装同一套 AutoLISP 功能。
2. 解压下载的 ZIP，关闭 CAD，运行 EXE，点击 **安装 / 修复**。安装目录为 `%APPDATA%\Eyewear`，仅对当前 Windows 用户生效。
3. **AutoCAD 2012 及以上完整版**：勾选自动加载，重启 CAD。**中望、浩辰和较早的 AutoCAD**：点击安装器的“打开插件目录”，在 CAD 用 `APPLOAD` 加载 `Eyewear.lsp` 并加入启动组。每个 CAD 版本分别设置一次。
4. 打开图纸，查看顶部 **Eyewear** 菜单。第一项是“镜片标注、原片圆与镜像”。建议先用图纸副本试用。

### 找不到菜单？

- 在资源管理器地址栏输入 `%APPDATA%\Eyewear`。若没有 `Eyewear.lsp`，重新运行安装器并点击 **安装 / 修复**。
- 在 CAD 输入 `EWMENU` 恢复菜单。若提示未知命令，先用 `APPLOAD` 加载上述脚本。菜单栏整体隐藏时将 `MENUBAR` 设为 `1`。
- 仍未出现时，用 `MENULOAD` 加载下表对应的**局部菜单**。菜单组为 `EYEWEAR`。同一版本选择一种方式即可。

| Windows 平台 | 兼容目标 | 相对 `%APPDATA%\Eyewear` 的菜单路径 |
|---|---|---|
| AutoCAD 完整版 | 2007 起 | 2018 起用 `AC\Native.cuix`，早期版本用 `AC\Eyewear.mnu` |
| 中望 CAD 专业版 | 2018 起 | `ZW\Eyewear.mnu` |
| 浩辰 CAD 专业版 | 2016 起 | `GC\Eyewear.mnu` |

已在简体中文 AutoCAD 2018 上验证部分出图样例和菜单加载。其他版本为兼容目标，尚未逐版实测。三维投影需要实体布尔运算、布局和 `SOLPROF`。部分曲线功能依赖 Visual LISP / ActiveX。旧版及国产 CAD 跳过 AutoCAD 专用的 `-OVERKILL` 处理。

## 常用功能

| 命令 | 用途 |
|---|---|
| `JP` | 十字中心线、宽高、原片圆和直径，按宽度自动镜像；`CP` 保持原有用途 |
| `YT` | 运动一体片：柱面 `Z`、球面 `Q`、圆弧扫掠 `S` |
| `SD`、`SS`、`SR`、`SF`、`HR` | 镜片、整圈、整圈焊前框、板材、半框三视图 |
| `BB`、`EE`、`3C` | 包络框和中心线、闭合轮廓、实体投影 |
| `TT`、`3T`、`RS` | 腿套弯曲、三切圆、单步旋转 |
| `S2A`、`S2AB`、`S2AH` | 单条或批量转圆弧、拟合说明 |
| `HT` | 锤纹阵列 |
| `BIN`、`EWHELP`、`EWMENU` | 三视图参数、使用说明、恢复菜单 |

**JP 示例**：在世界 XY 平面上选择一条 Z=0 的闭合片型。程序以外包框中心为圆心，画覆盖轮廓的原片圆。宽度 ≤ 90 mm 时向右镜像片型和红色十字中心线，净距 20 mm，中间画 30 mm 黄色虚线；大于 90 mm 时仅标单片。尺寸采用当前标注样式。原片直径未计加工余量和光学移心，样条按数值估算，选料时请留余量。

**YT 示例**：选择整片正视闭合轮廓，鼻梁缺口应包含在外轮廓内。选 `S`，输入 `6*3`，表示横向 6 弯、纵向 3 弯，再输入法向片厚和倾角。默认半径换算为 `523 / 弯度`（mm）。输入为正视尺寸，不是展开尺寸。

## 构建与 CI

Windows PowerShell 5.1、.NET Framework 4.x（含 `csc.exe`）即可构建。仓库已包含 `Native.cuix`，构建安装程序无需安装 CAD。

```powershell
.\build.ps1                 # 同时构建 x86、x64
.\build.ps1 -Platform x64   # 或单独构建指定架构
```

`build.ps1` 合并 UTF-8 源码，检查命令和括号，生成 GBK 运行文件，并用 `icon.ps1` 生成多尺寸眼镜图标。`Setup.cs` 将脚本、菜单、说明和自动加载清单嵌入安装器。产物在 `dist\Eyewear-Setup-x86.exe`、`dist\Eyewear-Setup-x64.exe`。

每次 `push` 或手动运行 [GitHub Actions 工作流](.github/workflows/build.yml) 都会启动两个独立的 Windows 构建任务，检查 EXE 架构与图标并分别上传产物。CI 不运行 CAD 图形界面测试。

维护菜单时同步修改 `Eyewear.mnu` 和命令定义，在装有 AutoCAD 的电脑上用 `native.ps1` 重新生成 `Native.cuix` 并提交。`run.ps1` 供本机 AutoCAD 2018 命令行样例验证使用，需在仓库根目录准备空白 `test.dwg`；`check.txt` 验证镜片标注，`combined.txt` 用于合并脚本。

## 卸载

先从 CAD 启动组移除手动添加的脚本，用 `MENUUNLOAD` 卸载 `EYEWEAR` 菜单组。关闭 CAD，重新运行安装器并点击 **卸载**。

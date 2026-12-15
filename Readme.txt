Eyewear 3.1  |  Windows 眼镜 CAD 工具

安装后重启 CAD。AutoCAD 2012 及以上完整版可选自动加载。未出现菜单时按下方步骤手动加载。
中望 CAD、浩辰 CAD、早期 AutoCAD：在每个 CAD 版本中执行 APPLOAD，加载 %APPDATA%\Eyewear\Eyewear.lsp 并添加到启动组（或勾选启动时加载）。
启动后可在菜单栏点 Eyewear。若隐藏，执行 EWMENU；若菜单仍未出现，使用 MENULOAD 加载 %APPDATA%\Eyewear\ 对应子目录中的 Eyewear.mnu：AC 为 AutoCAD，ZW 为中望，GC 为浩辰，CAD 为通用。AutoCAD 2018 及以上另有 AC\Native.cuix。菜单组为 EYEWEAR。仅需一种加载方式。

JP  选择一条闭合正视片型（世界 XY、Z=0、毫米）。支持普通二维多段线含圆弧、圆、完整椭圆和闭合平面样条。标注宽、高、原片直径，使用当前标注样式，建议按毫米 1:1 设置。原片圆以水平和垂直极值外框中心为圆心，覆盖轮廓，不含加工余量或移心量。样条按弧长数值估算，选料请向上取规格并加余量。
宽度 ≤90 mm 向右镜像片型线和十字中心线，净距 20 mm，中间是 30 mm 的黄色虚线；大于 90 mm 仅作单片。EW_CENTER 红色短点划线，EW_AXIS 黄色虚线，EW_BLANK 青色原片圆，EW_DIM 尺寸。CP 继续用 CAD 原设置。
YT  运动一体片：正视闭合轮廓，柱面 Z、球面 Q、扫掠 S，例 6*3 指横 6 纵 3。基弯常数 523。SS、SD、SR、SF、HR 等见 BIN。
S2A / S2AB / S2AH  样条转圆弧、批量转换、说明。HT  锤纹阵列。

兼容目标（简体中文 Windows，GBK）：AutoCAD 完整版 2007 起，中望 CAD 2018 专业版起，浩辰 CAD 2016 专业版起。仅 AutoCAD 2018 命令行内核做过样例测试，其他版本按接口适配，未逐版验证。标准版可按所具有的 LISP 和 VLAX 功能尝试二维工具。三视图需布局、三维实体布尔运算和 SOLPROF。旧版和国产 CAD 跳过 AutoCAD 专用 -OVERKILL 步骤。
卸载：先从启动组移除 Eyewear.lsp，用 MENUUNLOAD 卸载 EYEWEAR 菜单，关闭 CAD，再次运行安装器选择卸载。若想隐藏菜单栏，可设 MENUBAR=0。

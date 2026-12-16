;; Each platform uses its own writable menu cache. Never replace the main menu.
(defun ew:host (/ app product)
  (setq app (vl-catch-all-apply '(lambda () (vla-get-name (vlax-get-acad-object)))))
  (if (vl-catch-all-error-p app) (setq app ""))
  (setq product (vl-catch-all-apply 'getvar '("PRODUCT")))
  (setq app (strcase (strcat app " " (if (= 'STR (type product)) product ""))))
  (cond ((wcmatch app "*ZWCAD*,*ZWSOFT*,*中望*") "ZW")
        ((wcmatch app "*GSTAR*,*GCAD*,*浩辰*") "GC")
        ((wcmatch app "*AUTOCAD*") "AC") (T "CAD")))
(defun ew:menu-file (/ root native)
  (setq root (strcat (getenv "APPDATA") "\\Eyewear\\" (ew:host) "\\")
        native (strcat root "Native.cuix"))
  (if (and (= (ew:host) "AC") (>= (atof (getvar "ACADVER")) 22.0) (findfile native))
    native (strcat root "Eyewear.mnu")))
(defun ew:visible (bar / item found)
  (vlax-for item bar
    (if (= "EYEWEAR" (strcase (vl-string-subst "" "&" (vla-get-Name item)))) (setq found T)))
  found)
(defun ew:com-menu (path / app groups group popup bar)
  (setq app (vlax-get-acad-object) groups (vla-get-MenuGroups app) bar (vla-get-MenuBar app))
  (setq group (vl-catch-all-apply 'vla-Item (list groups "EYEWEAR")))
  (if (vl-catch-all-error-p group) (setq group (vla-Load groups path)))
  (setq popup (vla-item (vla-get-menus group) 0))
  (if (not (ew:visible bar))
    (vla-InsertInMenuBar popup (max 0 (1- (vla-get-count bar)))))
  (ew:visible bar))
(defun c:EWMENU (/ path result before)
  (setq path (ew:menu-file))
  (if (getvar "MENUBAR") (vl-catch-all-apply 'setvar '("MENUBAR" 1)))
  (if (findfile path)
    (progn
      (setq result (vl-catch-all-apply 'ew:com-menu (list path)))
      (if (or (not result) (vl-catch-all-error-p result))
        (progn
          (if (not (menugroup "EYEWEAR"))
            (progn
              (setq before (getvar "FILEDIA")) (setvar "FILEDIA" 0)
              (vl-catch-all-apply '(lambda () (command "_.MENULOAD" path)))
              (setvar "FILEDIA" before)))
          (if (menugroup "EYEWEAR")
            (vl-catch-all-apply 'menucmd '("P1=+EYEWEAR.POP1"))
            (princ (strcat "\n请使用 MENULOAD 加载：" path))))))
    (princ (strcat "\n未找到菜单：" path)))
  (princ))
(defun c:EWHELP ()
  (alert (strcat "Eyewear  0.1   |   " (ew:host) "  " (getvar "ACADVER")
   "\n\nJP  选择闭合片型。宽度超过 90 mm 时只画十字线并标宽高。"
   "\n宽度不超过 90 mm 时另画原片圆、标直径。R 镜像到右侧（首次默认），L 镜像到左侧，N 不镜像。镜像净距 20 mm。"
   "\n原片直径按正视轮廓外框中心计算，未含加工余量。"
   "\nLK  铰链库：首次按提示导入，点选型号预览，指定圆头中心和角度。命令行输入 -LK。"
   "\n\nYT  先选闭合整片，再选 A 带倾角 / B 无倾角 / C 展平。B、C 原位补画投影。"
   "\nNX  正投影逆向片型（仅供参考）：基弯、面弯、倾斜度，回车自动居中。"
   "\nMK  一体眉框：A 嵌圈、B 前贴、C 吊丝。左右圈型分别点选。"
   "\nTC 智能填充，按最大间隙补线。ZX 直接选单行或多行 TrueType 文字，首次偏差 0.001 mm。"
   "\n常用参数和选项按用户保存，回车沿用提示中的上次值。"
   "\nS2A  样条转圆弧     S2AB  批量转换     HT  锤纹阵列"
   "\n\nEWMENU  恢复菜单。三视图需实体建模和 SOLPROF。")) (princ))
(if (findfile (ew:menu-file)) (c:EWMENU))
(princ)

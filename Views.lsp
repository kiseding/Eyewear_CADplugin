;;;=====================================================================
;;;  三视图.lsp  —  眼镜镜架三视图生成工具
;;;  原版：2011-07-07      重构：v2.0 / 2026-11-10
;;;---------------------------------------------------------------------
;;;  【安装】 AutoCAD 中执行 APPLOAD 加载本文件即可，命令常驻。
;;;  【注意】 本文件必须保存为 ANSI(GBK) 编码，否则中文提示会乱码。
;;;  【命令】 输入 BIN 查看全部命令与当前默认参数。
;;;=====================================================================
;;;  v2.2 YT 运动眼镜一体片。选择正视投影轮廓，支持柱面、球面、圆弧扫掠。
;;;  v2.1 按临时视口的 PV/PH 图层提取可见投影，修复隐藏线残留和错位。
;;;       只在可见块副本上合并重叠或首尾相接的共线段，保留装配分界。
;;;  v2.0 相对 2011 版的改动（全部为修正，不改变原有工艺算法）：
;;;   1. 基弯半径不足时提前拦截，不再因开根号为负而崩溃；
;;;   2. 所有工艺参数加范围校验 <默认值>，回车沿用上次输入；
;;;   3. SS/SD/SR/SF/HR 公共流程合并，同一公式只维护一处；
;;;   4. 拉伸高度按基弯半径自动计算，不再固定 500（大框也能切透）；
;;;   5. 临时布局名与创建方式修正，不再向后续命令泄漏参数；
;;;   6. SOLPROF 后不再盲删"最后一个对象"，改为按句柄差集定位轮廓块；
;;;   7. EE 闭合判断改用标志位与运算，兼容 5/13/21 等组合状态；
;;;   8. RS 单步旋转增加默认项，回车即可结束，不再死循环；
;;;   9. TT 腿套弯曲补全（旋转 + 圆角），并给出失败提示；
;;;  10. 线型未加载时自动从 acad.lin 载入，不再直接报错；
;;;  11. 统一环境保存/恢复与 UNDO 编组，异常退出也能回滚干净。
;;;=====================================================================

(vl-load-com)

;;=====================================================================
;;  0. 全局设置
;;=====================================================================
(setq *ct:ver*    "2.2"
      *ct:base*   523.0   ; 基弯常数 (1.523-1)*1000，对应折射率 1.523 的镜片
      *ct:groove* 0.4     ; 圈前表面高出镜片的台阶量，即镜片落槽深度
      *ct:gapx*   50.0    ; 侧视图与主视图的水平间距
      *ct:gapy*   40.0    ; 俯视图与主视图的垂直间距
      *ct:lay*    "CT_PROJ" ; 生成投影线用的临时布局名
      *ct:last*   nil     ; 上次输入的参数，供回车沿用
)

;;=====================================================================
;;  1. 提示信息（统一前缀，便于在命令行里一眼找到）
;;=====================================================================
(defun ct:msg  (s) (princ (strcat "\n" s)) (princ))
(defun ct:info (s) (princ (strcat "\n  " s)) (princ))
(defun ct:warn (s) (princ (strcat "\n  [!] " s)) (princ))
(defun ct:bad  (s) (princ (strcat "\n  [×] " s)) (princ))

(defun ct:title (s)
  (princ (strcat "\n\n[三视图] " s))
  (princ "\n         --------------------------------------")
  (princ)
)

(defun ct:hint (s) (princ (strcat "\n         " s)) (princ))

;; 数字转字符串：去掉多余的 0
(defun ct:fmt (x / s)
  (if (not (numberp x))
    "?"
    (progn
      (setq s (rtos x 2 4))
      (while (and (vl-string-search "." s)
                  (= "0" (substr s (strlen s) 1)))
        (setq s (substr s 1 (1- (strlen s))))
      )
      (if (= "." (substr s (strlen s) 1))
        (setq s (substr s 1 (1- (strlen s))))
      )
      s
    )
  )
)

;; Store only validated parameter values, never entity names or drawing coordinates.
;; Read on demand so different open drawings see the latest values.
(setq *ct:prefs* "HKEY_CURRENT_USER\\Software\\Eyewear\\Parameters")
(defun ct:def (key fallback / a s value)
  (setq s (vl-catch-all-apply 'vl-registry-read (list *ct:prefs* (vl-symbol-name key))))
  (cond
    ((or (member key *ct:local-only*) (vl-catch-all-error-p s) (null s))
     (if (setq a (assoc key *ct:last*)) (cdr a) fallback))
    ((/= (type s) 'STR) fallback)
    ((= (type fallback) 'STR) s)
    ((not (setq value (distof s 2))) fallback)
    ((= (type fallback) 'INT) (fix value))
    (T value)))
(defun ct:remember (key val / a s result)
  (if (setq a (assoc key *ct:last*))
    (setq *ct:last* (subst (cons key val) a *ct:last*))
    (setq *ct:last* (cons (cons key val) *ct:last*))
  )
  (setq s (cond ((= (type val) 'STR) val) ((= (type val) 'INT) (itoa val)) (T (rtos val 2 12))))
  (setq result (vl-catch-all-apply 'vl-registry-write (list *ct:prefs* (vl-symbol-name key) s)))
  (if (or (null result) (vl-catch-all-error-p result))
    (progn
      (if (not *ct:local-only*) (ct:warn "无法写入用户设置，参数仅在当前图纸会话内记忆。"))
      (if (not (member key *ct:local-only*)) (setq *ct:local-only* (cons key *ct:local-only*))))
    (setq *ct:local-only* (vl-remove key *ct:local-only*)))
  val)
(defun ct:real (key label initial minimum / last-value answer)
  ;; A nil minimum means strictly positive; a zero minimum explicitly permits 0.
  (setq last-value (ct:def key initial))
  (if (if minimum (< last-value minimum) (<= last-value 0.0)) (setq last-value initial))
  (while (not answer)
    (initget (if (equal minimum 0.0) 4 6))
    (setq answer (getreal (strcat "\n" label " <" (ct:fmt last-value) ">: ")))
    (if (null answer) (setq answer last-value))
    (if (and minimum (< answer minimum))
      (progn (ct:warn (strcat "不能小于 " (ct:fmt minimum) "，请重新输入。")) (setq answer nil))))
  (ct:remember key answer))
(defun ct:choice (key options label initial / last-value answer)
  (setq last-value (ct:def key initial))
  (if (not (member last-value options)) (setq last-value initial))
  (initget (apply 'strcat (cons (car options) (mapcar '(lambda (k) (strcat " " k)) (cdr options)))))
  (setq answer (getkword (strcat label " <" last-value ">: ")))
  (ct:remember key (if answer answer last-value)))

;;=====================================================================
;;  2. 运行环境：保存 / 恢复 / 异常中断
;;=====================================================================
(defun ct:begin ()
  (setq *ct:env* (list (getvar "CMDECHO") (getvar "OSMODE")
                       (getvar "PEDITACCEPT") (getvar "DELOBJ")
                       (getvar "CLAYER") *error*)
        *ct:err* nil)
  (setvar "CMDECHO" 0)
  (setvar "OSMODE" 0)
  (if (getvar "PEDITACCEPT") (setvar "PEDITACCEPT" 1))   ; 屏蔽 PEDIT 的"是否转为多段线"追问
  (setvar "DELOBJ" 1)        ; 拉伸后删除源轮廓，避免辅助线残留
  (vl-catch-all-apply '(lambda () (command "_.UNDO" "_BE")))
  (setq *error* ct:on-error)
  (princ)
)

(defun ct:end (/ e)
  (setq e *ct:env*)
  (if e
    (progn
      (vl-catch-all-apply '(lambda () (command "_.UNDO" "_E")))
      (setvar "CMDECHO"     (nth 0 e))
      (setvar "OSMODE"      (nth 1 e))
      (if (nth 2 e) (setvar "PEDITACCEPT" (nth 2 e)))
      (setvar "DELOBJ"      (nth 3 e))
      (vl-catch-all-apply 'setvar (list "CLAYER" (nth 4 e)))
      (setq *error* (nth 5 e))
    )
  )
  (setq *ct:env* nil)
  (princ)
)

;; 真正的 *error* 处理（Esc、意外错误都会走这里）
(defun ct:on-error (msg)
  (ct:end)
  (if (and msg (not (member msg '("函数被取消" "Function cancelled" "quit / exit abort"))))
    (ct:bad (strcat "命令中断：" msg))
  )
  (princ)
)

;; 主动中止：记录可读原因后抛出错误，由 ct:guard 统一收尾并提示
(defun ct:abort (msg)
  (setq *ct:err* msg)
  (/ 1 0)
)

;; 统一的命令外壳：开始 → 执行 → 收尾 → 报告
(defun ct:guard (fn / r m)
  (ct:begin)
  (setq r (vl-catch-all-apply fn nil))
  (if *ct:env* (ct:end))
  (if (vl-catch-all-error-p r)
    (progn
      (setq m (vl-catch-all-error-message r))
      (cond
        (*ct:err*
         (ct:bad (strcat "已中止：" *ct:err*)))
        ((member m '("函数被取消" "Function cancelled" "quit / exit abort" "用户取消"))
         (ct:info "已取消，图形保持原样。"))
        (T
         (ct:bad (strcat "已中止：" m)))
      )
      (if (not (member m '("函数被取消" "Function cancelled" "quit / exit abort")))
        (ct:info "可执行 U 撤销上一步。")
      )
    )
  )
  (setq *ct:err* nil)
  (princ)
)

;;=====================================================================
;;  3. 交互输入
;;=====================================================================
;; 带默认值与范围校验的实数输入
(defun ct:num (label unit def lo hi / v ok)
  (if (or (< def lo) (> def hi)) (setq def nil))
  (setq ok nil)
  (while (not ok)
    (if (null def) (initget 1))
    (setq v (getreal (strcat "\n    " label " " unit " <" (ct:fmt def) ">: ")))
    (cond
      ((null v)                  (setq v def ok T))
      ((and (>= v lo) (<= v hi)) (setq ok T))
      (T (ct:bad (strcat label " 应在 " (ct:fmt lo) " ~ " (ct:fmt hi)
                         " " unit " 之间，当前输入 " (ct:fmt v) " 无效，请重新输入。")))
    )
  )
  v
)

;; 选一条圈型线（自动过滤非曲线对象）
(defun ct:curvep (name)
  (member name '("LWPOLYLINE" "POLYLINE" "CIRCLE" "ELLIPSE" "SPLINE"))
)

(defun ct:closedp (e / ed typ f)
  (setq ed (entget e) typ (cdr (assoc 0 ed)))
  (cond
    ((member typ '("CIRCLE" "ELLIPSE")) T)
    ((member typ '("LWPOLYLINE" "POLYLINE"))
     (setq f (cdr (assoc 70 ed)))
     (= 1 (logand 1 (if f f 0)))
    )
    (T nil)
  )
)

(defun ct:pick (prompt / e ok)
  (setq ok nil)
  (while (not ok)
    (if (setq e (entsel prompt))
      (cond
        ((not (ct:curvep (cdr (assoc 0 (entget (car e))))))
         (ct:bad "所选对象不是圈型线，请选：轻多段线 / 圆 / 椭圆。"))
        ((not (ct:closedp (car e)))
         (ct:bad "所选线条未闭合，请先用 EE 命令闭合后再选。"))
        (T (setq ok T))
      )
      (ct:warn "没有选中任何对象，请重新选择（按 Esc 可退出）。")
    )
  )
  (car e)
)

;; 只选对象、不要求闭合（前框线、外圈线等）
(defun ct:pick-open (prompt / e ok)
  (setq ok nil)
  (while (not ok)
    (if (setq e (entsel prompt))
      (if (ct:curvep (cdr (assoc 0 (entget (car e)))))
        (setq ok T)
        (ct:bad "所选对象不是线条，请重选。")
      )
      (ct:warn "没有选中任何对象，请重新选择（按 Esc 可退出）。")
    )
  )
  (car e)
)

;;=====================================================================
;;  4. 几何工具
;;=====================================================================
;; 包围盒 → (minx miny maxx maxy)
;;   圆 / 椭圆 / 无弧段多段线：直接由 DXF 精确计算，不依赖 ActiveX
;;   含弧段多段线 / 块 / 样条：改用 ActiveX，失败时退回顶点包围盒
(defun ct:bb (e / ed typ r a b)
  (setq ed (entget e) typ (cdr (assoc 0 ed)))
  (cond
    ((= typ "CIRCLE")
     (setq r (cdr (assoc 40 ed)))
     (setq ed (cdr (assoc 10 ed)))
     (list (- (car ed) r) (- (cadr ed) r) (+ (car ed) r) (+ (cadr ed) r))
    )
    ((= typ "ELLIPSE") (ct:bb-ellipse ed))
    ((and (= typ "LWPOLYLINE") (not (ct:has-bulge ed)))
     (ct:bb-pts ed))
    (T
     (setq r (vl-catch-all-apply
               '(lambda ()
                  (setq ed (vlax-ename->vla-object e))
                  (vla-getboundingbox ed 'a 'b)
                  (list (car (vlax-safearray->list a)) (cadr (vlax-safearray->list a))
                        (car (vlax-safearray->list b)) (cadr (vlax-safearray->list b))))))
     (if (or (vl-catch-all-error-p r) (null r) (null (car r)))
       (if (= typ "LWPOLYLINE") (ct:bb-pts (entget e)) nil)
       r
     )
    )
  )
)

;; 多段线是否含弧段
(defun ct:has-bulge (ed / r)
  (setq r nil)
  (foreach p ed
    (if (and (= 42 (car p)) (/= 0.0 (cdr p))) (setq r T))
  )
  r
)

;; 由顶点求包围盒
(defun ct:bb-pts (ed / pts xs ys)
  (setq pts (mapcar 'cdr (vl-remove-if-not '(lambda (p) (= (car p) 10)) ed)))
  (if (null pts)
    nil
    (progn
      (setq xs (mapcar 'car pts) ys (mapcar 'cadr pts))
      (list (apply 'min xs) (apply 'min ys) (apply 'max xs) (apply 'max ys))
    )
  )
)

;; 椭圆包围盒：10 圆心，11 长轴端点(相对圆心)，40 短轴/长轴比
(defun ct:bb-ellipse (ed / c ax ay q aa ab ux uy vx vy dx dy)
  (setq c  (cdr (assoc 10 ed))
        ax (car (cdr (assoc 11 ed)))
        ay (cadr (cdr (assoc 11 ed)))
        q  (if (cdr (assoc 40 ed)) (cdr (assoc 40 ed)) 1.0)
        aa (sqrt (+ (* ax ax) (* ay ay)))
        ab (* aa q)
        ux (/ ax aa)
        uy (/ ay aa)                 ; 长轴单位方向
        vx (- 0.0 uy)
        vy ux                        ; 短轴单位方向
        dx (sqrt (+ (* aa aa ux ux) (* ab ab vx vx)))
        dy (sqrt (+ (* aa aa uy uy) (* ab ab vy vy))))
  (list (- (car c) dx) (- (cadr c) dy) (+ (car c) dx) (+ (cadr c) dy))
)

;; 弦高（垂度）：已知半径与半弦长，求弧顶到弦的距离；半径不足时返回 0
(defun ct:sag (R c)
  (if (and R c (> R 0) (>= R (abs c)))
    (- R (sqrt (- (* R R) (* c c))))
    0.0
  )
)

(defun ct:solidp (e / d)
  (and e (setq d (entget e)) (= "3DSOLID" (cdr (assoc 0 d))))
)
(defun ct:new-ent (old / e)
  (setq e (entlast))
  (if (equal e old) nil e)
)

;; 球体
(defun ct:sphere (c r / e)
  (if (<= r 0.0)
    (ct:abort (strcat "球体半径为 " (ct:fmt r) "mm，不是正数。请检查圈厚度与镜弯。"))
  )
  (command "_.SPHERE" c r)
  (setq e (entlast))
  (if (not (ct:solidp e))
    (ct:abort (strcat "创建球体失败（半径 " (ct:fmt r) "mm）。"))
  )
  e
)

;; 拉伸闭合轮廓
(defun ct:extrude (prof h / e)
  (command "_.EXTRUDE" prof "" h)
  (setq e (entlast))
  (if (or (not (ct:solidp e)) (equal e prof))
    (ct:abort "拉伸失败：轮廓线可能自交或有重叠段，请用 EE 检查后重试。")
  )
  e
)

;; 布尔运算
;;   注意：AutoCAD 的布尔运算可能沿用第一个实体的图元名，
;;   所以这里不能靠"图元名是否变化"判断成败，只能校验结果类型。
(defun ct:bool (op a b / e r)
  (setq r (vl-catch-all-apply
            '(lambda ()
               (cond
                 ((= op "SUB") (command "_.SUBTRACT" a "" b ""))
                 ((= op "INT") (command "_.INTERSECT" a b ""))
               ))))
  (setq e (entlast))
  (if (or (vl-catch-all-error-p r) (not (ct:solidp e)))
    (ct:abort (strcat "布尔运算失败："
                      (if (= op "SUB") "两个实体没有可减去的部分"
                                      "两个实体没有交叠")
                      "。请检查镜弯、厚度与圈宽是否匹配。"))
  )
  e
)

;; 球壳：内半径 rIn、外半径 rOut
(defun ct:shell (c rIn rOut / a b)
  (setq a (ct:sphere c rIn)
        b (ct:sphere c rOut))
  (ct:bool "SUB" b a)
)

;; 环形实体：由内、外两条闭合曲线切出 (rIn ~ rOut) 的球面带
(defun ct:ring (inner outer c rIn rOut / e1 e2 p s)
  (setq e1 (ct:extrude inner (+ rOut 50.0))
        e2 (ct:extrude outer (+ rOut 50.0))
        p  (ct:bool "SUB" e2 e1)
        s  (ct:shell c rIn rOut))
  (ct:bool "INT" p s)
)

;; 片状实体：由一条闭合曲线切出 (rIn ~ rOut) 的球面片
(defun ct:disc (prof c rIn rOut / e s)
  (setq e (ct:extrude prof (+ rOut 50.0))
        s (ct:shell c rIn rOut))
  (ct:bool "INT" e s)
)

;; 取一个肯定在包围盒外面的点，用作偏移方向参考
(defun ct:outside (bb / cx cy)
  (setq cx (/ (+ (car bb) (nth 2 bb)) 2.0)
        cy (/ (+ (cadr bb) (nth 3 bb)) 2.0))
  (list (+ cx (* 1.5 (- (car bb) cx)))
        (+ cy (* 1.5 (- (cadr bb) cy))))
)

;; 偏移闭合曲线（向外扩）；方向反了会自动换侧重试一次
(defun ct:offset (e dist pt / before r b1 b2 w1 w2 cx cy pt2)
  (setq b1 (ct:bb e))
  (setq before (entlast))
  (command "_.OFFSET" dist e pt "")
  (setq r (ct:new-ent before))
  (if (null r)
    (ct:abort (strcat "偏移失败：圈宽 " (ct:fmt dist) "mm 过大或圈型线自交。"))
  )
  ;; 检查是否向内偏移：结果比原图小就换到对侧重来
  (setq b2 (ct:bb r))
  (if (and b1 b2
           (< (- (nth 2 b2) (car b2)) (- (nth 2 b1) (car b1))))
    (progn
      (vl-catch-all-apply '(lambda () (command "_.ERASE" r "")))
      (setq cx (/ (+ (car b1) (nth 2 b1)) 2.0)
            cy (/ (+ (cadr b1) (nth 3 b1)) 2.0))
      (setq pt2 (list (- (* 2.0 cx) (car pt)) (- (* 2.0 cy) (cadr pt))))
      (setq before (entlast))
      (command "_.OFFSET" dist e pt2 "")
      (setq r (ct:new-ent before))
      (if (null r) (ct:abort "偏移失败：无法确定偏移方向，请检查圈型线是否自交。"))
    )
  )
  r
)

;; 原位复制单个对象，返回副本
(defun ct:clone (e / before r)
  (setq before (entlast))
  (command "_.COPY" e "" '(0 0 0) '(0 0 0))
  (setq r (ct:new-ent before))
  (if (null r) (ct:abort "复制对象失败。"))
  r
)

;; 复制整组
(defun ct:clone-set (ss / i res)
  (setq i 0 res (ssadd))
  (repeat (sslength ss)
    (ssadd (ct:clone (ssname ss i)) res)
    (setq i (1+ i))
  )
  res
)

(defun ct:rot3d (ss axis pt ang)
  (command "_.ROTATE3D" ss "" axis pt ang)
)

;;=====================================================================
;;  5. 三视图排布内核
;;     objs : 主视对象选择集（会被旋转成俯视图）
;;     cfg  : (cx cy tilt face rmove rsag h2 h3 thk)
;;       tilt 倾斜度  face 面弯  rmove 视图间距基准半径
;;       rsag 弦高补偿半径  h2/h3 圈型高/宽  thk 厚度（俯视图上抬量）
;;=====================================================================
(defun ct:place (objs cfg / side all cx cy tilt face rm rs h2 h3 thk p0 p1 p2 p3 s1 s4 i)
  (setq cx   (nth 0 cfg) cy   (nth 1 cfg) tilt (nth 2 cfg) face (nth 3 cfg)
        rm   (nth 4 cfg) rs   (nth 5 cfg) h2   (nth 6 cfg) h3   (nth 7 cfg)
        thk  (nth 8 cfg))
  (setq side (ct:clone-set objs))
  ;; 原始一组 → 绕 X 轴转 90+倾斜 → 俯视图
  (ct:rot3d objs "_X" (list cx cy 0.0) (+ 90.0 tilt))
  ;; 副本一组 → 绕 Y 轴转 270+面弯 → 侧视图
  (ct:rot3d side "_Y" (list cx cy 0.0) (- 360.0 (- 90.0 face)))
  ;; 平移到标准三视图位置
  (setq p0 (list (- cx rm) cy) p1 (list (+ cx *ct:gapx*) cy))
  (setq p2 (list cx (- cy rm)) p3 (list cx (+ cy *ct:gapy*)))
  (command "_.MOVE" side "" p0 p1)
  (command "_.MOVE" objs "" p2 p3)
  ;; 用弦高补偿因镜弯弧面造成的投影位移
  (setq s1 (ct:sag rs (/ h2 2.0)))
  (setq s4 (ct:sag rs (/ h3 2.0)))
  (command "_.ROTATE" side ""
           (list (+ (+ cx *ct:gapx*) s1) (- cy (/ h2 2.0))) tilt)
  (command "_.ROTATE" objs ""
           (list (- cx (/ h3 2.0)) (+ thk (+ s4 (+ cy *ct:gapy*)))) face)
  ;; 返回两组的合并集合，供投影使用
  (setq all (ssadd) i 0)
  (repeat (sslength objs) (ssadd (ssname objs i) all) (setq i (1+ i)))
  (setq i 0)
  (repeat (sslength side) (ssadd (ssname side i) all) (setq i (1+ i)))
  all
)

;;=====================================================================
;;  6. 投影线提取（SOLPROF）
;;=====================================================================
;; SOLPROF 写入模型空间，块本身是匿名块，PV/PH 是图层名。
(defun ct:project (objs lay / vp id pv ph vis hid)
  (setvar "CTAB" lay)
  (if (= 1 (getvar "CVPORT"))
    (progn
      (if (not (ssget "_X" (list '(0 . "VIEWPORT") (cons 410 lay) '(-4 . ">") '(69 . 1))))
        (command "_.MVIEW" "_Fit"))
      (command "_.MSPACE")))
  (if (or (= 1 (getvar "CVPORT"))
          (not (setq vp (ssget "_X" (list '(0 . "VIEWPORT") (cons 410 lay)
                                           (cons 69 (getvar "CVPORT")))))))
    (ct:abort "无法激活临时视口。"))
  (setq id (cdr (assoc 5 (entget (ssname vp 0))))
        pv (strcat "PV-" id) ph (strcat "PH-" id))
  (if (or (tblsearch "LAYER" pv) (tblsearch "LAYER" ph))
    (ct:abort "本次视口的投影图层已存在，请重新生成。"))
  (command "_.UCS" "_World")
  (command "_.PLAN" "_World")
  (command "_.SOLPROF")
  (if (= 0 (logand 1 (getvar "CMDACTIVE"))) (ct:abort "此版本未启用 SOLPROF，请使用具备实体建模功能的版本。"))
  (command objs "")
  (repeat 3 (if (= 1 (logand 1 (getvar "CMDACTIVE"))) (command "_Yes")))
  (if (= 1 (logand 1 (getvar "CMDACTIVE")))
    (progn (command) (ct:abort "本机 SOLPROF 的提示不兼容。")))
  (setq vis (ssget "_X" (list '(0 . "INSERT") '(410 . "Model") (cons 8 pv)))
        hid (ssget "_X" (list '(0 . "INSERT") '(410 . "Model") (cons 8 ph))))
  (if (or (not vis) (/= 1 (sslength vis)))
    (ct:abort "未取得唯一可见轮廓，已停止对位。"))
  (if hid (command "_.ERASE" hid ""))
  (ssname vis 0)
)

;; 该图层在本次 SOLPROF 前不存在，排除原始 INSERT，只取副本炸出的线。
(defun ct:pieces (lay)
  (ssget "_X" (list '(410 . "Model") (cons 8 lay) '(0 . "~INSERT"))))

(defun ct:reblock (prof lay / copy ss n name ref)
  (setq name (strcat "CT_" lay))
  (if (not (tblsearch "BLOCK" name))
    (progn
      (setq copy (ct:clone prof))
      (command "_.EXPLODE" copy)
      (if (entget copy)
        (entdel copy)
        (if (and (setq ss (ct:pieces lay)) (> (setq n (sslength ss)) 1))
          (progn
            (command "_.-OVERKILL" ss "" "_O" 0.000001 "_T" "_Y" "_E" "_Y" "_D")
            (if (and (setq ss (ct:pieces lay)) (< (sslength ss) n))
              (progn
                (command "_.-BLOCK" name '(0.0 0.0 0.0) ss "")
                (if (and (tblsearch "BLOCK" name)
                         (entmake (list '(0 . "INSERT") (cons 2 name) (cons 8 lay)
                                        '(10 0.0 0.0 0.0))))
                  (setq ref (entlast))))))))))
  ref)

(defun ct:clean (prof / lay ref ss)
  (setq lay (cdr (assoc 8 (entget prof)))
        ref (vl-catch-all-apply 'ct:reblock (list prof lay)))
  (if (setq ss (ct:pieces lay)) (command "_.ERASE" ss ""))
  (cond
    ((vl-catch-all-error-p ref) (ct:warn "已保留原可见轮廓，未合并线段。") prof)
    (ref (entdel prof) ref)
    (T prof)))

;; 只清理由本次命令创建的布局。3C 保留用户选取的源实体。
(defun ct:solprof (objs temporary / lay old layouts n prof)
  (setq old (getvar "CTAB") layouts (cdr (assoc -1 (dictsearch (namedobjdict) "ACAD_LAYOUT")))
        lay *ct:lay* n 0)
  (while (dictsearch layouts lay)
    (setq n (1+ n) lay (strcat *ct:lay* "_" (itoa n))))
  (command "_.-LAYOUT" "_New" lay)
  (if (not (dictsearch layouts lay)) (ct:abort "未能创建临时布局。"))
  (setq prof (vl-catch-all-apply 'ct:project (list objs lay)))
  (setvar "CTAB" old)
  (command "_.-LAYOUT" "_Delete" lay)
  (if (vl-catch-all-error-p prof)
    (ct:abort (if *ct:err* *ct:err* (vl-catch-all-error-message prof))))
  (if temporary (command "_.ERASE" objs ""))
  (if (and (= (ew:host) "AC") (>= (atof (getvar "ACADVER")) 18.2)) (ct:clean prof) prof)
)

;; 无 ActiveX 时，从二维圆弧/椭圆弧上取端点和落在弧段内的极值点。
(defun ct:arc-pts (d / cen u v k lo hi ax ay par pts)
  (setq cen (cdr (assoc 10 d)))
  (if (= "ELLIPSE" (cdr (assoc 0 d)))
    (setq u (cdr (assoc 11 d)) k (* (cdr (assoc 40 d)) (cadddr (assoc 210 d)))
          lo (cdr (assoc 41 d)) hi (cdr (assoc 42 d)))
    (progn
      (setq cen (trans cen (cdr (assoc 210 d)) 0)
            u (trans (list (cdr (assoc 40 d)) 0.0 0.0) (cdr (assoc 210 d)) 0 T)
            k (cadddr (assoc 210 d)))
      (if (= "CIRCLE" (cdr (assoc 0 d)))
        (setq lo 0.0 hi (* 2.0 pi))
        (setq lo (cdr (assoc 50 d)) hi (cdr (assoc 51 d))))))
  (setq v (list (* (- k) (cadr u)) (* k (car u)))
        ax (atan (car v) (car u)) ay (atan (cadr v) (cadr u)))
  (if (< hi lo) (setq hi (+ hi (* 2.0 pi))))
  (foreach par (list lo hi ax ay (+ ax pi) (+ ay pi))
    (while (< par lo) (setq par (+ par (* 2.0 pi))))
    (if (<= par hi)
      (setq pts (cons (list (+ (car cen) (* (car u) (cos par)) (* (car v) (sin par)))
                            (+ (cadr cen) (* (cadr u) (cos par)) (* (cadr v) (sin par)))) pts))))
  pts)

;; 仅用于刚生成、原点插入、无缩放和旋转的平面投影块。样条按控制点包络。
(defun ct:profile-bb (prof / bb e d typ pts p xs ys ok)
  (if (setq bb (ct:bb prof)) bb
    (progn
      (setq e (cdr (assoc -2 (tblsearch "BLOCK" (cdr (assoc 2 (entget prof)))))) ok T)
      (while (and ok e)
        (setq d (entget e) typ (cdr (assoc 0 d)))
        (cond
          ((= typ "LINE") (setq pts (cons (cdr (assoc 10 d)) (cons (cdr (assoc 11 d)) pts))))
          ((member typ '("ARC" "CIRCLE" "ELLIPSE")) (setq pts (append (ct:arc-pts d) pts)))
          ((= typ "SPLINE") (foreach p d (if (= 10 (car p)) (setq pts (cons (cdr p) pts)))))
          (T (setq ok nil)))
        (setq e (entnext e)))
      (if (and ok pts)
        (progn (setq xs (mapcar 'car pts) ys (mapcar 'cadr pts))
               (list (apply 'min xs) (apply 'min ys) (apply 'max xs) (apply 'max ys)))))))

;; 把轮廓块对齐到目标点（块的包围盒左下角 → tgt）
(defun ct:align (prof tgt / bb)
  (if prof
    (if (setq bb (ct:profile-bb prof))
      (command "_.MOVE" prof "" (list (car bb) (cadr bb) 0.0)
               (list (if (car tgt) (car tgt) (car bb)) (cadr tgt) 0.0))
      (ct:warn "无法读取轮廓块范围，未能自动对位，请手动移动。")
    )
  )
)

;;=====================================================================
;;  7. 参数录入
;;=====================================================================
(defun ct:ask-jw ()
  (ct:remember 'JW (ct:num "镜弯(基弯)" "D" (ct:def 'JW 6.00) 0.50 20.00))
)
(defun ct:ask-face ()
  (ct:remember 'FACE (ct:num "面弯" "°" (ct:def 'FACE 0.00) -30.00 30.00))
)
(defun ct:ask-tilt ()
  (ct:remember 'TILT (ct:num "倾斜度" "°" (ct:def 'TILT 8.00) -30.00 30.00))
)
(defun ct:ask-thk ()
  (ct:remember 'THK (ct:num "圈厚度" "mm" (ct:def 'THK 3.00) 0.30 30.00))
)
(defun ct:ask-lens ()
  (ct:remember 'LENS (ct:num "镜片厚度" "mm" (ct:def 'LENS 2.00) 0.30 30.00))
)
(defun ct:ask-wid ()
  (ct:remember 'WID (ct:num "圈宽度" "mm" (ct:def 'WID 5.00) 0.30 40.00))
)
(defun ct:ask-tw ()
  (ct:remember 'TW (ct:num "前框厚度" "mm" (ct:def 'TW 3.00) 0.30 30.00))
)

;; 基弯半径校验：曲面必须盖得住圈型
(defun ct:check-r (jw hw hh / R lim)
  (setq R (/ *ct:base* jw))
  (setq lim (max hw hh))
  (if (<= R lim)
    (ct:abort (strcat "镜弯 " (ct:fmt jw) "D 对应基弯半径 R=" (ct:fmt R)
                      "mm，小于圈型半尺寸 " (ct:fmt lim) "mm，球面盖不住圈型。"
                      "请把镜弯改小到 " (ct:fmt (/ *ct:base* (* lim 1.1))) "D 以下。"))
  )
  R
)

;; 圈厚度必须小于前表面半径
(defun ct:check-h (R1 h)
  (if (>= h R1)
    (ct:abort (strcat "圈厚度 " (ct:fmt h) "mm 大于等于前表面半径 "
                      (ct:fmt R1) "mm，球壳厚度不足。请减小圈厚度或放缓镜弯。"))
  )
  (- R1 h)
)

;;=====================================================================
;;  8. 命令：SS  整圈三视图（圈 + 镜片）
;;=====================================================================
(defun c:ss (/ rim bb cx cy h2 h3 hw hh jw face tilt h w R2 R1 R outer objs tgt)
  (ct:guard
    '(lambda ()
       (ct:title "整圈三视图（圈 + 镜片）")
       (ct:hint "选一条闭合的圈型线：轻多段线 / 圆 / 椭圆")

       (setq rim (ct:pick "\n    >> 选择圈型线: "))
       (setq bb (ct:bb rim))
       (setq cx (/ (+ (car bb) (nth 2 bb)) 2.0)
             cy (/ (+ (cadr bb) (nth 3 bb)) 2.0)
             h2 (- (nth 3 bb) (cadr bb))
             h3 (- (nth 2 bb) (car bb)))
       (setq hw (/ h3 2.0) hh (/ h2 2.0))

       (ct:hint "请输入工艺参数（< > 内为默认值，直接回车沿用）")
       (setq jw   (ct:ask-jw)
             face (ct:ask-face)
             h    (ct:ask-thk)
             w    (ct:ask-wid)
             tilt (ct:ask-tilt))

       (setq R2 (ct:check-r jw hw hh))
       (setq R1 (+ R2 *ct:groove*))
       (setq R  (ct:check-h R1 h))

       (ct:info (strcat "基弯半径 R=" (ct:fmt R2) "mm，圈厚 " (ct:fmt h)
                        "mm，圈宽 " (ct:fmt w) "mm，圈体半径 " (ct:fmt R)
                        "~" (ct:fmt R1) "mm"))

       ;; 外圈线（临时）：向外偏移圈宽
       (setq outer (ct:offset rim w (ct:outside bb)))
       (setq tgt (list (car (ct:bb outer)) (cadr (ct:bb outer)) 0.0))

       (setq objs (ssadd))
       ;; 圈：内圈用圈型线副本，外圈用偏移线（两者都会被拉伸消耗）
       (ssadd (ct:ring (ct:clone rim) outer (list cx cy 0.0) R R1) objs)
       ;; 镜片
       (ssadd (ct:disc (ct:clone rim) (list cx cy 0.0) R R2) objs)

       (setq objs (ct:place objs (list cx cy tilt face R2 R2 h2 h3 h)))
       (ct:align (ct:solprof objs T) tgt)

       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  镜弯 " (ct:fmt jw) "D (R" (ct:fmt R2)
                       ")  面弯 " (ct:fmt face) "°  倾斜 " (ct:fmt tilt) "°"))
       (ct:info "已生成：主视图（原图）+ 侧视图（右）+ 俯视图（上）")
     )
  )
)

;;=====================================================================
;;  9. 命令：SD  镜片三视图
;;=====================================================================
(defun c:sd (/ rim bb cx cy h2 h3 hw hh jw face tilt h R2 R1 objs tgt)
  (ct:guard
    '(lambda ()
       (ct:title "镜片三视图")
       (ct:hint "选一条闭合的镜片轮廓线")

       (setq rim (ct:pick "\n    >> 选择镜片轮廓线: "))
       (setq bb (ct:bb rim))
       (setq cx (/ (+ (car bb) (nth 2 bb)) 2.0)
             cy (/ (+ (cadr bb) (nth 3 bb)) 2.0)
             h2 (- (nth 3 bb) (cadr bb))
             h3 (- (nth 2 bb) (car bb)))
       (setq hw (/ h3 2.0) hh (/ h2 2.0))

       (ct:hint "请输入工艺参数（< > 内为默认值，直接回车沿用）")
       (setq jw   (ct:ask-jw)
             face (ct:ask-face)
             h    (ct:ask-lens)
             tilt (ct:ask-tilt))

       (setq R2 (ct:check-r jw hw hh))
       (setq R1 (ct:check-h R2 h))

       (ct:info (strcat "基弯半径 R=" (ct:fmt R2) "mm，镜片厚 " (ct:fmt h)
                        "mm，后表面 R=" (ct:fmt R1) "mm"))

       (setq objs (ssadd))
       (ssadd (ct:disc (ct:clone rim) (list cx cy 0.0) R1 R2) objs)

       (setq objs (ct:place objs (list cx cy tilt face R2 R2 h2 h3 h)))
       (setq tgt (list (car bb) (cadr bb) 0.0))
       (ct:align (ct:solprof objs T) tgt)

       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  镜弯 " (ct:fmt jw) "D (R" (ct:fmt R2)
                       ")  镜片厚 " (ct:fmt h) "mm"))
     )
  )
)

;;=====================================================================
;; 9A. YT 运动眼镜一体片，横向为 X，纵向为 Y，凸面朝 +Z。
;;=====================================================================
(defun ct:yt-bends (mode / dx dy s pos ok)
  (setq dx (ct:def 'YTX 6.0) dy (ct:def 'YTY 3.0))
  (if (= mode "S")
    (progn
      (while (not ok)
        (setq s (getstring (strcat "\n    横弯*纵弯 D <" (ct:fmt dx) "*" (ct:fmt dy) ">: "))
              s (vl-string-translate "xX" "**" (vl-string-subst "*" "×" s)))
        (cond
          ((= s "") (setq ok T))
          ((and (setq pos (vl-string-search "*" s)) (> pos 0)
                (setq dx (distof (substr s 1 pos) 2))
                (setq dy (distof (substr s (+ 2 pos)) 2))
                (<= 0.5 dx 20.0) (<= 0.5 dy 20.0)) (setq ok T))
          (T (setq dx (ct:def 'YTX 6.0) dy (ct:def 'YTY 3.0))
             (ct:warn "请输入横弯*纵弯，如 6*3 或 6.5*3。每项 0.5 至 20。"))))
      (ct:remember 'YTY dy))
    (setq dx (ct:num (if (= mode "Z") "横弯" "球面基弯") "D" dx 0.5 20.0)
          dy (if (= mode "Z") 0.0 dx)))
  (ct:remember 'YTX dx)
  (list dx dy))

;; 在 XY 平面构造竖截面，内外圆弧同心。纵弯为 0 时用两条平行直线。
;; 截面绕 -Y 旋转半周，外表面水平截圆半径 = Rx - Ry + sqrt(Ry^2 - y^2)。
(defun ct:yt-section (cx cy rx ry th hh / half a b u v xo xi bo bi)
  (if (or (<= rx th) (and ry (<= ry (+ hh th))))
    (ct:abort "纵向半径或厚度不足以覆盖整片，请减小弯度或片厚。"))
  (setq half (+ hh (if ry (min 0.1 (* 0.25 (- ry th hh))) 0.1)))
  (if ry
    (progn
      (setq a ry b (- ry th)
            u (sqrt (- (* a a) (* half half))) v (sqrt (- (* b b) (* half half)))
            xo (+ (- rx ry) u) xi (+ (- rx ry) v)
            bo (/ half (+ a u)) bi (/ (- half) (+ b v))))
    (setq xo rx xi (- rx th) bo 0.0 bi 0.0))
  (if (<= xi 0.0) (ct:abort "截面越过旋转轴，请减小弯度。"))
  (if (not (entmake
       (list '(0 . "LWPOLYLINE") '(100 . "AcDbEntity") '(100 . "AcDbPolyline")
             '(90 . 4) '(70 . 1) '(38 . 0.0)
             (list 10 (+ cx xo) (- cy half)) (cons 42 bo)
             (list 10 (+ cx xo) (+ cy half)) '(42 . 0.0)
             (list 10 (+ cx xi) (+ cy half)) (cons 42 bi)
             (list 10 (+ cx xi) (- cy half)) '(42 . 0.0))))
    (ct:abort "无法构造一体片截面。"))
  (entlast))

;; 只接受本次生成的实体。两工具体求交后，AutoCAD 可能复用第一个图元。
(defun ct:yt-solid (rim cx cy rx ry th hw hh / limit sec shell dup ext)
  (if (and ry (<= (- ry th) hh))
    (ct:abort "纵弯太大，后表面无法覆盖镜片高度。"))
  (setq limit (- rx th (if ry (ct:sag (- ry th) hh) 0.0)))
  (if (<= limit hw)
    (ct:abort (strcat "按正视外框保守校验，当前弯度和厚度可覆盖宽度须小于 "
                      (ct:fmt (* 2.0 (max 0.0 limit))) " mm，请核对弯度和正视宽度。")))
  (setq sec (ct:yt-section cx cy rx ry th hh))
  (command "_.REVOLVE" sec "" (list cx cy 0.0) (list cx (- cy 1.0) 0.0) 180.0)
  (setq shell (entlast))
  (if (or (not (ct:solidp shell)) (entget sec))
    (ct:abort "截面旋转失败，请检查实体模式。"))
  (setq dup (ct:clone rim))
  (command "_.EXTRUDE" dup "" (+ rx 1.0))
  (setq ext (entlast))
  (if (or (not (ct:solidp ext)) (equal ext shell) (entget dup))
    (ct:abort "轮廓拉伸失败，请检查轮廓是否闭合、自交。"))
  (command "_.INTERSECT" ext shell "")
  (cond ((and (ct:solidp ext) (not (entget shell))) ext)
        ((and (ct:solidp shell) (not (entget ext))) shell)
        (T (ct:abort "一体片与轮廓求交失败，请检查轮廓和弯度。"))))

;; 以凸面顶点为旋转中心。上、右两组按整片宽高各留至少 15 mm。
(defun ct:yt-place (solid cx cy rx hw hh tilt / top side pivot gap)
  (setq top (ssadd solid) side (ct:clone-set top) pivot (list cx cy rx)
        gap (+ 15.0 (* hh (abs (sin (* pi (/ tilt 180.0)))))))
  (ct:rot3d top "_X" pivot (+ 90.0 tilt))
  (ct:rot3d side "_Y" pivot 270.0)
  (if (/= tilt 0.0) (command "_.ROTATE" side "" pivot tilt))
  (command "_.MOVE" top "" pivot (list cx (+ cy hh gap) 0.0))
  (command "_.MOVE" side "" pivot (list (+ cx hw gap) cy 0.0))
  (ssadd (ssname side 0) top))

;; Return a retry message for invalid selections, but abort for worker failures.
(defun ct:yt-read (f kind / row meta n p model front)
  (setq row (read-line f))
  (cond
    ((or (null row) (= row "INPUT")) (ct:abort "无法转换轮廓，请确认使用 0.1 版几何组件。"))
    ((= kind "CHECK")
     (cond ((= row "OK 0") (eg:values (read-line f)))
           ((wcmatch row "CROSS*") "轮廓自交或重叠，请重选。")
           ((wcmatch row "GAP*") "轮廓首尾不相接，请重选。")
           (T "轮廓无法围成有效面积，请重选。")))
    ((= row "SHIELD") (ct:abort "轮廓超出曲面范围，请检查轮廓类型、宽高和弯度。"))
    ((= row "FOLD") (ct:abort "投影翻折或超出可见曲面，请核对倾角方向和弯度。"))
    ((= row "CENTER_YT") (ct:abort "无法还原居中片型，请核对倾角和投影基准。"))
    ((/= row "OK 0") (eg:report row))
    (T
     (setq meta (eg:values (read-line f)) n (fix (car meta)))
     (if (or (/= 7 (length meta)) (< n 3)) (ct:abort "一体片尺寸数据无效。"))
     (repeat n
       (setq p (eg:values (read-line f)))
       (if (/= 4 (length p)) (ct:abort "一体片轮廓数据无效。"))
       (if (/= kind "B") (setq model (cons (list 10 (car p) (cadr p)) model)))
       (if (/= kind "A") (setq front (cons (cons 10 (cddr p)) front))))
     (list meta (reverse model) (reverse front)))))

;; Convert the input into a cutting profile and a front projection in drawing coordinates.
(defun ct:yt-convert (rim kind rx ry tilt / exe file f result)
  (setq exe (strcat (getenv "APPDATA") "\\Eyewear\\Eyewear.Geometry.exe"))
  (if (not (findfile exe)) (ct:abort "缺少几何组件，请运行 Eyewear 0.1 安装 / 修复。"))
  (setq file (vl-filename-mktemp "EyewearYT" nil ".dat")
        result (vl-catch-all-apply
          '(lambda ()
             (setq f (open file "w"))
             (write-line "YT" f) (write-line (eg:num rx) f) (write-line kind f)
             (write-line (eg:xy (list (if ry ry 0.0) tilt)) f)
             (eg:curve f rim)
             (close f) (setq f nil)
             (eg:worker exe file)
             (setq f (open (strcat file ".out") "r"))
             (ct:yt-read f kind)) nil))
  (eg:clean f file)
  (if (vl-catch-all-error-p result)
    (ct:abort (if *ct:err* *ct:err* (strcat "一体片换算失败：" (vl-catch-all-error-message result)))))
  result)

(defun ct:yt-outline (pts layer)
  (if (not (entmake (append (list '(0 . "LWPOLYLINE") '(100 . "AcDbEntity") (cons 8 layer)
                '(100 . "AcDbPolyline") (cons 90 (length pts)) '(70 . 1) '(38 . 0.0)) pts)))
    (ct:abort "无法生成一体片闭合轮廓，请检查目标图层。"))
  (entlast))

(defun ct:yt-check (rim / ed typ)
  (setq ed (entget rim) typ (cdr (assoc 0 ed)))
  (cond
    ((not (ct:curvep typ)) "请选择一条整片闭合轮廓。")
    ((not (or (ct:closedp rim)
              (and (= typ "SPLINE") (= 1 (logand 1 (cdr (assoc 70 ed)))))))
     "一体片需要闭合轮廓，请检查鼻梁缺口和端点。")
    ((or (and (assoc 210 ed) (not (equal (cdr (assoc 210 ed)) '(0.0 0.0 1.0) 1e-8)))
         (and (assoc 38 ed) (not (equal (cdr (assoc 38 ed)) 0.0 1e-8)))
         (vl-some '(lambda (p) (and (= 10 (car p)) (cadddr p) (> (abs (cadddr p)) 1e-8))) ed)
         (and (= typ "POLYLINE") (/= 0 (logand 88 (cdr (assoc 70 ed)))))
         (and (= typ "ELLIPSE") (not (equal (- (cdr (assoc 42 ed)) (cdr (assoc 41 ed))) (* 2.0 pi) 1e-7))))
     "请选择世界 XY 平面上 Z=0、法向朝上的完整闭合轮廓。")
    (T (ct:yt-convert rim "CHECK" 0.0 nil 0.0))))

(defun ct:yt-run (/ rim dims cx cy hw hh mode bends rx ry th tilt solid objs kind lay data meta tmp)
  (ct:title "运动眼镜一体片三视图")
  (if (or (/= 1 (getvar "TILEMODE")) (/= 1 (getvar "WORLDUCS")))
    (ct:abort "请切换至模型空间和世界坐标系后执行 YT。"))
  (if yt:pre
    (if (= 1 (sslength yt:pre)) (setq rim (ssname yt:pre 0))
      (ct:warn "一次只处理一条整片轮廓，请重新点选。")))
  (while (not dims)
    (if (not rim) (setq rim (ct:pick-open "\n    >> 选择一体片闭合轮廓（含鼻梁缺口）: ")))
    (setq dims (ct:yt-check rim))
    (if (= 'STR (type dims)) (progn (ct:warn dims) (setq rim nil dims nil))))
  (ct:info (strcat "输入宽高 " (ct:fmt (car dims)) " × " (ct:fmt (cadr dims)) " mm。"))
  (setq kind (ct:choice 'YTK '("A" "B" "C") "\n    输入轮廓 [带倾角投影(A)/不带倾角投影(B)/展平图(C)]" "B"))
  (if (and (/= kind "A") (setq lay (tblsearch "LAYER" "EW_YT_FRONT"))
           (or (< (cdr (assoc 62 lay)) 0) (/= (logand 5 (cdr (assoc 70 lay))) 0)))
    (ct:abort "请先打开、解冻并解锁 EW_YT_FRONT 图层。"))
  (setq mode (ct:choice 'YTM '("Z" "Q" "S") "\n    片型 [柱面(Z)/球面(Q)/扫掠(S)]" "S"))
  (if (and (= kind "C") (/= mode "Z")) (ct:hint "双曲面展平按中心横纵弧长近似卷回，请核对设计基准。"))
  (if (= kind "A") (ct:hint "请输入原投影所用的倾角；原图直接作为正视图。"))
  (setq bends (ct:yt-bends mode)
        rx (/ *ct:base* (car bends))
        ry (if (> (cadr bends) 0.0) (/ *ct:base* (cadr bends)))
        th (ct:remember 'YTH (ct:num "法向片厚" "mm" (ct:def 'YTH 2.0) 0.3 30.0))
        tilt (ct:remember 'YTA (ct:num "倾斜角" "度" (ct:def 'YTA 0.0) -30.0 30.0)))
  (ct:info (strcat "横向 R=" (ct:fmt rx) " mm，纵向 " (if ry (strcat "R=" (ct:fmt ry) " mm") "直线")))
  (setq data (ct:yt-convert rim kind rx ry tilt) meta (car data)
        cx (nth 1 meta) cy (nth 2 meta) hw (nth 3 meta) hh (nth 4 meta))
  (ct:info (strcat "未倾斜建模范围 " (ct:fmt (* 2.0 hw)) " × " (ct:fmt (* 2.0 hh)) " mm。"))
  (if (cadr data) (setq tmp (ct:yt-outline (cadr data) (getvar "CLAYER"))))
  (setq solid (vl-catch-all-apply 'ct:yt-solid (list (if tmp tmp rim) cx cy rx ry th hw hh)))
  (if (and tmp (entget tmp)) (entdel tmp))
  (if (vl-catch-all-error-p solid)
    (ct:abort (if *ct:err* *ct:err* (vl-catch-all-error-message solid))))
  (setq objs (ct:yt-place solid cx cy rx (nth 5 meta) (max hh (nth 6 meta)) tilt))
  (ct:solprof objs T)
  (if (/= kind "A")
    (progn (ew:layer "EW_YT_FRONT" 4 "Continuous")
           (ct:yt-outline (caddr data) "EW_YT_FRONT")))
  (ct:info (strcat "一体片完成  " (ct:fmt (car bends)) "×" (ct:fmt (cadr bends))
                   " 弯，片厚 " (ct:fmt th) " mm。"
                   (if (= kind "A") "原轮廓作为带倾角正视图。" "已在原位生成带倾角正视图（EW_YT_FRONT）。")
                   "俯视在上，侧视在右。")))

;; 旋转命令按十进制度、逆时针正方向解释，退出时恢复用户角度制。
(defun c:yt (/ units base dir yt:pre)
  ;; Capture PICKFIRST before ct:guard starts UNDO and changes the selection.
  (setq yt:pre (vl-catch-all-apply 'ssget '("_I")))
  (if (vl-catch-all-error-p yt:pre) (setq yt:pre nil))
  (if yt:pre (sssetfirst nil nil))
  (setq units (getvar "AUNITS") base (getvar "ANGBASE") dir (getvar "ANGDIR"))
  (setvar "AUNITS" 0) (setvar "ANGBASE" 0.0) (setvar "ANGDIR" 0)
  (ct:guard 'ct:yt-run)
  (setvar "AUNITS" units) (setvar "ANGBASE" base) (setvar "ANGDIR" dir)
  (princ))

;;=====================================================================
;; 10. 命令：SR  整圈焊前框结构三视图
;;=====================================================================
(defun c:sr (/ rim frm bb cx cy h2 h3 hw hh jw face tilt h w tw
             R2 R1 R R9 outer objs prof tgt bb2)
  (ct:guard
    '(lambda ()
       (ct:title "整圈焊前框结构三视图")
       (ct:hint "先选圈型线（内圈），再选前框线（外圈）")

       (setq rim (ct:pick "\n    >> 选择圈型线: "))
       (setq frm (ct:pick-open "\n    >> 选择前框线: "))
       (setq bb (ct:bb rim))
       (setq cx (/ (+ (car bb) (nth 2 bb)) 2.0)
             cy (/ (+ (cadr bb) (nth 3 bb)) 2.0)
             h2 (- (nth 3 bb) (cadr bb))
             h3 (- (nth 2 bb) (car bb)))
       (setq hw (/ h3 2.0) hh (/ h2 2.0))

       (ct:hint "请输入工艺参数（< > 内为默认值，直接回车沿用）")
       (setq jw   (ct:ask-jw)
             face (ct:ask-face)
             h    (ct:ask-thk)
             w    (ct:ask-wid)
             tw   (ct:ask-tw)
             tilt (ct:ask-tilt))

       (setq R2 (ct:check-r jw hw hh))
       (setq R1 (+ R2 *ct:groove*))
       (setq R  (ct:check-h R1 h))
       (setq R9 (+ R1 tw))

       (ct:info (strcat "圈 " (ct:fmt R) "~" (ct:fmt R1) "mm，前框 " (ct:fmt R1)
                        "~" (ct:fmt R9) "mm"))

       (setq outer (ct:offset rim w (ct:outside bb)))
       (setq bb2 (ct:bb frm))

       (setq objs (ssadd))
       (ssadd (ct:ring (ct:clone rim) outer (list cx cy 0.0) R R1) objs)            ; 圈
       (ssadd (ct:disc (ct:clone rim) (list cx cy 0.0) R R2) objs)                  ; 镜片
       (ssadd (ct:ring (ct:clone rim) (ct:clone frm) (list cx cy 0.0) R1 R9) objs)  ; 前框

       (setq objs (ct:place objs (list cx cy tilt face R2 R2 h2 h3 h)))
       (setq prof (ct:solprof objs T))
       ;; 对齐：X 用轮廓自身，Y 用前框线底边
       (if prof
         (progn
           (setq tgt (list nil (cadr bb2) 0.0))
           (ct:align prof tgt)
         )
       )

       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  镜弯 " (ct:fmt jw) "D  圈宽 " (ct:fmt w)
                       "mm  前框厚 " (ct:fmt tw) "mm"))
     )
  )
)

;;=====================================================================
;; 11. 命令：SF  板材（板架）三视图
;;=====================================================================
(defun c:sf (/ inn out bb cx cy h2 h3 hw hh jw face tilt h
             R2 R1 R R0 objs prof tgt bb2)
  (ct:guard
    '(lambda ()
       (ct:title "板材（板架）三视图")
       (ct:hint "先选内圈，再选外圈；两条线都必须闭合")

       (setq inn (ct:pick "\n    >> 选择内圈: "))
       (setq out (ct:pick "\n    >> 选择外圈: "))
       (setq bb (ct:bb inn))
       (setq cx (/ (+ (car bb) (nth 2 bb)) 2.0)
             cy (/ (+ (cadr bb) (nth 3 bb)) 2.0)
             h2 (- (nth 3 bb) (cadr bb))
             h3 (- (nth 2 bb) (car bb)))
       (setq hw (/ h3 2.0) hh (/ h2 2.0))

       (ct:hint "请输入工艺参数（< > 内为默认值，直接回车沿用）")
       (setq jw   (ct:ask-jw)
             face (ct:ask-face)
             h    (ct:ask-thk)
             tilt (ct:ask-tilt))

       (setq R2 (ct:check-r jw hw hh))
       (setq R1 (+ R2 (- (/ h 2.0) 0.6)))   ; 板材料前后各留 0.6
       (setq R  (ct:check-h R1 h))
       (setq R0 (+ R (/ h 2.0)))

       (ct:info (strcat "基弯半径 R=" (ct:fmt R2) "mm，料厚 " (ct:fmt h)
                        "mm，R=" (ct:fmt R) "~" (ct:fmt R1) "mm"))

       (setq objs (ssadd))
       (ssadd (ct:ring (ct:clone inn) (ct:clone out) (list cx cy 0.0) R R1) objs)  ; 圈（板材带）
       (ssadd (ct:disc (ct:clone inn) (list cx cy 0.0) R R2) objs)                ; 镜片

       (setq objs (ct:place objs (list cx cy tilt face R2 R0 h2 h3 h)))
       (setq prof (ct:solprof objs T))
       (if prof
         (progn
           (setq bb2 (ct:bb out))
           (setq tgt (list nil (cadr bb2) 0.0))
           (ct:align prof tgt)
         )
       )

       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  镜弯 " (ct:fmt jw) "D  料厚 " (ct:fmt h) "mm"))
     )
  )
)

;;=====================================================================
;; 12. 命令：HR  半圈 / 板材半框三视图
;;=====================================================================
(defun c:hr (/ rim arc bb cx cy h2 h3 hw hh jw face tilt h
             R1 R R2 R0 R3 R4 open join objs prof tgt
             bba bb2 miny)
  (ct:guard
    '(lambda ()
       (ct:title "半圈 / 板材半框三视图")
       (ct:hint "1) 选圈型线（须选没有坑线的一段）")
       (ct:hint "2) 选外圈线（两端点须落在圈型线上，否则焊接处出错）")

       (setq rim (ct:pick "\n    >> 选择圈型线: "))
       (setq arc (ct:pick-open "\n    >> 选择外圈线: "))
       (setq bb (ct:bb rim))
       (setq cx (/ (+ (car bb) (nth 2 bb)) 2.0)
             cy (/ (+ (cadr bb) (nth 3 bb)) 2.0)
             h2 (- (nth 3 bb) (cadr bb))
             h3 (- (nth 2 bb) (car bb)))
       (setq hw (/ h3 2.0) hh (/ h2 2.0))

       (ct:hint "请输入工艺参数（< > 内为默认值，直接回车沿用）")
       (setq jw   (ct:ask-jw)
             face (ct:ask-face)
             h    (ct:ask-thk)
             tilt (ct:ask-tilt))

       (setq R1 (ct:check-r jw hw hh))
       (setq R  (ct:check-h R1 h))
       (setq R2 (- R1 *ct:groove*))
       (setq R0 (+ R (/ h 2.0)))
       (setq R3 (+ R0 0.3) R4 (- R0 0.3))   ; 板材料两侧各 0.3 的台阶带

       ;; 用圈型线裁外圈线，再连成闭合轮廓（半圈的外轮廓）
       (setq join (ct:clone arc))
       (setq open (ct:clone rim))
       (command "_.TRIM" join "" open "")
       (command "_.PEDIT" join "_J" open "" "")

       (setq objs (ssadd))
       (ssadd (ct:disc join (list cx cy 0.0) R R1) objs)            ; 半圈圈体
       (ssadd (ct:disc (ct:clone rim) (list cx cy 0.0) R R2) objs)  ; 镜片
       (ssadd (ct:disc (ct:clone rim) (list cx cy 0.0) R4 R3) objs) ; 料厚标记带

       (setq objs (ct:place objs (list cx cy tilt face R2 R2 h2 h3 h)))
       (setq prof (ct:solprof objs T))
       ;; 对齐：X 用轮廓自身，Y 取两条线的最低点
       (if prof
         (progn
           (setq bb2 (ct:bb arc))
           (setq miny (min (cadr bb) (cadr bb2)))
           (setq tgt (list nil miny 0.0))
           (ct:align prof tgt)
         )
       )

       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  镜弯 " (ct:fmt jw) "D  圈厚 " (ct:fmt h) "mm"))
     )
  )
)

;;=====================================================================
;; 13. 命令：EE  快速闭合 / 连接线条
;;=====================================================================
(defun c:ee (/ e ed typ f)
  (ct:guard
    '(lambda ()
       (ct:title "快速闭合线条")
       (ct:hint "把首尾相接的直线 / 圆弧 / 多段线连成一条闭合多段线")

       (setq e (car (entsel "\n    >> 选择要闭合的线条: ")))
       (cond
         ((null e) (ct:abort "没有选中对象。"))
         ((not (ct:curvep (cdr (assoc 0 (entget e)))))
          (ct:abort "所选对象不是线条，无法编辑。"))
         (T
          (setq ed (entget e) typ (cdr (assoc 0 ed)))
          (setq f (cdr (assoc 70 ed)))
          (if (and (= typ "LWPOLYLINE") (= 1 (logand 1 (if f f 0))))
            (ct:info "该线条已经闭合，无需处理。")
            (progn
              (command "_.PEDIT" e "_J" "_ALL" "" "")
              (if (ct:closedp e)
                (ct:info "已连接并闭合。")
                (ct:bad "仍有缺口：线条首尾未相接，请检查端点是否重合。")
              )
            )
          )
         )
       )
     )
  )
)

;;=====================================================================
;; 14. 命令：3C  3D 实体转 2D 投影线
;;=====================================================================
(defun c:3c (/ sel bb prof)
  (ct:guard
    '(lambda ()
       (ct:title "3D 实体转 2D 投影线")
       (ct:hint "投影到世界 XY 平面，保留原实体。")

       (setq sel (ssget '((0 . "3DSOLID"))))
       (if (null sel) (ct:abort "没有选中 3D 实体。"))

       (setq prof (ct:solprof sel nil))
       (if prof
         (progn
           (setq bb (ct:profile-bb prof))
           (ct:info (strcat "已生成投影线，范围 X " (ct:fmt (car bb)) " ~ "
                            (ct:fmt (nth 2 bb)) "，Y " (ct:fmt (cadr bb)) " ~ "
                            (ct:fmt (nth 3 bb))))
         )
       )
     )
  )
)

;;=====================================================================
;; 15. 命令：BB  包络框 + 中心线
;;     （原 Highflybird 2008 版，保留 UCS 变换思路，修正图层与线型处理）
;;=====================================================================
;; 两矢量叉积
(defun ct:cross (v1 v2)
  (list (- (* (cadr v1) (caddr v2)) (* (caddr v1) (cadr v2)))
        (- (* (caddr v1) (car v2))  (* (car v1) (caddr v2)))
        (- (* (car v1)  (cadr v2)) (* (cadr v1) (car v2))))
)

;; 4×4 变换矩阵；rev 为真时取转置（逆变换）
(defun ct:matrix (lst org rev / mat i j)
  (setq mat (vlax-make-safearray vlax-vbDouble '(0 . 3) '(0 . 3))
        i 0)
  (repeat 3
    (vlax-safearray-put-element mat i 3 (nth i org))
    (setq j 0)
    (repeat 3
      (if rev
        (vlax-safearray-put-element mat i j (nth j (nth i lst)))
        (vlax-safearray-put-element mat i j (nth i (nth j lst))))
      (setq j (1+ j))
    )
    (setq i (1+ i))
  )
  (vlax-safearray-put-element mat 3 3 1)
  mat
)

(defun c:bb (/ sel i ent obj minpt maxpt minLs maxLs minX minY maxX maxY
             pad oldly wcs xdir ydir zdir org wcsorg mlst mat rmat midx midy half)
  (ct:guard
    '(lambda ()
       (ct:title "包络框 + 中心线")
       (ct:hint "框选对象，自动生成虚线包络框与十字中心线（支持 UCS）")

       (setq pad (ct:num "包络框外扩" "mm" (ct:def 'PAD 0.0) -50.0 200.0))
       (ct:remember 'PAD pad)

       (setq sel (ssget))
       (if (null sel) (ct:abort "没有选中任何对象。"))

       ;; 若当前处于 UCS，先求出 WCS 与 UCS 的变换矩阵
       (if (= 0 (getvar "WORLDUCS"))
         (setq wcs    T
               xdir   (getvar "UCSXDIR")
               ydir   (getvar "UCSYDIR")
               zdir   (ct:cross xdir ydir)
               org    (getvar "UCSORG")
               wcsorg (trans '(0 0 0) 0 1)
               mlst   (list xdir ydir zdir)
               mat    (ct:matrix mlst org nil)      ; WCS → UCS
               rmat   (ct:matrix mlst wcsorg T))    ; UCS → WCS
       )

       (setq i 0 minLs nil maxLs nil)
       (repeat (sslength sel)
         (setq ent (ssname sel i))
         (setq obj (vlax-ename->vla-object ent))
         (if wcs (vla-transformby obj rmat))       ; 先转到 WCS
         (vla-getboundingbox obj 'minpt 'maxpt)
         (setq minLs (cons (vlax-safearray->list minpt) minLs)
               maxLs (cons (vlax-safearray->list maxpt) maxLs))
         (if wcs (vla-transformby obj mat))        ; 再转回 UCS
         (setq i (1+ i))
       )
       (setq minX (apply 'min (mapcar 'car  minLs))
             minY (apply 'min (mapcar 'cadr minLs))
             maxX (apply 'max (mapcar 'car  maxLs))
             maxY (apply 'max (mapcar 'cadr maxLs)))
       (setq minX (- minX pad) minY (- minY pad)
             maxX (+ maxX pad) maxY (+ maxY pad))

       ;; 图层与线型
       (ew:ltype "HIDDEN" '(3.0 -1.5))
       (ew:ltype "CENTER" '(6.0 -1.2 1.2 -1.2))
       (setq oldly (getvar "CLAYER"))
       (command "_.-LAYER" "_M" "虚线" "_C" "2" "" "_L" "HIDDEN" "" "_LW" "0.13" "" "")
       (command "_.-LAYER" "_M" "中心线" "_C" "1" "" "_L" "CENTER" "" "_LW" "0.13" "" "")
       (setvar "CLAYER" oldly)

       ;; 包络框
       (ct:rect (list minX minY 0.0) (list maxX maxY 0.0))
       (if wcs (vla-transformby (vlax-ename->vla-object (entlast)) mat))
       (command "_.CHPROP" "L" "" "_LA" "虚线" "")
       (command "_.EXPLODE" "L")

       ;; 十字中心线
       (setq midx (* 0.5 (+ minX maxX)) midy (* 0.5 (+ minY maxY))
             half (* 0.5 (max (- maxX minX) (- maxY minY))))
       (command "_.LINE" (list (- midx half) midy) (list (+ midx half) midy) "")
       (if wcs (vla-transformby (vlax-ename->vla-object (entlast)) mat))
       (command "_.CHPROP" "L" "" "_LA" "中心线" "")
       (command "_.LINE" (list midx (- midy half)) (list midx (+ midy half)) "")
       (if wcs (vla-transformby (vlax-ename->vla-object (entlast)) mat))
       (command "_.CHPROP" "L" "" "_LA" "中心线" "")

       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  包络框 " (ct:fmt (- maxX minX)) " × "
                       (ct:fmt (- maxY minY)) " mm"))
     )
  )
)

;; 线型不存在时从 acad.lin 载入
(defun ct:ensure-linetype (name /)
  (if (not (tblsearch "LTYPE" name))
    (vl-catch-all-apply
      '(lambda () (command "_.-LINETYPE" "_L" name "acad.lin" "")))
  )
  (princ)
)

;; 构造矩形多段线
(defun ct:rect (pt1 pt2)
  (entmake
    (list '(0 . "LWPOLYLINE") '(100 . "AcDbEntity") '(100 . "AcDbPolyline")
          '(90 . 4) '(70 . 1)
          (cons 38 (caddr pt1))
          (cons 10 (list (car pt1) (cadr pt1)))
          (cons 10 (list (car pt2) (cadr pt1)))
          (cons 10 (list (car pt2) (cadr pt2)))
          (cons 10 (list (car pt1) (cadr pt2)))
          (cons 210 '(0 0 1)))
  )
)

;;=====================================================================
;; 16. 命令：TT  腿套弯曲
;;=====================================================================
(defun c:tt (/ profile cline l1 ang rad bb pt1 pt2 ed p3 p4 p5 area)
  (ct:guard
    '(lambda ()
       (ct:title "腿套弯曲")
       (ct:hint "先选腿套轮廓线，再选中心线；程序按长度旋转并倒圆角")

       (setq profile (ct:pick-open "\n    >> 选择腿套轮廓线: "))
       (setq cline   (ct:pick-open "\n    >> 选择腿套中心线: "))

       (ct:hint "请输入弯曲参数（< > 内为默认值）")
       (setq l1  (ct:num "弯曲长度" "mm" (ct:def 'TTL 60.00) 1.00 500.00))
       (setq ang (ct:num "弯曲角度" "°"  (ct:def 'TTA 15.00) 1.00 89.00))
       (setq rad (ct:num "弯曲圆角" "mm" (ct:def 'TTR 30.00) 0.10 200.00))
       (ct:remember 'TTL l1) (ct:remember 'TTA ang) (ct:remember 'TTR rad)

       (setq bb (ct:bb profile))
       (setq pt1 (list (- (nth 2 bb) l1) (nth 3 bb))
             pt2 (list (car pt1) (+ (cadr pt1) 10.0)))
       (setq ed (entget cline))
       (setq p3 (cdr (assoc 10 ed)) p4 (cdr (assoc 11 ed)))
       (if (or (null p3) (null p4))
         (ct:abort "中心线不是直线，无法确定弯曲点。请用 LINE 画中心线。")
       )
       (setq p5 (inters pt1 pt2 p3 p4 nil))
       (if (null p5)
         (ct:abort "中心线与弯曲位置没有交点，请检查弯曲长度是否超过腿套。")
       )
       (ct:info (strcat "弯曲点 (" (ct:fmt (car p5)) ", " (ct:fmt (cadr p5)) ")"))

       ;; 复制一份并绕弯曲点旋转
       (command "_.ROTATE" profile "" p5 "_C" (- 0.0 ang))
       (setq area (entlast))

       ;; 两条轮廓倒圆角
       (setq area (vl-catch-all-apply
                    '(lambda ()
                       (command "_.FILLET" "_R" rad profile (entlast)))))
       (if (vl-catch-all-error-p area)
         (ct:warn "倒圆角失败：两条轮廓在此处没有可倒角的位置，已保留旋转后的轮廓，请手动修剪。")
         (ct:info (strcat "已倒圆角 R" (ct:fmt rad)))
       )

       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  弯曲 " (ct:fmt ang) "°，长度 " (ct:fmt l1) "mm"))
     )
  )
)

;;=====================================================================
;; 17. 命令：3T  三切圆
;;=====================================================================
(defun c:3t ()
  (ct:title "三切圆")
  (ct:hint "依次在三条线上各点一下，自动生成相切圆（按 Esc 取消）")
  (command "_.CIRCLE" "_3P" "_TAN" pause "_TAN" pause "_TAN" pause)
  (princ)
)

;;=====================================================================
;; 18. 命令：RS  单步旋转
;;=====================================================================
(defun c:rs (/ sel pt dd d n)
  (ct:guard
    '(lambda ()
       (ct:title "单步旋转")
       (ct:hint "对同一组对象按固定角度反复旋转，回车结束")

       (setq sel (ssget))
       (if (null sel) (ct:abort "没有选中任何对象。"))
       (setq pt (getpoint "\n    >> 指定旋转基点: "))
       (if (null pt) (ct:abort "没有指定基点。"))
       (setq dd (ct:num "每次旋转角度" "°" (ct:def 'RSD 5.00) -360.00 360.00))
       (ct:remember 'RSD dd)

       (setq n 0 d "_Y")
       (while (and d (/= d "_N"))
         (command "_.ROTATE" sel "" pt dd)
         (setq n (1+ n))
         (ct:info (strcat "第 " (itoa n) " 次旋转 " (ct:fmt dd)
                          "°，累计 " (ct:fmt (* n dd)) "°"))
         (initget "_Y _N")
         (setq d (getkword "\n    继续旋转? [是(Y)/否(N)] <N>: "))
         (if (null d) (setq d "_N"))
       )
       (ct:msg "")
       (ct:msg (strcat "[三视图] 完成  共旋转 " (itoa n) " 次，累计 "
                       (ct:fmt (* n dd)) "°"))
     )
  )
)

;;=====================================================================
;; 19. 命令：BIN  命令一览
;;=====================================================================
(defun c:bin ()
  (princ (strcat "\n\n  三视图制作程序  v" *ct:ver* "    （原版 2011-07-07）"))
  (princ "\n  ============================================")
  (princ "\n   JP   镜片标注与镜像    HT   锤纹    S2A / S2AB   圆弧拟合")
  (princ "\n   TC   智能填充          ZX   文字转线    LK   铰链库") (princ "\n   三视图")
  (princ "\n     SS   整圈三视图（圈 + 镜片）")
  (princ "\n     NX   佩戴状态正投影逆向球面片型（仅供参考）")
  (princ "\n     SD   镜片三视图")
  (princ "\n     YT   运动一体片  先选线，再选 A 带倾角 / B 无倾角 / C 展平；柱面 / 球面 / 扫掠（如 6*3）")
  (princ "\n     SR   整圈焊前框结构三视图")
  (princ "\n     SF   板材（板架）三视图")
  (princ "\n     HR   半圈 / 板材半框三视图")
  (princ "\n     MK   一体眉框三视图（A 嵌圈 / B 前贴 / C 吊丝）")
  (princ "\n   绘图辅助")
  (princ "\n     BB   包络框 + 十字中心线")
  (princ "\n     EE   快速闭合 / 连接线条")
  (princ "\n     3C   3D 实体转 2D 投影线")
  (princ "\n     TT   腿套弯曲")
  (princ "\n     3T   三切圆")
  (princ "\n     RS   单步旋转")
  (princ "\n  --------------------------------------------")
  (princ (strcat "\n   当前默认值   镜弯 " (ct:fmt (ct:def 'JW 6.00)) "D"
                 "   面弯 " (ct:fmt (ct:def 'FACE 0.00)) "°"
                 "   倾斜 " (ct:fmt (ct:def 'TILT 8.00)) "°"))
  (princ (strcat "\n                圈厚 " (ct:fmt (ct:def 'THK 3.00)) "mm"
                 "   镜片厚 " (ct:fmt (ct:def 'LENS 2.00)) "mm"
                 "   圈宽 " (ct:fmt (ct:def 'WID 5.00)) "mm"
                 "   前框 " (ct:fmt (ct:def 'TW 3.00)) "mm"))
  (princ "\n   基弯常数 523（折射率 1.523），如需其他材料请修改 *ct:base*")
  (princ "\n  ============================================")
  (princ)
)

;;=====================================================================
;;  加载提示
;;=====================================================================
(princ (strcat "\n  三视图工具 v" *ct:ver* " 已加载 —— 输入 BIN 查看命令，"
               "输入 SS 画整圈，YT 画运动一体片。"))
(princ)

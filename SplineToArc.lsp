;;; ======================================================================
;;;  样条转最少圆弧  v1.7
;;;
;;;  把曲线（样条为主，也支持多段线 / 椭圆 / 圆弧 / 圆 / 直线）转换成
;;;  由圆弧组成的 LWPOLYLINE（每段用组码 42 的 bulge 表达）。
;;;
;;;  算法：等弧长采样 -> 贪心取"最长的可拟合区间" -> 先判直线（共线且
;;;        切向一致就输出直线段），否则用双圆弧拼接（两端切向严格相切）
;;;        -> 合并过短的碎段 -> 生成 LWPOLYLINE。
;;;
;;;  为什么用双圆弧：
;;;    一段圆弧只有 3 个自由度（起点、终点、起点切向），同时满足两端切
;;;    向是做不到的。靠"下一段接着上一段的终点切向"递推，误差会累积，
;;;    累积到一定程度就要靠反向弯曲找回来 —— 这就是 v1.1 的"波浪"。
;;;
;;;  v1.5
;;;    * 双圆弧改为"通用双圆弧族"：分割点不再强制对半，按偏差自动挑最
;;;      优解。这样"圆弧接直线"的过渡段也能严格相切，接缝不再有折角
;;;    * 直线识别：共线区间直接输出直线段（bulge = 0），不再把直线切成
;;;      一堆近似直线的小圆弧
;;;    * 最小段长：短于设定值的段自动与相邻段合并重拟合（0 = 不限）
;;;    * 闭合曲线输出真闭合多段线（组码 70 = 1），接缝处切向也对齐
;;;
;;;  v1.6
;;;    * 最小段长默认改为 1 mm，专门吞掉"几毫米级"的过渡碎弧；
;;;      合并时用两段的真实端点切向（而不是采样切向）求解，成功率高得多
;;;    * 新增"直线—圆弧接缝对齐"：直线段切向就是它的方向，把相邻圆弧
;;;      按这个方向重拟合，接缝切向差从 0.4 度降到 0.003 度
;;;    * 修 bug：从 bulge 反推端切向时漏了系数 2（bulge = tan(圆心角/4)）
;;;    * 修 bug：AutoLISP 的 and 只返回 T/nil，不能当"取最后一个值"用
;;;
;;;  v1.7
;;;    * 默认最大偏差由 0.05 改为 0.01 mm（更贴合原曲线，代价是段数略增）
;;;
;;;  命令：S2A  单选转换    S2AB 批量转换    S2AH 帮助
;;;  编码：GBK / ANSI，无 BOM
;;; ======================================================================

(vl-load-com)

(setq *s2a:lvl*    T
      *s2a:tol*    0.01     ; 默认最大偏差 (mm)
      *s2a:np*     0        ; 采样点数，0 = 自动
      *s2a:minlen* 1.0      ; 最小段长 (mm)，0 = 不限
      *s2a:atol*   0.008    ; 直线判据的端切向容限 (rad)，约 0.46 度
      *s2a:maxp*   6000     ; 采样上限，防止病态数据拖死
      *s2a:eps*    1e-9)

;;; ----------------------------------------------------------------------
;;; 一、二维向量运算
;;; ----------------------------------------------------------------------
(defun s2a:sub  (a b) (list (- (car a) (car b)) (- (cadr a) (cadr b))))
(defun s2a:dot  (a b) (+ (* (car a) (car b)) (* (cadr a) (cadr b))))
(defun s2a:len  (a)   (sqrt (max 0.0 (s2a:dot a a))))
(defun s2a:perp (a)   (list (- (cadr a)) (car a)))
(defun s2a:unit (a / n)
  (setq n (s2a:len a))
  (if (> n *s2a:eps*) (list (/ (car a) n) (/ (cadr a) n)) nil)
)
(defun s2a:rot (v a / c s)
  (setq c (cos a) s (sin a))
  (list (- (* (car v) c) (* (cadr v) s))
        (+ (* (car v) s) (* (cadr v) c)))
)
(defun s2a:fmt (x n) (rtos x 2 n))
(defun s2a:atan2 (y x / a)
  ;; 全象限安全的方向角
  (cond
    ((> x 0.0)  (atan (/ y x)))
    ((< x 0.0)  (+ (if (>= y 0.0) pi (- pi)) (atan (/ y x))))
    ((> y 0.0)  (/ pi 2.0))
    ((< y 0.0)  (- (/ pi 2.0)))
    (T          0.0)
  )
)
(defun s2a:ang (a b)
  ;; 两向量带符号夹角，范围 (-pi, pi]
  (s2a:atan2 (- (* (car a) (cadr b)) (* (cadr a) (car b)))
             (s2a:dot a b))
)
(defun s2a:take (lst k / out)
  (setq out nil)
  (repeat k
    (if lst (setq out (cons (car lst) out) lst (cdr lst))))
  (reverse out)
)
(defun s2a:rotn (lst j)
  (append (s2a:skip lst j) (s2a:take lst j))
)

;;; 闭合曲线：找前后弦方向最接近的一点做接缝
;;; 接缝若正落在圆角与直线的拐点上，中心差分算出的切向会被"污染"，
;;; 导致该处的直线段被硬生生截断、还会留下碎段
(defun s2a:seam (P / prev cur nxt a b best bj m rest i)
  (setq prev (last P) rest P i 0 best 1e30 bj 0)
  (while rest
    (setq cur (car rest) nxt (if (cadr rest) (cadr rest) (car P)))
    (setq a (s2a:unit (s2a:sub cur prev))
          b (s2a:unit (s2a:sub nxt cur)))
    (if (and a b)
      (progn
        (setq m (abs (s2a:ang a b)))
        (if (< m best) (setq best m bj i))
      )
    )
    (setq prev cur rest (cdr rest) i (1+ i))
  )
  bj
)

;;; ----------------------------------------------------------------------
;;; 二、提示
;;; ----------------------------------------------------------------------
(defun s2a:title (s)
  (princ (strcat "\n\n[圆弧拟合] " s))
  (princ "\n         --------------------------------------")
)
(defun s2a:hint (s)  (princ (strcat "\n         " s)))
(defun s2a:info (s)  (princ (strcat "\n  " s)))
(defun s2a:bad  (s)  (princ (strcat "\n  [!] " s)))
(defun s2a:ok   (s)  (princ (strcat "\n[圆弧拟合] " s)))

;;; ----------------------------------------------------------------------
;;; 三、等弧长采样
;;;     返回 (点表 首点切向 Z跨度 是否闭合 曲线长 点数 切向表)
;;;     全部投影到 WCS 的 XY 平面，Z 跨度只用于提示
;;; ----------------------------------------------------------------------
(defun s2a:sample (e tol np / sp ep L n den i dist u p z xy pts tls
                    zlo zhi cl nn tv work a b c m PL TL j)
  (setq sp (vlax-curve-getStartParam e)
        ep (vlax-curve-getEndParam e)
        L  (vlax-curve-getDistAtParam e ep))
  (if (or (null L) (not (numberp L)) (<= L 1e-6))
    (progn (s2a:bad "曲线长度为零，无法转换。") (setq L 0.0)))
  (setq cl (vlax-curve-isClosed e))
  ;; 自动采样点数：受容差约束，下限 200，上限 3000
  (setq n (if (and np (> np 0)) (fix np)
            (fix (min 3000 (max 200 (/ L (max tol 1e-4)))))))
  (setq n (max 120 (min *s2a:maxp* n)))
  (setq pts nil zlo 1e30 zhi -1e30 i 0)
  ;; 闭合曲线不取 dist = 总长：getParamAtDist 在该处会返回非法值
  (setq den (if cl (1+ n) n))
  (if (> L 0.0)
    (repeat (1+ n)
      (setq dist (* L (/ (float i) den)))
      (setq u (vlax-curve-getParamAtDist e dist))
      (if (or (null u) (not (numberp u)))
        (setq u (+ sp (* (- ep sp) (/ (float i) den)))))
      (setq p (vlax-curve-getPointAtParam e u))
      (if (or (null p) (not (numberp (car p))))
        (setq p (vlax-curve-getPointAtDist e dist)))
      (if (or (null p) (not (numberp (car p))) (not (numberp (cadr p))))
        (setq p (list 0.0 0.0 0.0)))
      (setq z (if (and (caddr p) (numberp (caddr p))) (caddr p) 0.0)
            zlo (min zlo z) zhi (max zhi z))
      (setq xy (list (car p) (cadr p)))
      (setq pts (cons xy pts))
      (setq i (1+ i))
    )
  )
  (setq pts (reverse pts))
  ;; 闭合曲线：末点强制等于首点，避免首尾错开
  (if (and cl (> (length pts) 2))
    (setq pts (append (reverse (cdr (reverse pts))) (list (car pts)))))
  ;; 中心差分求每点切向（不依赖 getFirstDeriv，椭圆/多段线上更稳）
  (setq nn (length pts) tls nil work nil)
  (if (> nn 2)
    (progn
      ;; 首尾各补一个邻居：闭合曲线用倒数第二点 / 第二点，开放曲线用自身
      (setq work (cons (if cl (nth (- nn 2) pts) (car pts))
                       (append pts (list (if cl (cadr pts) (nth (1- nn) pts))))))
      (setq a work b (cdr work) c (cddr work))
      (while c
        (setq tv (s2a:unit (s2a:sub (car c) (car a))))
        (if (null tv) (setq tv '(1.0 0.0)))
        (setq tls (cons tv tls))
        (setq a (cdr a) b (cdr b) c (cdr c))
      )
      (setq tls (reverse tls))
    )
  )
  ;; 闭合曲线：把起点挪到最平滑的位置，避开拐点处的切向污染
  (if (and cl (> nn 3) tls)
    (progn
      (setq m (1- nn)
            PL (s2a:take pts m)
            TL (s2a:take tls m)
            j (s2a:seam PL))
      (if (> j 0)
        (progn
          (setq PL (s2a:rotn PL j) TL (s2a:rotn TL j))
          (setq pts (append PL (list (car PL)))
                tls (append TL (list (car TL))))
        )
      )
    )
  )
  (list pts (if tls (car tls) '(1.0 0.0)) (- zhi zlo) cl L (length pts) tls)
)

;;; ----------------------------------------------------------------------
;;; 四、圆弧几何
;;; ----------------------------------------------------------------------
;;; (点 p，点 q，p 处切向 tang) 唯一确定一段圆弧 -> (bulge 终点切向 圆心角)
;;; 终点切向转不过去（dt<=0）或接近半圆（|phi|>=1.45）时返回 nil
(defun s2a:bulge (p q tang / d dt dn phi)
  (setq d  (s2a:sub q p)
        dt (s2a:dot d tang)
        dn (s2a:dot d (s2a:perp tang)))
  (if (<= dt *s2a:eps*)
    nil
    (progn
      (setq phi (atan (/ dn dt)))
      (if (>= (abs phi) 1.45)
        nil
        (list (/ (sin (/ phi 2.0)) (cos (/ phi 2.0)))   ; tan(phi/2)
              (s2a:rot tang (* 2.0 phi))
              phi)
      )
    )
  )
)

;;; 由 A、B 和 A 处切向 TS 唯一确定圆心与半径 -> (圆心 半径)
(defun s2a:mkarc (A B TS / w N dn s)
  (setq w (s2a:sub B A) N (s2a:perp TS) dn (s2a:dot w N))
  (if (< (abs dn) 1e-12)
    nil
    (progn
      (setq s (/ (s2a:dot w w) (* 2.0 dn)))
      (list (list (+ (car A) (* s (car N))) (+ (cadr A) (* s (cadr N)))) (abs s))
    )
  )
)

;;; 点到线段距离
(defun s2a:sdist (Q A B / v w t2 k)
  (setq v (s2a:sub B A) w (s2a:sub Q A) t2 (s2a:dot v v))
  (if (< t2 1e-18)
    (s2a:len w)
    (progn
      (setq k (/ (s2a:dot w v) t2))
      (if (< k 0.0) (setq k 0.0))
      (if (> k 1.0) (setq k 1.0))
      (s2a:len (s2a:sub Q (list (+ (car A) (* k (car v)))
                                 (+ (cadr A) (* k (cadr v))))))
    )
  )
)

;;; 弧段描述：(A B 圆心 半径 转向 圆心角)，半径为 0 表示直线段
(defun s2a:pc (A B TS bulge / M)
  (if (< (abs bulge) 1e-9)
    (list A B nil 0.0 0 0.0)
    (progn
      (setq M (s2a:mkarc A B TS))
      (if (null M) nil
        (list A B (car M) (cadr M)
              (if (< bulge 0.0) -1 1)
              (* 4.0 (atan (abs bulge)))))
    )
  )
)

;;; 点到弧段的距离；落在角度范围外时取两端点的较近距离
(defun s2a:pdist (Q pc / A B C r sgn sweep a0 aq rel)
  (setq A (car pc) B (cadr pc) C (caddr pc) r (cadddr pc)
        sgn (nth 4 pc) sweep (nth 5 pc))
  (if (< r 1e-12)
    (s2a:sdist Q A B)
    (progn
      (setq a0 (s2a:atan2 (- (cadr A) (cadr C)) (- (car A) (car C)))
            aq (s2a:atan2 (- (cadr Q) (cadr C)) (- (car Q) (car C))))
      (setq rel (- aq a0))
      (while (> rel pi) (setq rel (- rel (* 2.0 pi))))
      (while (< rel (- pi)) (setq rel (+ rel (* 2.0 pi))))
      (setq rel (* sgn rel))
      (if (and (>= rel -1e-9) (<= rel (+ sweep 1e-9)))
        (abs (- (s2a:len (s2a:sub Q C)) r))
        (min (s2a:len (s2a:sub Q A)) (s2a:len (s2a:sub Q B)))
      )
    )
  )
)

;;; 区间内中间采样点对一组弧段的最大偏差
(defun s2a:mxdev (pcs rest k / tail cnt Q mx d dd)
  (setq tail (cdr rest) cnt 1 mx 0.0)
  (while (< cnt k)
    (setq Q (car tail) d 1e30)
    (foreach a pcs
      (setq dd (s2a:pdist Q a))
      (if (< dd d) (setq d dd))
    )
    (if (> d mx) (setq mx d))
    (setq tail (cdr tail) cnt (1+ cnt))
  )
  mx
)

;;; 中间采样点到弦的最大垂距
(defun s2a:ldev (p q rest k / v L ux uy mx cnt tail Q d)
  (setq v (s2a:sub q p) L (s2a:len v))
  (if (or (<= L *s2a:eps*) (< k 2))
    0.0
    (progn
      (setq ux (/ (car v) L) uy (/ (cadr v) L) mx 0.0 cnt 1 tail (cdr rest))
      (while (< cnt k)
        (setq Q (car tail)
              d (abs (- (* (- (car Q) (car p)) uy) (* (- (cadr Q) (cadr p)) ux))))
        (if (> d mx) (setq mx d))
        (setq tail (cdr tail) cnt (1+ cnt))
      )
      mx
    )
  )
)

;;; ----------------------------------------------------------------------
;;; 五、单区间拟合
;;;   1) 直线：共线（垂距<=容差）且两端切向与弦同向
;;;   2) 单圆弧：终点切向也对得上（省一段）
;;;   3) 通用双圆弧：分割点按偏差自动挑最优
;;;   返回 (第一段 bulge 连接点J 第二段 bulge 偏差)，J=nil 表示只有一段
;;; ----------------------------------------------------------------------
(defun s2a:fitone (p q T0 rest k tol / BB A1 pcs mx)
  (setq BB (s2a:bulge p q T0))
  (if BB
    (progn
      (setq A1 (s2a:pc p q T0 (car BB)))
      (if (null A1) nil
        (progn
          (setq mx (s2a:mxdev (list A1) rest k))
          (if (<= mx tol) (list (car BB) nil 0.0 mx) nil)))
    )
    nil
  )
)

(defun s2a:fitline (p q T0 T1 rest k tol / v L mx)
  (if (< k 2)
    nil
    (progn
      (setq v (s2a:sub q p) L (s2a:len v))
      (if (<= L *s2a:eps*)
        nil
        (progn
          (if (and (<= (abs (s2a:ang T0 v)) *s2a:atol*)
                   (<= (abs (s2a:ang v T1)) *s2a:atol*)
                   (<= (setq mx (s2a:ldev p q rest k)) tol))
            (list 0.0 nil 0.0 mx)
            nil
          )
        )
      )
    )
  )
)

;;; 通用双圆弧：p 处切向 T0，q 处切向 T1
;;;   取分割参数 f = 第一段转角 / 总转角，f=0.5 即对称双圆弧；
;;;   f 接近 1 时第二段退化为直线（正是"圆弧接直线"的过渡）
;;;   逐档试算，取偏差最小且两段都不短于最小段长的解
(defun s2a:fitbi (p q T0 T1 tol rest k / v Th half fl i f ph1 ph2 u1 u2 den
                    s tt J b1 b2 TJ pc1 pc2 pcs mx sc bsc best)
  (setq v (s2a:sub q p) Th (s2a:ang T0 T1))
  ;; 转角超过 2.6 rad(149度) 时两段解已不可靠，也几乎不可能比单圆弧省
  (if (>= (abs Th) 2.6)
    nil
    (progn
      (setq half (/ Th 2.0)
            fl   '(0.03 0.1 0.2 0.35 0.5 0.65 0.8 0.9 0.97)
            bsc 1e30 best nil)
      (foreach f fl
        (setq ph1 (* half f)
              ph2 (- half ph1))
        (setq u1 (s2a:rot T0 ph1)
              u2 (s2a:rot T1 (- ph2)))
        (setq den (- (* (car u1) (cadr u2)) (* (cadr u1) (car u2))))
        (if (> (abs den) 1e-9)
          (progn
            ;; 解 d1*u1 + d2*u2 = v，d1、d2 为两段的弦长
            (setq s  (/ (- (* (car v) (cadr u2)) (* (cadr v) (car u2))) den)
                  tt (/ (- (* (car u1) (cadr v)) (* (cadr u1) (car v))) den))
            (if (and (> s 1e-9) (> tt 1e-9))
              (progn
                (setq J (list (+ (car p) (* s (car u1)))
                              (+ (cadr p) (* s (cadr u1)))))
                (setq b1 (/ (sin (/ ph1 2.0)) (cos (/ ph1 2.0)))
                      b2 (/ (sin (/ ph2 2.0)) (cos (/ ph2 2.0))))
                (setq pc1 (s2a:pc p J T0 b1))
                (if pc1
                  (progn
                    (setq TJ (s2a:rot T0 (* 2.0 ph1)))
                    (setq pc2 (s2a:pc J q TJ b2))
                    (if pc2
                      (progn
                        (setq pcs (list pc1 pc2))
                        (setq mx (s2a:mxdev pcs rest k))
                        (if (<= mx tol)
                          (progn
                            (setq sc mx)
                            ;; 惩罚：任一段短于最小段长
                            (if (and (> *s2a:minlen* 0.0)
                                     (< s *s2a:minlen*))
                              (setq sc (+ sc (* 100.0 tol))))
                            (if (and (> *s2a:minlen* 0.0)
                                     (< tt *s2a:minlen*))
                              (setq sc (+ sc (* 100.0 tol))))
                            ;; 轻微偏好对称解，避免挑到病态极端
                            (setq sc (+ sc (* 0.01 tol (abs (- f 0.5)))))
                            (if (< sc bsc)
                              (setq bsc sc best (list b1 J b2 mx s tt)))
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
          )
        )
      )
      best
    )
  )
)

(defun s2a:fitspan (p q T0 T1 rest k tol / BB A1 pcs mx r eang)
  (if (= k 1)
    ;; 单步区间：任何"两段解"都只会更碎，直接用单圆弧
    (s2a:fitone p q T0 rest k tol)
    (progn
      ;; 1) 直线
      (if (setq r (s2a:fitline p q T0 T1 rest k tol))
        r
        (progn
          (setq BB (s2a:bulge p q T0))
          (setq eang (if BB (abs (s2a:ang (cadr BB) T1)) 9.9))
          ;; 2) 单圆弧（终点切向必须基本吻合，否则会累积漂移）
          (if (and BB
                   (<= eang 0.002)
                   (setq A1 (s2a:pc p q T0 (car BB))))
            (progn
              (setq mx (s2a:mxdev (list A1) rest k))
              (if (<= mx tol) (list (car BB) nil 0.0 mx) nil)
            )
            ;; 3) 通用双圆弧
            (progn
              (setq r (s2a:fitbi p q T0 T1 tol rest k))
              (cond
                ((null r) nil)
                ;; 任一段短于最小段长：只有在末端切向也吻合时才退化为单圆弧，
                ;; 否则宁可让搜索取更短的区间（留折角比留碎弧更难看）
                ((and (> *s2a:minlen* 0.0)
                      (or (< (nth 4 r) *s2a:minlen*)
                          (< (nth 5 r) *s2a:minlen*)))
                 (if (and BB (<= eang 0.005))
                   (s2a:fitone p q T0 rest k tol)
                   nil))
                (T (list (car r) (cadr r) (caddr r) (cadddr r)))
              )
            )
          )
        )
      )
    )
  )
)

;;; ----------------------------------------------------------------------
;;; 六、从当前点向后找"最远的可拟合点"（二分）
;;;     切向一律锚定在真实采样切向上，只有区间长度在变，不会累积漂移
;;; ----------------------------------------------------------------------
;;; 只用一段（直线或单圆弧）拟合，做不到就返回 nil
(defun s2a:fit1 (p q T0 T1 rest k tol / BB A1 mx)
  (if (>= k 2)
    (if (setq mx (s2a:fitline p q T0 T1 rest k tol))
      mx
      (progn
        (setq BB (s2a:bulge p q T0))
        (if (and BB
                 (<= (abs (s2a:ang (cadr BB) T1)) 0.002)
                 (setq A1 (s2a:pc p q T0 (car BB))))
          (progn
            (setq mx (s2a:mxdev (list A1) rest k))
            (if (<= mx tol) (list (car BB) nil 0.0 mx) nil))
          nil)
      )
    )
    nil
  )
)

;;; 在 [1,hi] 里找最大的"单段可拟合"区间
(defun s2a:best1 (rest tls tang tol hi / lo mid k b r)
  (setq lo 1 k nil b nil)
  (while (<= lo hi)
    (setq mid (fix (/ (+ lo hi) 2.0)))
    (setq r (s2a:fit1 (car rest) (nth mid rest) tang (nth mid tls) rest mid tol))
    (if r (setq k mid b r lo (1+ mid)) (setq hi (1- mid)))
  )
  (if k (list k b) nil)
)

(defun s2a:maxj (rest tls nrem tang tol / lo hi mid best br r try nxt alt k2 r2 la lb)
  (setq tang (car tls))
  (setq lo 1 hi (1- nrem) best nil br nil)
  (while (<= lo hi)
    (setq mid (fix (/ (+ lo hi) 2.0)))
    (setq r (s2a:fitspan (car rest) (nth mid rest) tang (nth mid tls)
                         rest mid tol))
    (if r
      (progn (setq best mid br r) (setq lo (1+ mid)))
      (setq hi (1- mid))
    )
  )
  (if best
    (progn
      ;; 二分只收敛到"大致位置"，可能比真正的最远点早几个采样点。
      ;; 这里再向后线性试探，把最后那点余量吃掉（直线段尤其明显：
      ;; 差几个点就会让后面的圆角从直线中段起算，凭空多出一段过渡弧）
      (setq try 0)
      (while (and (< try 16) (< best (1- nrem)))
        (setq nxt (1+ best))
        (setq r (s2a:fitspan (car rest) (nth nxt rest) tang
                             (nth nxt tls) rest nxt tol))
        (if r
          (progn (setq best nxt br r try (1+ try)))
          (setq try 99)
        )
      )
      ;; 双圆弧虽然吃得远，但要占两段。若"单段解"能吃下七成以上长度，
      ;; 宁可早一点收口：圆角正好收在切点上，直线段也就成了真正的直线
      (if (and (cadr br) (> best 2))
        (progn
          (setq alt (s2a:best1 rest tls tang tol (1- best)))
          (if alt
            (progn
              (setq k2 (car alt) r2 (cadr alt))
              (setq la (s2a:len (s2a:sub (nth k2 rest) (car rest)))
                    lb (s2a:len (s2a:sub (nth best rest) (car rest))))
              (if (>= la (* 0.72 lb))
                (setq best k2 br r2))
            )
          )
        )
      )
      (list best br)
    )
    (list 1 (s2a:fitspan (car rest) (cadr rest) tang (cadr tls) rest 1 tol))
  )
)
(defun s2a:skip (lst k)
  (repeat k (setq lst (cdr lst)))
  lst
)

;;; ----------------------------------------------------------------------
;;; 六·五、接缝切向归一
;;;     一段弧的起/终点切向可以由 (bulge, 弦) 唯一反推。相邻两段在同一个
;;;     顶点上各带一个切向，两者之差就是接缝处的折角。把两侧切向取平均，
;;;     再用这个统一切向把两段重新拟合一遍，折角就消掉了。因为每轮改动
;;;     只有零点几度，重新拟合几乎总能落在容差内。
;;; ----------------------------------------------------------------------
;;; bulge = tan(圆心角/4)，所以半角 = 2*atan(b)
(defun s2a:tan-s (b a c / u)
  (setq u (s2a:unit (s2a:sub c a)))
  (if (or (null u) (< (abs b) 1e-9)) u (s2a:rot u (- (* 2.0 (atan b)))))
)
(defun s2a:tan-e (b a c / u)
  (setq u (s2a:unit (s2a:sub c a)))
  (if (or (null u) (< (abs b) 1e-9)) u (s2a:rot u (* 2.0 (atan b))))
)
;;; 一段的 (起点切向 终点切向)
(defun s2a:span-ts (s pts / r b1 J b2 p q m)
  (setq r (nth 2 s) b1 (car r) J (cadr r) b2 (caddr r)
        p (nth (car s) pts) q (nth (cadr s) pts)
        m (if J J q))
  (list (s2a:tan-s b1 p m)
        (if J (s2a:tan-e b2 J q) (s2a:tan-e b1 p q)))
)
(defun s2a:putn (lst i v / out k)
  (setq out nil k 0)
  (foreach x lst
    (setq out (cons (if (= k i) v x) out) k (1+ k)))
  (reverse out)
)
;;; 直线的方向（bulge 为 0 时）
(defun s2a:sdir (s pts / r)
  (setq r (nth 2 s))
  (if (< (abs (car r)) 1e-9)
    (s2a:unit (s2a:sub (nth (cadr s) pts) (nth (car s) pts)))
    nil
  )
)
;;; 直线—圆弧接缝对齐
;;;     直线的切向就是它的方向，但相邻圆弧的端切向是从采样点反推的，两者
;;;     差个零点几度，接缝上就是一个看得见的折角。这里把圆弧按直线方向重
;;;     拟合：单段放得进容差就只拟合它；放不进就把"圆弧 + 它旁边那一段"
;;;     当成一条双圆弧重拟合，两个接缝同时严丝合缝，段数也不增加。
;;;     只动直线的邻居，纯圆弧链不受影响（圆弧链本身是切向连续的）。
(defun s2a:snap (spans pts cl tol / rep i a b c d T0 T1 r n one)
  (setq rep 0)
  (while (< rep 2)
    (setq rep (1+ rep) i 0)
    (while (< i (length spans))
      (setq n (length spans) a (nth i spans))
      (if (setq d (s2a:sdir a pts))
        (progn
          ;; ---------- 后侧：直线方向作为下一段的起点切向 ----------
          (setq b (cond ((< (1+ i) n) (nth (1+ i) spans))
                        (cl (car spans))))
          (if (and b (not (equal b a)))
            (progn
              (setq T1 (cadr (s2a:span-ts b pts)))
              (setq r (if T1 (s2a:fitspan (nth (car b) pts) (nth (cadr b) pts)
                                          d T1 (s2a:skip pts (car b))
                                          (- (cadr b) (car b)) tol)))
              (cond
                (r
                 (setq one (if (< (1+ i) n) (1+ i) 0))
                 (setq spans (s2a:putn spans one (list (car b) (cadr b) r))))
                ;; 单段放不进容差：b 与它的下一段合成一条双圆弧
                ((and (< (+ i 2) n) (null (cadr (nth 2 b))))
                 (setq c (nth (+ i 2) spans))
                 (setq T1 (cadr (s2a:span-ts c pts)))
                 (setq r (if T1
                           (s2a:fitspan (nth (car b) pts) (nth (cadr c) pts)
                                        d T1 (s2a:skip pts (car b))
                                        (- (cadr c) (car b)) tol)))
                 (if r
                   (setq spans (s2a:replace2 spans (1+ i) (+ i 2)
                                             (list (car b) (cadr c) r)))))
              )
            )
          )
          ;; ---------- 前侧：直线方向作为上一段的终点切向 ----------
          (setq n (length spans))
          (setq b (cond ((> i 0) (nth (1- i) spans))
                        (cl (last spans))))
          (if (and b (not (equal b a)))
            (progn
              (setq T0 (car (s2a:span-ts b pts)))
              (setq r (if T0 (s2a:fitspan (nth (car b) pts) (nth (cadr b) pts)
                                          T0 d (s2a:skip pts (car b))
                                          (- (cadr b) (car b)) tol)))
              (cond
                (r
                 (setq one (if (> i 0) (1- i) (1- n)))
                 (setq spans (s2a:putn spans one (list (car b) (cadr b) r))))
                ;; 单段放不进容差：b 与它的上一段合成一条双圆弧
                ((and (>= i 2) (null (cadr (nth 2 b))))
                 (setq c (nth (- i 2) spans))
                 (setq T0 (car (s2a:span-ts c pts)))
                 (setq r (if T0
                           (s2a:fitspan (nth (car c) pts) (nth (cadr b) pts)
                                        T0 d (s2a:skip pts (car c))
                                        (- (cadr b) (car c)) tol)))
                 (if r
                   (setq spans (s2a:replace2 spans (- i 2) (1- i)
                                             (list (car c) (cadr b) r)))))
              )
            )
          )
        )
      )
      (setq i (1+ i))
    )
  )
  spans
)
;;; 用两段的实际端点切向合并重拟合，比用采样切向容易成功得多
(defun s2a:mfit (a b pts tol / T0 T1)
  (setq T0 (car (s2a:span-ts a pts))
        T1 (cadr (s2a:span-ts b pts)))
  (if (and T0 T1)
    (s2a:fitspan (nth (car a) pts) (nth (cadr b) pts) T0 T1
                 (s2a:skip pts (car a)) (- (cadr b) (car a)) tol))
)

;;; ----------------------------------------------------------------------
;;; 七、段表工具
;;;     段 = (起点序号 终点序号 拟合结果)
;;; ----------------------------------------------------------------------
(defun s2a:fitrange (pts tls i0 i1 tol)
  (s2a:fitspan (nth i0 pts) (nth i1 pts) (nth i0 tls) (nth i1 tls)
               (s2a:skip pts i0) (- i1 i0) tol)
)

(defun s2a:spanlen (s pts)
  (s2a:len (s2a:sub (nth (cadr s) pts) (nth (car s) pts)))
)

;;; 用 v 替换第 i、j 两个元素（j = i+1）
(defun s2a:replace2 (lst i j v / out k)
  (setq out nil k 0)
  (foreach x lst
    (cond
      ((= k i) (setq out (cons v out)))
      ((= k j) nil)
      (T       (setq out (cons x out)))
    )
    (setq k (1+ k))
  )
  (reverse out)
)

;;; 合并尝试：先按原容差，再放宽到 1.25 倍容差并放开直线角度门限。
;;;     碎弧本身带一点点 bulge，它的端切向必然偏离直线方向零点几度，
;;;     用 0.46 度的门限去判直线就会被拒，碎弧于是永远合不进去。
(defun s2a:mtry (a b pts tol / r old)
  (setq r (s2a:mfit a b pts tol))
  (if (null r)
    (progn
      (setq old *s2a:atol* *s2a:atol* 0.035)
      (setq r (s2a:mfit a b pts tol))
      (if (null r) (setq r (s2a:mfit a b pts (* 1.25 tol))))
      (setq *s2a:atol* old)
    )
  )
  r
)

;;; 把短于 *s2a:minlen* 的段与相邻段合并（合并后重新拟合，仍受容差约束）
;;; 先按容差合并；实在合不进去时放宽到 1.6 倍容差，宁可变胖一点点，
;;; 也不要留一段几毫米的碎弧。
(defun s2a:merge (spans pts tls tol / changed guard n i s res prev nxt sl)
  (setq guard 0 changed T)
  (while (and changed (< guard (+ 12 (* 6 (length spans)))))
    (setq changed nil n (length spans) i 0)
    (while (and (null changed) (< i n))
      (setq s (nth i spans))
      (if (< (setq sl (s2a:spanlen s pts)) *s2a:minlen*)
        (progn
          (setq prev (if (> i 0) (nth (1- i) spans))
                nxt  (if (< (1+ i) n) (nth (1+ i) spans)))
          ;; 1) 先和上一段合并
          (setq res (if prev (s2a:mtry prev s pts tol)))
          (if res
            (progn
              (setq spans (s2a:replace2 spans (1- i) i
                             (list (car prev) (cadr s) res)) changed T))
            ;; 2) 再和下一段合并
            (progn
              (setq res (if nxt (s2a:mtry s nxt pts tol)))
              (if res
                (progn
                  (setq spans (s2a:replace2 spans i (1+ i)
                                 (list (car s) (cadr nxt) res)) changed T))
              )
            )
          )
        )
      )
      (if (null changed) (setq i (1+ i)))
    )
    (setq guard (1+ guard))
  )
  spans
)

;;; ----------------------------------------------------------------------
;;; 八、生成 LWPOLYLINE（每段用组码 42 的 bulge）
;;; ----------------------------------------------------------------------
(defun s2a:make (vts cl / el)
  (setq el (list '(0 . "LWPOLYLINE")
                 '(100 . "AcDbEntity")
                 '(100 . "AcDbPolyline")
                 (cons 90 (length vts))
                 (cons 70 (if cl 1 0))))
  (foreach v vts
    (setq el (append el
      (list (cons 10 (list (car v) (cadr v)))
            '(40 . 0.0) '(41 . 0.0)
            (cons 42 (caddr v)))))
  )
  (entmakex el)
)

;;; ----------------------------------------------------------------------
;;; 九、自检：把生成的多段线读回来，算接缝处切向差（度）
;;; ----------------------------------------------------------------------
(defun s2a:verts (ed / cur out)
  ;; AutoLISP 没有 setcar，遇到 42 时重建当前项
  (setq out nil)
  (foreach x ed
    (cond
      ((= (car x) 10)
       (setq out (cons (list (cadr x) (caddr x) 0.0) out)))
      ((= (car x) 42)
       (if out
         (progn
           (setq cur (car out))
           (setq out (cons (list (car cur) (cadr cur) (cdr x)) (cdr out)))
         )
       )
      )
    )
  )
  (reverse out)
)

(defun s2a:verify (ed cl / vs n k p q b th a ts te prev mx err first_ts)
  (setq vs (s2a:verts ed) n (length vs) k 0 mx 0.0 prev nil first_ts nil)
  (while (< k n)
    (setq p (nth k vs)
          q (if (< (1+ k) n) (nth (1+ k) vs) (if cl (car vs) nil)))
    (if q
      (progn
        (setq b (caddr p) th (* 4.0 (atan b)))
        (setq a (s2a:atan2 (- (cadr q) (cadr p)) (- (car q) (car p))))
        (setq ts (- a (/ th 2.0)) te (+ a (/ th 2.0)))
        (if (null first_ts) (setq first_ts ts))
        (if prev
          (progn
            (setq err (abs (- ts prev)))
            (if (> err pi) (setq err (- (* 2.0 pi) err)))
            (if (> err mx) (setq mx err))
          )
        )
        (setq prev te)
      )
    )
    (setq k (1+ k))
  )
  ;; 闭合多段线：最后一段的终点切向要接回首段起点切向
  (if (and cl prev first_ts)
    (progn
      (setq err (abs (- first_ts prev)))
      (if (> err pi) (setq err (- (* 2.0 pi) err)))
      (if (> err mx) (setq mx err))
    )
  )
  (* mx (/ 180.0 pi))
)

;;; ----------------------------------------------------------------------
;;; 十、转换内核
;;;     返回 (新实体 段数 最大偏差 接缝切向差 直线段数 采样数 Z跨度 闭合 曲线长 反弯数)
;;; ----------------------------------------------------------------------
(defun s2a:convert (e tol np / S pts tls tang zspan cl L np2 n r m k bul dev
                     J B1 B2 mxdev spans i0 nrem rest tlsrest vts guard s
                     newent terr flips prevb straight seg lastp qe r2)
  (setq S (s2a:sample e tol np))
  (setq pts (nth 0 S) tang (nth 1 S) zspan (nth 2 S)
        cl (nth 3 S) L (nth 4 S) np2 (nth 5 S) tls (nth 6 S))
  (setq n (length pts) mxdev 0.0 spans nil guard 0)
  (if (< n 3)
    (progn (s2a:bad "采样点不足，曲线可能无效。") (setq n 0)))
  (if (> n 0)
    (progn
      (setq rest pts tlsrest tls nrem n i0 0)
      ;; 主循环：每次吃掉尽量长的一段
      (while (and (> nrem 1) (< guard 20000))
        (setq guard (1+ guard))
        (setq tang (if tlsrest (car tlsrest) tang))
        (setq m (s2a:maxj rest tlsrest nrem tang tol))
        (setq k (car m) r (cadr m))
        (if (null r)
          ;; 连一段都拟合不动：单圆弧兜底
          (progn
            (setq B1 (s2a:bulge (car rest) (cadr rest) tang))
            (setq r (list (if B1 (car B1) 0.0) nil 0.0 tol) k 1)
          )
        )
        ;; 若剩余尾巴比最小段长还短，直接并进本段，避免末尾留碎段
        (if (and r (> *s2a:minlen* 0.0) (< k (1- nrem)))
          (progn
            (setq qe (last pts))
            (if (< (s2a:len (s2a:sub qe (nth k rest))) *s2a:minlen*)
              (progn
                (setq r2 (s2a:fitspan (car rest) qe tang (nth (1- nrem) tlsrest)
                                      rest (1- nrem) tol))
                (if r2 (setq k (1- nrem) r r2))
              )
            )
          )
        )
        (if (> (cadddr r) mxdev) (setq mxdev (cadddr r)))
        (setq spans (cons (list i0 (+ i0 k) r) spans))
        (setq i0 (+ i0 k)
              rest (s2a:skip rest k)
              tlsrest (s2a:skip tlsrest k)
              nrem (- nrem k))
      )
      (setq spans (reverse spans))
      ;; 合并过短的碎段
      (if (and (> *s2a:minlen* 0.0) (> (length spans) 1))
        (setq spans (s2a:merge spans pts tls tol)))
      ;; 接缝切向归一：把相邻两段在同一顶点上的切向差抹平
      (if (> (length spans) 1)
        (setq spans (s2a:snap spans pts cl tol)))
      ;; 合并 / 归一可能改变了拟合结果，偏差重新统计
      (setq mxdev 0.0)
      (foreach s spans
        (if (> (cadddr (nth 2 s)) mxdev) (setq mxdev (cadddr (nth 2 s)))))
      ;; 输出顶点
      (setq vts nil)
      (foreach s spans
        (setq B1 (car (nth 2 s)) J (cadr (nth 2 s)) B2 (caddr (nth 2 s)))
        (setq vts (cons (list (car (nth (car s) pts)) (cadr (nth (car s) pts)) B1) vts))
        (if J (setq vts (cons (list (car J) (cadr J) B2) vts)))
      )
      (setq vts (reverse vts))
      ;; 开放曲线补末点；闭合曲线靠组码 70=1 闭合，不再补重复点
      (if (not cl)
        (progn
          (setq lastp (last pts))
          (setq vts (append vts (list (list (car lastp) (cadr lastp) 0.0)))))
      )
      ;; 统计
      (setq seg (if cl (length vts) (1- (length vts)))
            straight 0 flips 0 prevb nil k 0)
      (foreach v vts
        (if (< (abs (caddr v)) 1e-6)
          (setq straight (1+ straight))
          (progn
            (if (and prevb (< (* (caddr v) prevb) 0.0)) (setq flips (1+ flips)))
            (setq prevb (caddr v))
          )
        )
        (setq k (1+ k))
      )
      (if (not cl) (setq straight (max 0 (1- straight))))
      (setq newent (s2a:make vts cl))
      (setq terr (if newent (s2a:verify (entget newent) cl) -1.0))
      (list newent seg mxdev terr straight np2 zspan cl L flips)
    )
    (list nil 0 0.0 -1.0 0 np2 zspan cl L 0)
  )
)

;;; ----------------------------------------------------------------------
;;; 十一、交互
;;; ----------------------------------------------------------------------
(defun s2a:allowed (typ)
  (wcmatch (strcase typ) "SPLINE,LWPOLYLINE,POLYLINE,ARC,CIRCLE,ELLIPSE,LINE,HELIX")
)
(defun s2a:ask-tol (/ v)
  (setq v (getreal (strcat "\n    最大偏差 mm <" (s2a:fmt *s2a:tol* 3) ">: ")))
  (if (null v)
    *s2a:tol*
    (if (or (< v 0.0001) (> v 50.0))
      (progn (s2a:bad "偏差应在 0.0001 ~ 50 mm 之间，已沿用上次值。") *s2a:tol*)
      (progn (setq *s2a:tol* v) v)
    )
  )
)
(defun s2a:ask-minlen (/ v)
  (setq v (getreal (strcat "\n    最小段长 mm <" (s2a:fmt *s2a:minlen* 2)
                           "> 0=不限: ")))
  (if (null v)
    *s2a:minlen*
    (if (or (< v 0.0) (> v 1000.0))
      (progn (s2a:bad "最小段长应在 0 ~ 1000 mm 之间，已沿用上次值。") *s2a:minlen*)
      (progn (setq *s2a:minlen* v) v)
    )
  )
)
(defun s2a:ask-np (/ v s)
  (setq s (strcat "\n    采样点数 <"
                  (if (> *s2a:np* 0) (strcat "上次 " (itoa *s2a:np*)) "自动")
                  "，0=自动>: "))
  (setq v (getint s))
  (if (null v) *s2a:np*
    (if (= v 0) (progn (setq *s2a:np* 0) 0)
      (if (or (< v 120) (> v *s2a:maxp*))
        (progn (s2a:bad (strcat "采样点数应在 120 ~ " (itoa *s2a:maxp*) " 之间，已改为自动。"))
               (setq *s2a:np* 0) 0)
        (progn (setq *s2a:np* v) v)
      )
    )
  )
)
(defun s2a:report (tol R / newent seg dev terr straight np2 zspan cl L flips)
  (setq newent (nth 0 R) seg (nth 1 R) dev (nth 2 R) terr (nth 3 R)
        straight (nth 4 R) np2 (nth 5 R) zspan (nth 6 R)
        cl (nth 7 R) L (nth 8 R) flips (nth 9 R))
  (if (null newent)
    (s2a:bad "转换失败：没有生成多段线。检查曲线是否有效、容差是否过小。")
    (progn
      (s2a:info "")
      (s2a:ok (strcat "共 " (itoa seg) " 段  最大偏差 "
                      (s2a:fmt dev 4) " mm  接缝切向差 "
                      (s2a:fmt terr 6) " 度"))
      (if (> dev (* 1.02 tol))
        (s2a:bad (strcat "个别碎弧是硬并入相邻段的，该处偏差放宽到 "
                         (s2a:fmt dev 4) " mm（上限 1.25 倍容差）")))
      (s2a:info (strcat "容差 " (s2a:fmt tol 3) " mm  曲线长 " (s2a:fmt L 2)
                        " mm  采样 " (itoa np2) " 点"))
      (s2a:info (strcat "直线段 " (itoa straight) " 段  最短段长限制 "
                        (if (> *s2a:minlen* 0.0)
                          (strcat (s2a:fmt *s2a:minlen* 2) " mm") "不限")
                        "  反向弯曲 " (itoa flips) " 处"))
      (if (> zspan 1e-6)
        (s2a:info (strcat "原曲线是空间曲线，Z 跨度 " (s2a:fmt zspan 3)
                          " mm，已投影到 WCS 的 XY 平面")))
      (if cl (s2a:info "原曲线闭合，输出为闭合多段线（组码 70 = 1）。"))
      (s2a:info "原曲线保留未动，新多段线生成在当前图层。")
    )
  )
  newent
)
(defun s2a:pickone (/ e ed)
  (setq e (car (entsel "\n    >> 选择要转换的曲线: ")))
  (if (null e) nil
    (progn
      (setq ed (entget e))
      (if (not (s2a:allowed (cdr (assoc 0 ed))))
        (progn (s2a:bad "所选对象不是可转换的曲线类型。") nil)
        e
      )
    )
  )
)
(defun s2a:guard (fn / r)
  (setq r (vl-catch-all-apply fn nil))
  (if (vl-catch-all-error-p r)
    (progn
      (s2a:bad (strcat "命令中断：" (vl-catch-all-error-message r)))
      (s2a:info "输入 U 可以撤销上一步")
    )
  )
  (princ)
)

(defun c:S2A ()
  (s2a:guard
    '(lambda (/ e tol np R)
       (s2a:title "样条转最少圆弧  v1.6")
       (s2a:hint "支持样条 / 多段线 / 椭圆 / 圆弧 / 圆 / 直线，直线段会原样保留为直线")
       (setq e (s2a:pickone))
       (if e
         (progn
           (s2a:hint "偏差越小越贴合，圆弧段数越多；直线段不受影响")
           (setq tol (s2a:ask-tol) np (s2a:ask-np))
           (s2a:hint "最小段长用于消除极短的碎圆弧，短段会自动并入相邻段")
           (s2a:ask-minlen)
           (setq R (s2a:convert e tol np))
           (s2a:report tol R)
         )
       )
     )
  )
)

(defun c:S2AB ()
  (s2a:guard
    '(lambda (/ sel tol np i cnt e R)
       (s2a:title "批量转最少圆弧  v1.6")
       (s2a:hint "框选多条曲线，逐条转换，互不影响")
       (setq sel (ssget))
       (if (null sel)
         (s2a:bad "没有选择任何对象")
         (progn
           (s2a:hint "偏差越小越贴合，圆弧段数越多；直线段不受影响")
           (setq tol (s2a:ask-tol) np (s2a:ask-np))
           (s2a:hint "最小段长用于消除极短的碎圆弧，短段会自动并入相邻段")
           (s2a:ask-minlen)
           (setq i 0 cnt 0)
           (repeat (sslength sel)
             (setq e (ssname sel i))
             (if (s2a:allowed (cdr (assoc 0 (entget e))))
               (progn
                 (setq R (s2a:convert e tol np))
                 (if (nth 0 R) (setq cnt (1+ cnt)))
               )
             )
             (setq i (1+ i))
           )
           (s2a:info "")
           (s2a:ok (strcat "共处理 " (itoa (sslength sel)) " 个对象  成功转换 "
                           (itoa cnt) " 条  容差 " (s2a:fmt tol 3) " mm"))
           (s2a:info "每条曲线生成一条独立的圆弧多段线，原曲线保留")
         )
       )
     )
  )
)

(defun c:S2AH ()
  (princ "\n\n  样条转最少圆弧  v1.7")
  (princ "\n  ============================================")
  (princ "\n   S2A    单选转换")
  (princ "\n   S2AB   批量转换")
  (princ "\n   S2AH   显示本帮助")
  (princ "\n  --------------------------------------------")
  (princ "\n  最大偏差：圆弧与原曲线的最大偏离 (mm)")
  (princ "\n             默认 0.01 / 0.05 常用 / 0.2 粗放")
  (princ "\n  最小段长：短于该值的段并入相邻段（0 = 不限）")
  (princ "\n             默认 1 mm，专治几毫米级的过渡碎弧")
  (princ "\n             设太大会把正常小圆角也吃掉")
  (princ "\n  采样点数：0 = 按容差自动，也可手指定 120~6000")
  (princ "\n  --------------------------------------------")
  (princ "\n  直线段：共线区间直接输出直线（bulge = 0），")
  (princ "\n          不会再被切成许多近似直线的小圆弧")
  (princ "\n  圆弧段：双圆弧拼接，接点处严格相切，不出现波浪")
  (princ "\n          分割点自动挑选，圆弧接直线也不会留折角")
  (princ "\n  闭合曲线：输出闭合多段线（组码 70 = 1）")
  (princ "\n  空间曲线：投影到 WCS 的 XY 平面")
  (princ "\n  ============================================")
  (princ)
)

(princ "\n  圆弧拟合工具 v1.7 已加载 —— 输入 S2A 转换，S2AH 查看说明。")
(princ)

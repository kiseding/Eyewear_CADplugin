using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using Media=System.Windows.Media;
using WPoint=System.Windows.Point;

static partial class Geometry {
    // MK uses the drawing as a fixed orthographic front. Depth increases
    // towards the wearer; thicknesses are measured along this same axis.
    sealed class Brow {
        readonly List<P>[] lens=new List<P>[2], rim=new List<P>[2], cord=new List<P>[2];
        readonly P[] center=new P[2];
        readonly double[] nose=new double[2];
        readonly double radius, face, tilt, lensT, rimT, browT, inset, wire;
        readonly string mode;
        readonly List<P> brow;
        readonly double top,right;
        const double Snap=0.05;

        static List<P> Loop(List<P> p) {
            if(p.Count<4 || (p[0]-p.Last()).Norm>Eps) throw new InvalidDataException("MK_OPEN");
            p.RemoveAt(p.Count-1);
            Validate(new List<List<P>>{p});
            if(Math.Abs(Area(p))<1e-6) Fail("SHORT",p[0]);
            return p;
        }
        static void Orient(List<P> path) {
            if(path.Count<2 || path.First().X==path.Last().X) throw new InvalidDataException("MK_BROW");
            if(path.First().X>path.Last().X) path.Reverse();
        }
        // Fractional index on the nearest segment. Do not depend on drawing
        // direction, the start vertex of a closed polyline or sample spacing.
        static double Nearest(List<P> p,P q,out double dist) {
            dist=double.MaxValue;
            double index=0;
            for(int j=0;j<p.Count;j++) {
                P d=p[(j+1)%p.Count]-p[j],v=q-p[j];
                double u=Math.Max(0,Math.Min(1,v.Dot(d)/d.Dot(d)));
                double e=(v-d*u).Norm;
                if(e<dist) { dist=e; index=j+u; }
            }
            return index;
        }
        static List<P> Walk(List<P> p,double a,double b) {
            if(b<a) b+=p.Count;
            var result=new List<P>();
            for(int j=(int)Math.Floor(a)+1;j<b-1e-9;j++) result.Add(p[j%p.Count]);
            return result;
        }
        List<P> Upper(int i,P start,P end) {
            List<P> guide=null;
            double a=0,b=0,best=double.MaxValue;
            foreach(var p in new[]{lens[i],rim[i]}) {
                if(p==null) continue;
                double d,e,u=Nearest(p,start,out d),v=Nearest(p,end,out e);
                if(Math.Max(d,e)<best) {best=Math.Max(d,e);guide=p;a=u;b=v;}
            }
            if(best>Snap+0.005 || (start.X-center[i].X)*(end.X-center[i].X)>=0)
                throw new InvalidDataException(i==0?"MK_LEFT":"MK_RIGHT");
            var up=Walk(guide,a,b);
            var down=Walk(guide,b,a);
            down.Reverse();
            if(up.Count==0 || down.Count==0) throw new InvalidDataException("MK_BROW");
            if(up.Max(p=>p.Y)<down.Max(p=>p.Y)) {var tmp=up;up=down;down=tmp;}
            down.Insert(0,start);down.Add(end);cord[i]=down;
            return up.Where(p=>(p-start).Norm>Eps && (p-end).Norm>Eps).ToList();
        }
        // Closed brows already contain the two upper arcs. Recover their
        // terminal contacts for the lower nylon runs only.
        void Contacts(int i) {
            var hits=new List<P>();
            foreach(P p in brow) {
                double d;Nearest(lens[i],p,out d);
                if(d<=Snap+0.005) hits.Add(p);
            }
            if(hits.Count<2) throw new InvalidDataException(i==0?"MK_LEFT":"MK_RIGHT");
            var ordered=hits.OrderBy(p=>p.X).ToList();
            Upper(i,ordered.First(),ordered.Last());
        }
        public Brow(TextReader input,double r) {
            mode=input.ReadLine();
            double[] v=Numbers(input.ReadLine());
            if(v.Length!=7 || (mode!="A" && mode!="B" && mode!="C")) throw new InvalidDataException("INPUT");
            radius=r; face=Math.Tan(v[0]*Math.PI/180); tilt=Math.Tan(v[1]*Math.PI/180);
            lensT=v[2];rimT=v[3];browT=v[4];inset=v[5];wire=v[6];
            if(r<=0 || Math.Abs(v[0])>30 || Math.Abs(v[1])>30 || lensT<=0 || browT<=0 ||
               (mode!="C" && rimT<=0) || (mode=="A" && (inset<=0 || inset>=browT || inset>rimT)) ||
               (mode=="C" && (wire<=0 || wire>lensT))) throw new InvalidDataException("MK_THICK");
            var paths=new List<List<P>>();
            string line;
            while((line=input.ReadLine())!=null) {
                if(line=="P") {paths.Add(new List<P>());continue;}
                double[] xy=Numbers(line);P q=new P(xy[0],xy[1]);
                var path=paths.Last();
                if(path.Count==0 || (q-path.Last()).Norm>Eps) path.Add(q);
            }
            int n=0;
            for(int i=0;i<2;i++) {
                var p=lens[i]=Loop(paths[n++]);
                center[i]=new P((p.Min(q=>q.X)+p.Max(q=>q.X))/2,(p.Min(q=>q.Y)+p.Max(q=>q.Y))/2);
                if(mode!="C") {
                    var outer=rim[i]=Loop(paths[n++]);
                    if(!Inside(p[0],outer)) throw new InvalidDataException("MK_RIM");
                    Validate(new List<List<P>>{p,outer});
                }
                var edge=rim[i]??p;
                nose[i]=i==0?edge.Max(q=>q.X):edge.Min(q=>q.X);
            }
            if(nose[1]<=nose[0]+Eps) throw new InvalidDataException("MK_ORDER");
            var crest=paths[n++];
            if(n==paths.Count) {
                brow=Loop(crest);
                if(mode=="C") {Contacts(0);Contacts(1);}
            } else {
                var bridge=paths[n];Orient(crest);Orient(bridge);
                var left=Upper(0,bridge[0],crest[0]);
                var rightSide=Upper(1,crest.Last(),bridge.Last());
                bridge.Reverse();
                brow=Loop(crest.Concat(rightSide).Concat(bridge).Concat(left).Concat(new[]{crest[0]}).ToList());
            }
            if(brow.Min(p=>p.X)>=center[0].X || brow.Max(p=>p.X)<=center[1].X ||
               brow.Max(p=>p.Y)<=Math.Min(center[0].Y,center[1].Y)) throw new InvalidDataException("MK_BROW");
            var all=brow.Concat(rim[0]??lens[0]).Concat(rim[1]??lens[1]).ToList();
            double front=all.Min(p=>Depth(p))-browT-1;
            top=all.Max(p=>p.Y)+40-front;right=all.Max(p=>p.X)+50-front;
        }
        double Eye(int i,P p) {
            P a=p-center[i];double z=radius*radius-a.Dot(a);
            if(z<=0) Fail("RADIUS",p);
            return radius-Math.Sqrt(z)+(i==0?-face:face)*a.X-tilt*a.Y;
        }
        double Depth(P p) {
            if(p.X<=nose[0]) return Eye(0,p);
            if(p.X>=nose[1]) return Eye(1,p);
            double u=(p.X-nose[0])/(nose[1]-nose[0]);
            return (1-u)*Eye(0,new P(nose[0],p.Y))+u*Eye(1,new P(nose[1],p.Y));
        }
        // Cut the actual footprint into strips, pairing intersections by parity
        // to keep holes and concave lobes. A section's depth is convex within
        // each eye; split at both bridge seams before finding its extrema.
        P Bounds(bool side,double axis,double lo,double hi) {
            double min=double.MaxValue,max=double.MinValue;
            Func<double,double> f=t=>Depth(side?new P(t,axis):new P(axis,t));
            var cuts=new List<double>{lo};
            if(side) foreach(double x in nose) if(x>lo && x<hi) cuts.Add(x);
            cuts.Add(hi);
            for(int j=1;j<cuts.Count;j++) {
                double a=cuts[j-1],b=cuts[j],fa=f(a),fb=f(b);
                min=Math.Min(min,Math.Min(fa,fb));max=Math.Max(max,Math.Max(fa,fb));
                for(int k=0;k<24 && b-a>0.0001;k++) {
                    double u=(2*a+b)/3,v=(a+2*b)/3;
                    if(f(u)<f(v)) b=v; else a=u;
                }
                min=Math.Min(min,f((a+b)/2));
            }
            return new P(min,max);
        }
        static double Hit(Edge edge,double x) {
            return edge.A.Y+(edge.B.Y-edge.A.Y)*(x-edge.A.X)/(edge.B.X-edge.A.X);
        }
        Media.PathGeometry Project(bool side,List<P> outer,List<P> hole,double shift,double thickness) {
            var edges=new List<Edge>();
            foreach(var loop in new[]{outer,hole}) if(loop!=null) {
                P a=loop.Last();
                foreach(P b in loop) {
                    var e=new Edge{A=side?new P(a.Y,a.X):a,B=side?new P(b.Y,b.X):b};
                    if(e.Right-e.Left>1e-8) edges.Add(e);
                    a=b;
                }
            }
            var xs=edges.SelectMany(e=>new[]{e.Left,e.Right}).Distinct().OrderBy(x=>x).ToList();
            var strips=new Media.StreamGeometry{FillRule=Media.FillRule.Nonzero};
            using(var ctx=strips.Open()) for(int j=1;j<xs.Count;j++) {
                double a=xs[j-1],b=xs[j],mid=(a+b)/2;
                if(b-a<1e-8) continue;
                var active=edges.Where(e=>e.Left<mid && e.Right>mid).OrderBy(e=>Hit(e,mid)).ToList();
                if(active.Count%2!=0) throw new InvalidDataException("MK_OPEN");
                int count=(int)Math.Ceiling((b-a)/0.25);
                for(int k=0;k<active.Count;k+=2) {
                    var high=new List<WPoint>();
                    for(int t=0;t<=count;t++) {
                        double x=a+(b-a)*t/count;
                        P z=Bounds(side,x,Hit(active[k],x),Hit(active[k+1],x));
                        var low=new WPoint(x,z.X+shift);
                        if(t==0) ctx.BeginFigure(low,true,true); else ctx.LineTo(low,true,false);
                        high.Add(new WPoint(x,z.Y+shift+thickness));
                    }
                    high.Reverse();ctx.PolyLineTo(high,true,false);
                }
            }
            return strips.GetOutlinedPathGeometry(0.001,Media.ToleranceType.Absolute);
        }
        Media.PathGeometry Wire(bool side,List<P> path) {
            var line=new Media.StreamGeometry();
            using(var ctx=line.Open()) {
                for(int j=0;j<path.Count;j++) {
                    P a=path[Math.Max(0,j-1)],d=path[j]-a;
                    int n=Math.Max(1,(int)Math.Ceiling(d.Norm/0.25));
                    for(int k=1;k<=n;k++) {
                        P p=a+d*((double)k/n);
                        var q=new WPoint(side?p.Y:p.X,Depth(p)+lensT/2);
                        if(j==0) ctx.BeginFigure(q,false,false);else ctx.LineTo(q,true,false);
                    }
                }
            }
            var pen=new Media.Pen(Media.Brushes.Black,wire){LineJoin=Media.PenLineJoin.Round};
            return line.GetWidenedPathGeometry(pen,0.001,Media.ToleranceType.Absolute).GetOutlinedPathGeometry();
        }
        void Emit(TextWriter w,string part,bool side,Media.PathGeometry geometry) {
            int count=0;
            foreach(var figure in geometry.GetFlattenedPathGeometry(0.001,Media.ToleranceType.Absolute).Figures) {
                var points=new List<WPoint>{figure.StartPoint};
                foreach(var seg in figure.Segments) {
                    if(seg is Media.PolyLineSegment) points.AddRange(((Media.PolyLineSegment)seg).Points);
                    else points.Add(((Media.LineSegment)seg).Point);
                }
                var loop=new List<P>();
                foreach(var pt in points) {
                    P p=side?new P(right+pt.Y,pt.X):new P(pt.X,top+pt.Y);
                    if(loop.Count==0 || (loop.Last()-p).Norm>Eps) loop.Add(p);
                }
                if((loop.First()-loop.Last()).Norm<=Eps) loop.RemoveAt(loop.Count-1);
                if(loop.Count<3 || Math.Abs(Area(loop))<1e-6) continue;
                w.WriteLine("{0} {1} {2}",part,side?"S":"T",loop.Count);
                foreach(P p in loop) w.WriteLine(p);
                count++;
            }
            if(count==0) throw new InvalidDataException("MK_EMPTY");
        }
        public void Write(TextWriter w) {
            w.WriteLine("OK 0");
            foreach(bool side in new[]{false,true}) {
                double offset=mode=="C"?(lensT-browT)/2:-0.4-browT+(mode=="A"?inset:0);
                Emit(w,"BROW",side,Project(side,brow,null,offset,browT));
                for(int i=0;i<2;i++) {
                    Emit(w,"LENS",side,Project(side,lens[i],null,0,lensT));
                    if(mode=="C") Emit(w,"WIRE",side,Wire(side,cord[i]));
                    else Emit(w,"RIM",side,Project(side,rim[i],lens[i],-0.4,rimT));
                }
            }
        }
    }
    static void BrowViews(TextReader input,TextWriter output,double r) {
        new Brow(input,r).Write(output);
    }
}

// Local geometry worker. The exchange file contains only selected curves or text.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;

struct P {
    public double X,Y;
    public P(double x,double y) { X=x; Y=y; }
    public static P operator +(P a,P b) { return new P(a.X+b.X,a.Y+b.Y); }
    public static P operator -(P a,P b) { return new P(a.X-b.X,a.Y-b.Y); }
    public static P operator *(P a,double b) { return new P(a.X*b,a.Y*b); }
    public double Cross(P b) { return X*b.Y-Y*b.X; }
    public double Dot(P b) { return X*b.X+Y*b.Y; }
    public double Norm { get { return Math.Sqrt(Dot(this)); } }
    public override string ToString() { return X.ToString("0.0###########")+" "+Y.ToString("0.0###########"); }
}

static partial class Geometry {
    const double Eps=1e-8;
    static double[] Numbers(string s) {
        return s.Split(new[]{' ','\t'},StringSplitOptions.RemoveEmptyEntries).Select(double.Parse).ToArray();
    }
    static void Fail(string reason,P p) { throw new InvalidDataException(reason+" "+p); }

    // Pair exact end joints before closing gaps, independent of selection order.
    // Each open endpoint must have a unique mate. Do not guess across branches.
    static List<List<P>> Join(List<List<P>> paths,double gap,out int bridges) {
        var ends=new List<P>();
        foreach(var part in paths) {
            if(part.Count<2) Fail("SHORT",part.FirstOrDefault());
            ends.Add(part[0]); ends.Add(part.Last());
        }
        int n=ends.Count;
        var mate=Enumerable.Repeat(-1,n).ToArray();
        bridges=0;
        foreach(double tol in new[]{Eps,Math.Max(Eps,gap)}) {
            var order=Enumerable.Range(0,n).Where(i=>mate[i]<0).OrderBy(i=>ends[i].X).ToArray();
            for(int k=0;k<order.Length;k++) {
                int i=order[k];
                for(int l=k+1;l<order.Length;l++) {
                    int j=order[l];
                    if(ends[j].X-ends[i].X>tol+1e-10) break;
                    if((ends[j]-ends[i]).Norm>tol+1e-10) continue;
                    if(i/2==j/2 && paths[i/2].Count<3) continue;
                    if(mate[i]>=0 || mate[j]>=0) Fail("BRANCH",ends[mate[i]>=0?i:j]);
                    mate[i]=j; mate[j]=i;
                    if(tol>Eps) bridges++;
                }
            }
        }
        for(int i=0;i<n;i++) if(mate[i]<0) Fail("GAP",ends[i]);
        var seen=new bool[paths.Count];
        var loops=new List<List<P>>();
        for(int start=0;start<n;start+=2) {
            if(seen[start/2]) continue;
            int i=start;
            var ring=new List<P>();
            do {
                var path=paths[i/2];
                seen[i/2]=true;
                if(i%2!=0) path.Reverse();
                foreach(P p in path) if(ring.Count==0 || (ring.Last()-p).Norm>Eps) ring.Add(p);
                i=mate[i^1];
            } while(i!=start);
            if((ring.Last()-ring[0]).Norm<=Eps) ring.RemoveAt(ring.Count-1);
            if(ring.Count<3) Fail("SHORT",ends[start]);
            loops.Add(ring);
        }
        return loops;
    }
    class Edge {
        public P A,B;
        public int Id,Next;
        public double Left {get{return Math.Min(A.X,B.X);}}
        public double Right {get{return Math.Max(A.X,B.X);}}
        public double Bottom {get{return Math.Min(A.Y,B.Y);}}
        public double Top {get{return Math.Max(A.Y,B.Y);}}
        public bool Straddles(Edge e) {
            double a=(B-A).Cross(e.A-A),b=(B-A).Cross(e.B-A);
            return a*b<=0;
        }
    }
    static void Validate(List<List<P>> loops) {
        var edges=new List<Edge>();
        foreach(var ring in loops) {
            int offset=edges.Count;
            for(int i=0;i<ring.Count;i++) {
                int j=(i+1)%ring.Count;
                P a=ring[i],b=ring[j],c=ring[(j+1)%ring.Count];
                if((a-b).Dot(c-b)>0 && Math.Abs((a-b).Cross(c-b))<1e-12) Fail("CROSS",b);
                edges.Add(new Edge{A=a,B=b,Id=offset+i,Next=offset+j});
            }
        }
        var active=new List<Edge>();
        foreach(var e in edges.OrderBy(x=>x.Left)) {
            active.RemoveAll(x=>x.Right<e.Left);
            foreach(var f in active) {
                if(e.Next==f.Id || f.Next==e.Id || e.Top<f.Bottom || f.Top<e.Bottom) continue;
                if(e.Straddles(f) && f.Straddles(e)) Fail("CROSS",e.A);
            }
            active.Add(e);
        }
    }
    static bool Inside(P p,List<P> ring) {
        bool odd=false;
        P a=ring.Last();
        foreach(P b in ring) {
            if((a.Y>p.Y)!=(b.Y>p.Y) && p.X<a.X+(b.X-a.X)*(p.Y-a.Y)/(b.Y-a.Y)) odd=!odd;
            a=b;
        }
        return odd;
    }
    static double Area(List<P> ring) {
        P o=ring[0],prev=ring.Last()-o;
        double sum=0;
        foreach(P p in ring) { sum+=prev.Cross(p-o); prev=p-o; }
        return sum/2;
    }
    static List<List<P>> ReadLoops(TextReader input,double gap,out int bridges) {
        var parts=new List<List<P>>();
        string line;
        while((line=input.ReadLine())!=null) {
            if(line=="P") { parts.Add(new List<P>()); continue; }
            double[] v=Numbers(line);
            parts.Last().Add(new P(v[0],v[1]));
        }
        var loops=Join(parts,gap,out bridges);
        if(loops.Count==0) throw new InvalidDataException("EMPTY");
        Validate(loops);
        return loops;
    }
    static void Fill(TextReader input,TextWriter output,double gap) {
        int bridges;
        var loops=ReadLoops(input,gap,out bridges);
        var sorted=loops.OrderByDescending(r=>Math.Abs(Area(r))).ToList();
        int[] depth=new int[sorted.Count],parent=new int[sorted.Count];
        for(int i=0;i<sorted.Count;i++) {
            parent[i]=-1;
            for(int j=i-1;j>=0;j--) if(Inside(sorted[i][0],sorted[j])) {
                parent[i]=j; depth[i]=depth[j]+1; break;
            }
        }
        output.WriteLine("OK {0}",bridges);
        for(int i=0;i<sorted.Count;i++) if(depth[i]%2==0) {
            output.WriteLine("H");
            for(int j=i;j<sorted.Count;j++) if(j==i || parent[j]==i) {
                var r=sorted[j];
                double area=Area(r);
                if(Math.Abs(area)<1e-10) Fail("SHORT",r[0]);
                if((area<0)==(j==i)) r.Reverse();
                output.WriteLine("P {0}",r.Count);
                foreach(P p in r) output.WriteLine(p);
            }
        }
    }

    // Orthographic front view, +Z towards observer. Forward rotation Ry(face) Rx(tilt).
    // Lift rays to the visible hemisphere and apply the transpose of the rotation.
    sealed class Lens {
        readonly double r,cf,sf,ct,st;
        public readonly P Pole;
        public Lens(double radius,double face,double tilt) {
            r=radius;
            cf=Math.Cos(face*Math.PI/180); sf=Math.Sin(face*Math.PI/180);
            ct=Math.Cos(tilt*Math.PI/180); st=Math.Sin(tilt*Math.PI/180);
            Pole=new P(r*sf*ct,-r*st);
        }
        public P Lift(P p,P center) {
            P d=p-center;
            double z2=r*r-d.Dot(d);
            if(z2<=1e-10*r*r) Fail("RADIUS",p);
            double z=Math.Sqrt(z2),back=sf*d.X+cf*z;
            if(ct*back-st*d.Y<=1e-6*r) Fail("BACK",p);
            return new P(cf*d.X-sf*z,ct*d.Y+st*back);
        }
        // A straight projected edge generally lifts to a curve. Sample it as well.
        void EdgePoints(List<P> result,P a,P b,P u,P v,P center,int depth) {
            P m=(a+b)*0.5,w=Lift(m,center);
            if((w-(u+v)*0.5).Norm>0.001) {
                if(depth>=18) Fail("RADIUS",m);
                EdgePoints(result,a,m,u,w,center,depth+1);
                EdgePoints(result,m,b,w,v,center,depth+1);
            } else result.Add(u);
        }
        public List<P> Recover(List<P> ring,P center) {
            var result=new List<P>();
            P first=Lift(ring[0],center),u=first;
            for(int i=0;i<ring.Count;i++) {
                int j=(i+1)%ring.Count;
                P v=j==0?first:Lift(ring[j],center);
                EdgePoints(result,ring[i],ring[j],u,v,center,0);
                u=v;
            }
            return result;
        }
        // The pole lies at the original boxing center, not the projected box center.
        // Solve the two extrema-midpoint residuals for the projected sphere center.
        public P Center(List<P> ring) {
            P c=BoxCenter(ring)-Pole;
            const double step=0.00001;
            for(int i=0;i<25;i++) {
                P err=BoxCenter(Recover(ring,c));
                if(err.Norm<1e-7) return c;
                P dx=BoxCenter(Recover(ring,c+new P(step,0)))-err;
                P dy=BoxCenter(Recover(ring,c+new P(0,step)))-err;
                double det=dx.Cross(dy);
                if(Math.Abs(det)<1e-15) break;
                c=c-new P(err.Cross(dy),dx.Cross(err))*(step/det);
            }
            throw new InvalidDataException("CENTER");
        }
    }
    static P BoxCenter(List<P> pts) {
        return new P((pts.Min(p=>p.X)+pts.Max(p=>p.X))*0.5,(pts.Min(p=>p.Y)+pts.Max(p=>p.Y))*0.5);
    }
    static void ReverseLens(TextReader input,TextWriter output,double radius) {
        double[] args=Numbers(input.ReadLine());
        if((args.Length!=2 && args.Length!=4) || radius<=0 || Math.Abs(args[0])>30 || Math.Abs(args[1])>30)
            throw new InvalidDataException("INPUT");
        int bridges;
        var loops=ReadLoops(input,0,out bridges);
        if(loops.Count!=1) throw new InvalidDataException("MULTI");
        var ring=loops[0];
        var lens=new Lens(radius,args[0],args[1]);
        P center=args.Length==4?new P(args[2],args[3])-lens.Pole:lens.Center(ring);
        var restored=lens.Recover(ring,center);
        Validate(new List<List<P>> {restored});
        if(Math.Abs(Area(restored))<1e-8) Fail("SHORT",ring[0]);
        P mid=BoxCenter(restored);
        double width=restored.Max(p=>p.X)-restored.Min(p=>p.X);
        double height=restored.Max(p=>p.Y)-restored.Min(p=>p.Y);
        P destination=new P(ring.Max(p=>p.X)+20+width/2,BoxCenter(ring).Y);
        output.WriteLine("OK 0");
        output.WriteLine("{0} {1} {2}",restored.Count,new P(width,height),destination);
        foreach(P p in restored) output.WriteLine(p-mid);
    }

    static void Line(TextWriter w,P a,P b) {
        if((b-a).Norm>Eps) w.WriteLine("L {0} {1}",a,b);
    }
    static P Cubic(P a,P b,P c,P d,double t) {
        double s=1-t;
        return a*(s*s*s)+b*(3*t*s*s)+c*(3*t*t*s)+d*(t*t*t);
    }
    // Fit each cubic independently, preserving sharp joins and closed counters.
    static void Fit(TextWriter w,P a,P b,P c,P d,double tol,int level) {
        P chord=d-a,mid=Cubic(a,b,c,d,0.5),u=mid-a;
        double length=chord.Norm;
        if(length>Eps) {
            if(Math.Max(Math.Abs(chord.Cross(b-a)),Math.Abs(chord.Cross(c-a)))<=tol*length &&
               chord.Dot(b-a)>=0 && chord.Dot(c-a)>=chord.Dot(b-a) && chord.Dot(d-c)>=0) {
                Line(w,a,d); return;
            }
            double det=2*u.Cross(chord);
            if(Math.Abs(det)>1e-14) {
                double uu=u.Dot(u),vv=chord.Dot(chord);
                P center=a+new P((uu*chord.Y-vv*u.Y)/det,(vv*u.X-uu*chord.X)/det);
                double radius=(a-center).Norm;
                bool ok=(a-center).Cross(d-center)*det>0 && radius<1e7;
                P last=a;
                for(int i=1;ok && i<=16;i++) {
                    P p=Cubic(a,b,c,d,i/16.0);
                    ok=Math.Abs((p-center).Norm-radius)<=tol*0.85 && (last-center).Cross(p-center)*det>=0;
                    last=p;
                }
                if(ok) { w.WriteLine("A {0} {1} {2}",center,det>0?a:d,det>0?d:a); return; }
            }
        }
        if(level>=18 || (length<Eps && (b-a).Norm<Eps && (c-a).Norm<Eps)) { Line(w,a,d); return; }
        P ab=(a+b)*0.5,bc=(b+c)*0.5,cd=(c+d)*0.5;
        Fit(w,a,ab,(ab+bc)*0.5,mid,tol,level+1);
        Fit(w,mid,(bc+cd)*0.5,cd,d,tol,level+1);
    }
    static void Outline(TextReader input,TextWriter output,double tol) {
        string line;
        output.WriteLine("OK 0");
        while((line=input.ReadLine())!=null) {
            double[] box=Numbers(line);
            string family=input.ReadLine(),text=input.ReadLine().Replace("\\P","\n");
            FontStyle style=(FontStyle)(int)box[5];
            using(var path=new GraphicsPath())
            using(var font=new FontFamily(family))
            using(var fmt=(StringFormat)StringFormat.GenericTypographic.Clone()) {
                fmt.Alignment=(StringAlignment)(int)box[6];
                path.AddString(text,font,(int)style,1024,new PointF(0,0),fmt);
                var bounds=path.GetBounds();
                if(bounds.Width<=0 || bounds.Height<=0 || box[2]<=0 || box[3]<=0) throw new InvalidDataException("EMPTY");
                P origin=new P(box[0],box[1]),x=new P(Math.Cos(box[4]),Math.Sin(box[4])),y=new P(-x.Y,x.X);
                var pts=path.PathPoints.Select(p=>origin+x*((p.X-bounds.Left)*box[2]/bounds.Width)+y*((bounds.Bottom-p.Y)*box[3]/bounds.Height)).ToArray();
                var types=path.PathTypes;
                P first=pts[0],prev=first;
                for(int i=0;i<pts.Length;i++) {
                    switch(types[i]&7) {
                        case 0: first=pts[i]; break;
                        case 1: Line(output,prev,pts[i]); break;
                        case 3: Fit(output,prev,pts[i],pts[i+1],pts[i+2],tol,0); i+=2; break;
                        default: throw new InvalidDataException("FONT");
                    }
                    prev=pts[i];
                    if((types[i]&128)!=0) Line(output,prev,first);
                }
            }
        }
    }
    static int Main(string[] args) {
        Thread.CurrentThread.CurrentCulture=CultureInfo.InvariantCulture;
        if(args.Length!=1) return 2;
        string result;
        try {
            using(var input=new StreamReader(args[0],Encoding.GetEncoding(936),true))
            using(var output=new StringWriter()) {
                string mode=input.ReadLine();
                double tol=double.Parse(input.ReadLine());
                if(mode=="TC") Fill(input,output,tol);
                else if(mode=="YT") ShieldViews(input,output,tol);
                else if(mode=="NX") ReverseLens(input,output,tol);
                else if(mode=="ZX" && tol>0) Outline(input,output,tol);
                else throw new InvalidDataException("INPUT");
                result=output.ToString();
            }
        } catch(InvalidDataException e) { result=e.Message; }
          catch(ArgumentException) { result="FONT"; }
          catch(Exception) { result="INPUT"; }
        File.WriteAllText(args[0]+".out",result,Encoding.ASCII);
        return 0;
    }
}

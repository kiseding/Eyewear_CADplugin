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

    // Each font contour is already ordered. Store the outgoing bulge on each
    // vertex, including the final segment back to the first vertex.
    sealed class Ring {
        readonly List<string> vertices=new List<string>();
        P first,last;
        public void Add(P a,P d,double bulge) {
            if((d-a).Norm<=Eps) return;
            if(vertices.Count==0) first=a;
            else if((last-a).Norm>Eps) throw new InvalidDataException("FONT");
            vertices.Add(a+" "+bulge.ToString("0.0##############"));
            last=d;
        }
        public void Write(TextWriter w) {
            if(vertices.Count==0) return;
            if(vertices.Count<2 || (last-first).Norm>Eps) throw new InvalidDataException("FONT");
            w.WriteLine("P {0}",vertices.Count);
            foreach(string vertex in vertices) w.WriteLine(vertex);
        }
    }
    static P Cubic(P a,P b,P c,P d,double t) {
        double s=1-t;
        return a*(s*s*s)+b*(3*t*s*s)+c*(3*t*t*s)+d*(t*t*t);
    }
    static P Unit(P v) { return v.Norm>Eps ? v*(1/v.Norm) : new P(); }
    // Minor arc from start to join with a prescribed tangent at start.
    struct HalfArc {
        P start,join,center,chord;
        double radius;
        public HalfArc(P a,P j,P tangent) {
            start=a; join=j; chord=j-a;
            double cross=tangent.Cross(chord);
            radius=Math.Abs(cross)<1e-10*chord.Norm ? 0 : chord.Dot(chord)/(2*cross);
            center=a+new P(-tangent.Y,tangent.X)*radius;
        }
        public double Error(P p) {
            double t=(p-start).Dot(chord)/chord.Dot(chord);
            if(t<=0) return (p-start).Norm;
            if(t>=1) return (p-join).Norm;
            return radius==0 ? Math.Abs((p-start).Cross(chord))/chord.Norm :
                   Math.Abs((p-center).Norm-Math.Abs(radius));
        }
        public void Append(Ring ring,bool reverse) {
            // tan(sweep/4) from signed sin(sweep/2). The second half was
            // fitted backwards, so reverse its traversal and its bulge.
            double s=radius==0 ? 0 : chord.Norm/(2*radius);
            double bulge=s/(1+Math.Sqrt(Math.Max(0,1-s*s)));
            if(reverse) ring.Add(join,start,-bulge);
            else ring.Add(start,join,bulge);
        }
    }
    // Equal tangent distances give two arcs with a common tangent at j. Carry
    // the shared derivative through subdivision, including at inflections.
    static void Fit(Ring ring,P a,P b,P c,P d,P u,P v,double tol,int level) {
        P z=d-a;
        double len=z.Norm;
        if(len>Eps && z.Dot(u)>0 && z.Dot(v)>0 && z.Dot(c-b)>=0) {
            double k=z.Dot(u+v),q=z.Dot(z);
            double h=q/(k+Math.Sqrt(k*k+q*(u-v).Dot(u-v)));
            P j=a+(z+(u-v)*h)*0.5;
            if((j-a).Dot(u)>Eps && (d-j).Dot(v)>Eps && (j-a).Dot(d-j)>0) {
                HalfArc left=new HalfArc(a,j,u),right=new HalfArc(d,j,v*(-1));
                bool ok=true;
                for(int i=1;i<32;i++) {
                    P p=Cubic(a,b,c,d,i/32.0);
                    if(Math.Min(left.Error(p),right.Error(p))>tol*0.8) {ok=false;break;}
                }
                if(ok) {left.Append(ring,false);right.Append(ring,true);return;}
            }
        }
        if(level>=22 || (len<Eps && (b-a).Norm<Eps && (c-a).Norm<Eps)) {ring.Add(a,d,0);return;}
        P ab=(a+b)*0.5,bc=(b+c)*0.5,cd=(c+d)*0.5;
        P l=(ab+bc)*0.5,r=(bc+cd)*0.5,m=(l+r)*0.5,t=Unit(r-l);
        Fit(ring,a,ab,l,m,u,t,tol,level+1);
        Fit(ring,m,r,cd,d,t,v,tol,level+1);
    }
    sealed class Span {
        public P A,B,C,D,U,V;
        public bool Straight;
        public Span(P a,P b,P c,P d,bool straight) {
            A=a;B=b;C=c;D=d;Straight=straight;
            U=Unit((b-a).Norm>Eps?b-a:(c-a).Norm>Eps?c-a:d-a);
            V=Unit((d-c).Norm>Eps?d-c:(d-b).Norm>Eps?d-b:d-a);
        }
    }
    static void Contour(TextWriter w,List<Span> spans,double tol) {
        for(int i=0;i<spans.Count;i++) {
            Span p=spans[i],n=spans[(i+1)%spans.Count];
            // Rounding of TrueType control points can split a smooth tangent.
            // Lock straight edges and leave designed corners untouched.
            if(p.V.Dot(n.U)>Math.Cos(3*Math.PI/180) && !(p.Straight && n.Straight))
                p.V=n.U=p.Straight?p.V:n.Straight?n.U:Unit(p.V+n.U);
        }
        var ring=new Ring();
        foreach(Span s in spans) {
            if(s.Straight) ring.Add(s.A,s.D,0);
            else Fit(ring,s.A,s.B,s.C,s.D,s.U,s.V,tol,0);
        }
        ring.Write(w);
        spans.Clear();
    }
    static void TraceGlyph(TextWriter w,GraphicsPath path,P origin,P x,P y,double tol) {
        if(path.PointCount==0) return;
        var pts=path.PathPoints.Select(p=>origin+x*p.X-y*p.Y).ToArray();
        var types=path.PathTypes;
        var spans=new List<Span>();
        P first=pts[0],prev=first;
        for(int i=0;i<pts.Length;i++) {
            switch(types[i]&7) {
                case 0: first=pts[i]; break;
                case 1: if((pts[i]-prev).Norm>Eps) spans.Add(new Span(prev,prev,pts[i],pts[i],true)); break;
                case 3: spans.Add(new Span(prev,pts[i],pts[i+1],pts[i+2],false)); i+=2; break;
                default: throw new InvalidDataException("FONT");
            }
            prev=pts[i];
            if((types[i]&128)!=0) {
                if((first-prev).Norm>Eps) spans.Add(new Span(prev,prev,first,first,true));
                Contour(w,spans,tol);
            }
        }
        if(spans.Count!=0) throw new InvalidDataException("FONT");
    }
    static void Outline(TextReader input,TextWriter output,double tol) {
        string line;
        output.WriteLine("OK 0");
        while((line=input.ReadLine())!=null) {
            if(!line.StartsWith("T ")) throw new InvalidDataException("INPUT");
            double[] run=Numbers(line.Substring(2));
            string family=input.ReadLine(),text=input.ReadLine();
            if(run.Length<6 || run[2]<=0 || run[3]<=0 || (run.Length!=6 && run.Length!=6+text.Length))
                throw new InvalidDataException("INPUT");
            FontStyle style=(FontStyle)(int)run[5];
            using(var path=new GraphicsPath())
            using(var font=new FontFamily(family))
            using(var fmt=(StringFormat)StringFormat.GenericTypographic.Clone()) {
                // CAD height is the capital height, not the ink box of the run.
                int em=font.GetEmHeight(style);
                var baseline=new PointF(0,-font.GetCellAscent(style));
                path.AddString("H",font,(int)style,em,baseline,fmt);
                double cap=-path.GetBounds().Top;
                if(cap<=0) throw new InvalidDataException("FONT");
                double scale=run[2]/cap;
                P origin=new P(run[0],run[1]),dir=new P(Math.Cos(run[4]),Math.Sin(run[4]));
                P x=dir*(scale*run[3]),y=new P(-dir.Y,dir.X)*scale;
                bool positioned=run.Length>6;
                for(int i=0;i<(positioned?text.Length:1);i++) {
                    string glyph=positioned?text.Substring(i,1):text;
                    if(String.IsNullOrWhiteSpace(glyph)) continue;
                    path.Reset();
                    path.AddString(glyph,font,(int)style,em,baseline,fmt);
                    TraceGlyph(output,path,positioned?origin+dir*run[6+i]:origin,x,y,tol);
                }
            }
        }
    }
    [STAThread]
    static int Main(string[] args) {
        Thread.CurrentThread.CurrentCulture=CultureInfo.InvariantCulture;
        if(args.Length!=1) return 2;
        if(args[0]=="--install-hinges") return Hinges.Install();
        string result;
        try {
            using(var input=new StreamReader(args[0],Encoding.GetEncoding(936),true))
            using(var output=new StringWriter()) {
                string mode=input.ReadLine();
                double tol=double.Parse(input.ReadLine());
                if(mode=="TC") Fill(input,output,tol);
                else if(mode=="MK") BrowViews(input,output,tol);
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

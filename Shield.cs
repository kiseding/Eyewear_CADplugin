using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

static partial class Geometry {
    // The same surface of revolution as ct:yt-section. Coordinates are relative
    // to its front pole. The solid is always cut with the UNTILTED XY outline.
    sealed class Shield {
        readonly double rx,ry,s,c;
        readonly string kind;
        public Shield(string type,double horizontal,double vertical,double degrees) {
            if(horizontal<=0 || vertical<0 || Math.Abs(degrees)>30 ||
               (type!="A" && type!="B" && type!="C")) throw new InvalidDataException("INPUT");
            kind=type; rx=horizontal; ry=vertical;
            s=Math.Sin(degrees*Math.PI/180); c=Math.Cos(degrees*Math.PI/180);
        }
        double Section(double y) {
            if(ry==0) return rx;
            if(Math.Abs(y)>=ry) throw new InvalidDataException("SHIELD");
            return rx-ry+Math.Sqrt(ry*ry-y*y);
        }
        double FrontY(double x,double y) {
            double h=Section(y);
            if(h<=Math.Abs(x)) throw new InvalidDataException("SHIELD");
            double z=Math.Sqrt(h*h-x*x);
            if(ry>0 && c+s*h*y/(z*Math.Sqrt(ry*ry-y*y))<=1e-7)
                throw new InvalidDataException("FOLD");
            return c*y+s*(rx-z);
        }
        // On each fixed-X meridian, bracket just the visible (increasing) branch.
        double Inverse(double x,double v) {
            if(Math.Abs(x)>=rx) throw new InvalidDataException("SHIELD");
            if(ry==0) return (v-s*(rx-Math.Sqrt(rx*rx-x*x)))/c;
            if(s==0) { FrontY(x,v); return v; }
            double k=Math.Max(0,Math.Abs(x)-rx+ry);
            double limit=Math.Sqrt(ry*ry-k*k)*(1-1e-11);
            double low=-limit,high=limit;
            // The front-facing interval ends when the projected tangent turns.
            double a=0,b=limit;
            for(int i=0;i<44;i++) {
                double t=(a+b)/2,h=Section(t);
                double slope=c*Math.Sqrt(Math.Max(0,h*h-x*x))*Math.Sqrt(ry*ry-t*t)-Math.Abs(s)*h*t;
                if(slope>0) a=t; else b=t;
            }
            if(s>0) low=-a; else high=a;
            for(int i=0;i<48;i++) {
                double m=(low+high)/2,h=Section(m);
                double val=c*m+s*(rx-Math.Sqrt(Math.Max(0,h*h-x*x)));
                if(val<v) low=m; else high=m;
            }
            double result=(low+high)/2;
            if(Math.Abs(FrontY(x,result)-v)>1e-6) throw new InvalidDataException("FOLD");
            return result;
        }
        P Model(P p) {
            if(kind=="A") return new P(p.X,Inverse(p.X,p.Y));
            if(kind=="B") return p;
            // Flat coordinates measure arc lengths along the two central sections.
            if(Math.Abs(p.X)>=rx*Math.PI/2 || (ry>0 && Math.Abs(p.Y)>=ry*Math.PI/2))
                throw new InvalidDataException("SHIELD");
            double y=ry==0?p.Y:ry*Math.Sin(p.Y/ry);
            return new P(Section(y)*Math.Sin(p.X/rx),y);
        }
        P Front(P model) { return new P(model.X,FrontY(model.X,model.Y)); }
        void Sample(P a,P b,P u,P v,List<P> model,List<P> front,int depth) {
            P mid=(a+b)*0.5,w=Model(mid);
            P fa=Front(u),fb=Front(v),fm=Front(w);
            if((w-(u+v)*0.5).Norm>0.002 || (fm-(fa+fb)*0.5).Norm>0.002 ||
               (kind=="C" && (a-b).Norm>3)) {
                if(depth>=18) throw new InvalidDataException("FOLD");
                Sample(a,mid,u,w,model,front,depth+1);
                Sample(mid,b,w,v,model,front,depth+1);
            } else { model.Add(u); front.Add(fa); }
        }
        public void Convert(List<P> ring,TextWriter output) {
            P origin=BoxCenter(ring);
            var model=new List<P>(); var front=new List<P>();
            // For tilted input the visible box center is generally not the pole.
            // Move the pole until the recovered, untilted Y extrema are centered.
            for(int pass=0;pass<24;pass++) {
                model.Clear(); front.Clear();
                P a=ring[0]-origin,u=Model(a);
                for(int i=1;i<=ring.Count;i++) {
                    P b=ring[i%ring.Count]-origin,v=Model(b);
                    Sample(a,b,u,v,model,front,0);
                    a=b; u=v;
                }
                double delta=BoxCenter(model).Y;
                if(kind!="A" || Math.Abs(delta)<1e-6) break;
                if(pass==23) throw new InvalidDataException("CENTER_YT");
                origin.Y+=delta*c;
            }
            foreach(var path in new[]{model,front}) {
                Validate(new List<List<P>>{path});
                if(Math.Abs(Area(path))<1e-8) throw new InvalidDataException("FOLD");
            }
            double hw=model.Max(p=>Math.Abs(p.X)),hh=model.Max(p=>Math.Abs(p.Y));
            double padX=Math.Max(hw,ring.Max(p=>Math.Abs(p.X-origin.X)));
            double padY=Math.Max(front.Max(p=>Math.Abs(p.Y)),ring.Max(p=>Math.Abs(p.Y-origin.Y)));
            output.WriteLine("OK 0");
            output.WriteLine("{0} {1} {2} {3}",model.Count,origin,new P(hw,hh),new P(padX,padY));
            for(int i=0;i<model.Count;i++) output.WriteLine("{0} {1}",model[i]+origin,front[i]+origin);
        }
    }
    static void ShieldViews(TextReader input,TextWriter output,double rx) {
        string kind=input.ReadLine();
        double[] args=Numbers(input.ReadLine());
        int bridges;
        var loops=ReadLoops(input,0,out bridges);
        if(loops.Count!=1) throw new InvalidDataException("MULTI");
        if(kind=="CHECK") {
            var ring=loops[0];
            if(Math.Abs(Area(ring))<1e-8) Fail("SHORT",ring[0]);
            output.WriteLine("OK 0");
            output.WriteLine(new P(ring.Max(p=>p.X)-ring.Min(p=>p.X),ring.Max(p=>p.Y)-ring.Min(p=>p.Y)));
            return;
        }
        new Shield(kind,rx,args[0],args[1]).Convert(loops[0],output);
    }
}

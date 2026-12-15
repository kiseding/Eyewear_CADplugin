using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;
using System.Diagnostics;
[assembly: AssemblyTitle("Eyewear CAD 安装程序")]
[assembly: AssemblyProduct("Eyewear CAD")]
[assembly: AssemblyVersion("0.1.0.0")]
[assembly: AssemblyInformationalVersion("0.1")]

public static class Package {
    static byte[] Data(string name) {
        using (Stream input = typeof(Package).Assembly.GetManifestResourceStream(name))
        using (MemoryStream output = new MemoryStream()) {
            if (input == null) throw new IOException("缺少组件：" + name);
            input.CopyTo(output);
            if (name == "guide") return Encoding.Unicode.GetPreambleWithText(Encoding.UTF8.GetString(output.ToArray()).Replace("\r\n", "\n").Replace("\n", "\r\n"));
            return output.ToArray();
        }
    }
    static byte[] GetPreambleWithText(this Encoding enc, string text) {
        byte[] pre = enc.GetPreamble(), body = enc.GetBytes(text), result = new byte[pre.Length+body.Length];
        pre.CopyTo(result,0); body.CopyTo(result,pre.Length); return result;
    }
    public static string Common(string root) {return Path.Combine(root,"Eyewear");}
    public static string Bundle(string root) {return Path.Combine(root,@"Autodesk\ApplicationPlugins\Eyewear.bundle");}
    public static bool Owned(string dir) {
        string file=Path.Combine(dir,"Eyewear.install");
        return File.Exists(file) && File.ReadAllText(file)=="Eyewear 3.0 / 1C8777B2-2846-4782-B1A6-7E0B9F2C3D33";
    }
    static void Empty(string dir) {
        if (Directory.Exists(dir) && Directory.GetFileSystemEntries(dir).Length==0) Directory.Delete(dir);
    }
    public static void Apply(string root, bool auto, bool remove) {
        string home=Common(root), bundle=Bundle(root);
        var files=new Dictionary<string,byte[]>();
        files.Add(Path.Combine(home,"Eyewear.lsp"),Data("tools"));
        files.Add(Path.Combine(home,"Eyewear.Geometry.exe"),Data("geometry"));
        files.Add(Path.Combine(home,"使用说明.txt"),Data("guide"));
        string[] platforms={"AC","ZW","GC","CAD"};
        foreach(string platform in platforms) files.Add(Path.Combine(home,platform,"Eyewear.mnu"),Data("menu"));
        files.Add(Path.Combine(home,@"AC\Native.cuix"),Data("native"));
        files.Add(Path.Combine(bundle,@"Contents\Eyewear.lsp"),Data("tools"));
        files.Add(Path.Combine(bundle,"PackageContents.xml"),Data("package"));
        foreach(string dir in new[]{home,bundle}) {
            if (dir==bundle && !auto && !Owned(dir)) continue;
            if (Directory.Exists(dir) && !Owned(dir) && !remove && Directory.GetFileSystemEntries(dir).Length>0)
                throw new IOException("目录中已有其他文件，请先核对：\n"+dir);
            files.Add(Path.Combine(dir,"Eyewear.install"),Encoding.ASCII.GetBytes("Eyewear 3.0 / 1C8777B2-2846-4782-B1A6-7E0B9F2C3D33"));
        }
        bool ownHome=Owned(home),ownBundle=Owned(bundle);
        var undo=new Dictionary<string,byte[]>();
        try {
            foreach(var f in files) {
                bool isBundle=f.Key.StartsWith(bundle+"\\",StringComparison.OrdinalIgnoreCase);
                bool erase=remove || (isBundle && !auto);
                if (erase && !(isBundle?ownBundle:ownHome)) continue;
                if (erase && !File.Exists(f.Key)) continue;
                undo.Add(f.Key,File.Exists(f.Key)?File.ReadAllBytes(f.Key):null);
                if (erase) File.Delete(f.Key);
                else {
                    Directory.CreateDirectory(Path.GetDirectoryName(f.Key));
                    File.WriteAllBytes(f.Key,f.Value);
                }
            }
        } catch {
            foreach(var f in undo) try { if(f.Value==null) File.Delete(f.Key); else File.WriteAllBytes(f.Key,f.Value); } catch(IOException) { }
            throw;
        }
        if (remove && ownHome) {
            foreach(string platform in platforms) Empty(Path.Combine(home,platform));
            Empty(home);
        }
        if (ownBundle && (!auto || remove)) {Empty(Path.Combine(bundle,"Contents")); Empty(bundle);}
    }
}

class Setup:Form {
    readonly string root=Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
    CheckBox auto=new CheckBox();
    Label status=new Label();
    Button uninstall,open;
    Color ink=Color.FromArgb(23,47,67), teal=Color.FromArgb(0,113,110);
    Label TextAt(string text,int x,int y,int w,int h,float size,bool bold) {
        var l=new Label {Text=text,Location=new Point(x,y),Size=new Size(w,h),ForeColor=ink,
            Font=new Font("Microsoft YaHei UI",size,bold?FontStyle.Bold:FontStyle.Regular)};
        Controls.Add(l);return l;
    }
    Button ActionAt(string name,int x,int w,EventHandler handler) {
        var b=new Button {Text=name,Location=new Point(x,367),Size=new Size(w,42),FlatStyle=FlatStyle.Flat,ForeColor=ink,BackColor=Color.White};
        b.FlatAppearance.BorderColor=Color.LightGray;b.Click+=handler; Controls.Add(b);return b;
    }
    Setup() {
        AutoScaleDimensions=new SizeF(96,96); AutoScaleMode=AutoScaleMode.Dpi;
        Text="Eyewear 0.1  ·  CAD 插件安装"; Font=new Font("Microsoft YaHei UI",10); BackColor=Color.White;
        Icon=System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        Controls.Add(new PictureBox { Location=new Point(30,19), Size=new Size(42,42), Image=Icon.ToBitmap(), SizeMode=PictureBoxSizeMode.Zoom });
        ClientSize=new Size(598,437); MaximizeBox=false; StartPosition=FormStartPosition.CenterScreen;
        FormBorderStyle=FormBorderStyle.FixedDialog;
        TextAt("Eyewear",82,14,170,50,24,true).ForeColor=teal;
        TextAt("0.1   /   眼镜设计工具",270,32,290,30,11,false);
        TextAt("镜片标注与镜像  ·  三视图  ·  智能填充  ·  文字转线  ·  样条转圆弧  ·  锤纹",30,72,550,32,10,false);
        TextAt("安装至当前用户  ·  请先关闭 CAD",30,115,540,28,11,true);
        var path=new TextBox {Text=Package.Common(root),ReadOnly=true,Location=new Point(31,147),Width=535}; Controls.Add(path);
        auto.Text="同时为 AutoCAD 2012 及以上完整版安装自动加载组件";
        auto.SetBounds(30,185,544,32); auto.ForeColor=ink; Controls.Add(auto);
        auto.Checked=!Package.Owned(Package.Common(root)) || Package.Owned(Package.Bundle(root));
        TextAt("中望、浩辰和旧版 AutoCAD：安装后打开插件目录，在 CAD 中用 APPLOAD 加载 Eyewear.lsp，并添加至启动组。",30,228,535,58,10,false);
        status=TextAt("",30,293,540,65,10,true);status.ForeColor=teal;
        uninstall=ActionAt("卸载",30,90,delegate { Run(true); });
        open=ActionAt("打开插件目录",133,154,delegate { Process.Start("explorer.exe","\""+Package.Common(root)+"\""); });
        var install=ActionAt("安装 / 修复",398,169,delegate { Run(false); });
        install.BackColor=teal;install.ForeColor=Color.White;install.FlatAppearance.BorderSize=0;
        UpdateState(); status.Text=uninstall.Enabled?"已安装。可重新安装以修复组件。":"尚未安装。请点击右下方的「安装 / 修复」，完成后重启 CAD。";
    }
    void UpdateState(){open.Enabled=Package.Owned(Package.Common(root)); uninstall.Enabled=open.Enabled || Package.Owned(Package.Bundle(root));}
    void Run(bool remove) {
        if(remove && MessageBox.Show("请先从 CAD 启动组移除手动添加的 Eyewear.lsp，使用 MENUUNLOAD 卸载 EYEWEAR 菜单并关闭 CAD。\n\n确定卸载当前用户的插件文件？","Eyewear",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) return;
        try {
            Package.Apply(root,auto.Checked,remove);UpdateState();
            status.Text=remove?"卸载完成。":"安装完成。请重启 CAD。若未显示菜单，请按上方说明加载，再输入 EWMENU。";
        } catch(Exception e) { MessageBox.Show(e.Message,"安装未完成",MessageBoxButtons.OK,MessageBoxIcon.Error); }
    }
    [STAThread] static void Main(){Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);Application.Run(new Setup());}
}

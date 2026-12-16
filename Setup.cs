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
    const string CraftFile="Eyewear-CADCraft.lsp";
    static readonly Encoding Utf8=new UTF8Encoding(false,true);
    public static string CraftDir(string root) {return Path.Combine(root,@"CADCraft\support");}
    static void ReplaceFile(string path,byte[] data) {
        if(data==null) {File.Delete(path);return;}
        string tmp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try {
            File.WriteAllBytes(tmp,data);
            if(File.Exists(path)) File.Replace(tmp,path,null); else File.Move(tmp,path);
        } finally {if(File.Exists(tmp)) File.Delete(tmp);}
    }
    public static void CadCraft(string root,bool remove) {
        string dir=CraftDir(root), script=Path.Combine(dir,CraftFile), startup=Path.Combine(dir,"acaddoc.lsp");
        byte[] before=File.Exists(script)?File.ReadAllBytes(script):null, next=Data("cadcraft");
        string text=File.Exists(startup)?Utf8.GetString(File.ReadAllBytes(startup)):"";
        if(text.IndexOf('\0')>=0) throw new IOException("请先将启动文件转为 UTF-8："+startup);
        string load="(load \""+Path.GetFullPath(script).Replace('\\','/')+"\") ; Eyewear-CADCraft 1C8777B2";
        var hook=new System.Text.RegularExpressions.Regex(@"(?:\r?\n|\A)"+System.Text.RegularExpressions.Regex.Escape(load)+@"(?:\r?\n\z|(?=\r?\n|\z))");
        bool installed=hook.IsMatch(text);
        if(!installed && remove) return;
        if(!installed && text.IndexOf(CraftFile,StringComparison.OrdinalIgnoreCase)>=0)
            throw new IOException("启动文件已有手动加载项，请先核对："+startup);
        if(before!=null && !System.Linq.Enumerable.SequenceEqual(before,next)) {
            if(!installed || !Utf8.GetString(before).StartsWith(";;; Eyewear-CADCraft managed 1C8777B2",StringComparison.Ordinal))
                throw new IOException("发现同名文件，请先备份并移走："+script);
        }
        string updated=remove?hook.Replace(text,"",1):(installed?text:text+"\r\n"+load+"\r\n");
        if(!remove) Directory.CreateDirectory(dir);
        ReplaceFile(script,remove?null:next);
        try {
            if(updated!=text) ReplaceFile(startup,updated.Length==0?null:Utf8.GetBytes(updated));
        } catch {ReplaceFile(script,before);throw;}
    }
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
        // A normal upgrade must not discard the user's offline catalog.
        string catalog=Path.Combine(home,"Eyewear-Hinges.lsp");
        bool managed=File.Exists(catalog) && File.ReadAllText(catalog).StartsWith(";; Nishimura Co., Ltd. | https://www.nsmr.jp/caddata_hinges",StringComparison.Ordinal);
        if(remove && managed) files.Add(catalog,null);
        if(!remove && (!File.Exists(catalog) || managed) && typeof(Package).Assembly.GetManifestResourceInfo("hinges")!=null)
            files.Add(catalog,Data("hinges"));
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
        ClientSize=new Size(598,559); MaximizeBox=false; StartPosition=FormStartPosition.CenterScreen;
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
        TextAt("CADCraft 0.21.0  ·  单独安装  ·  自动加载 EW 菜单（JP / BB / LK）",30,433,540,32,10,true);
        ActionAt("卸载 CADCraft 外挂",30,196,delegate { RunCraft(true); }).Top=482;
        ActionAt("安装 / 修复 CADCraft 外挂",300,267,delegate { RunCraft(false); }).Top=482;
        UpdateState(); status.Text=(uninstall.Enabled?"常规 CAD 插件已安装。":"常规 CAD 插件尚未安装。")+"\nCADCraft："+(File.Exists(Path.Combine(Package.CraftDir(root),"Eyewear-CADCraft.lsp"))?"已检测到外挂。":"请使用下方单独安装按钮。");
    }
    void UpdateState(){open.Enabled=Package.Owned(Package.Common(root)); uninstall.Enabled=open.Enabled || Package.Owned(Package.Bundle(root));}
    void RunCraft(bool remove) {
        if(remove && MessageBox.Show("确定仅卸载 CADCraft 的 Eyewear 外挂？","Eyewear",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) return;
        try {
            Package.CadCraft(root,remove);
            status.Text=remove?"CADCraft 外挂已卸载，重启 CADCraft 后生效。":"CADCraft 外挂已安装。新建图纸，输入 EW 回车后按 ↓，或直接输入 JP、BB、LK。";
        } catch(Exception e) {MessageBox.Show(e.Message,"CADCraft 外挂操作未完成",MessageBoxButtons.OK,MessageBoxIcon.Error);}
    }
    void Run(bool remove) {
        if(remove && MessageBox.Show("请先从 CAD 启动组移除手动添加的 Eyewear.lsp，使用 MENUUNLOAD 卸载 EYEWEAR 菜单并关闭 CAD。\n\n确定卸载当前用户的插件文件？","Eyewear",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) return;
        try {
            Package.Apply(root,auto.Checked,remove);UpdateState();
            status.Text=remove?"卸载完成。":"安装完成。请重启 CAD。若未显示菜单，请按上方说明加载，再输入 EWMENU。";
        } catch(Exception e) { MessageBox.Show(e.Message,"安装未完成",MessageBoxButtons.OK,MessageBoxIcon.Error); }
    }
    [STAThread] static void Main(){Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);Application.Run(new Setup());}
}

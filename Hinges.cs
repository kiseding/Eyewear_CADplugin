using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Forms;

// Only the manifest ships with public builds. Parse the manufacturer's DXF
// after matching the complete file against its pinned SHA-256 digest.
public static class Hinges {
    const string Source="https://www.nsmr.jp/caddata_files/hinges/dxf/";
    const string Header=";; Nishimura Co., Ltd. | https://www.nsmr.jp/caddata_hinges";
    static string Radians(string s) {
        return (double.Parse(s,CultureInfo.InvariantCulture)*Math.PI/180).ToString("0.0####################",CultureInfo.InvariantCulture);
    }
    sealed class Entity : Dictionary<string,string> {
        public readonly List<string> Vertices=new List<string>();
        public string Export() {
            string data="(10 "+this["10"]+" "+this["20"]+" 0.0)";
            switch(this["0"]) {
                case "LINE": data+=" (11 "+this["11"]+" "+this["21"]+" 0.0)"; break;
                case "ARC": data+=" (40 . "+this["40"]+") (50 . "+Radians(this["50"])+") (51 . "+Radians(this["51"])+")"; break;
                case "LWPOLYLINE": data="(100 . \"AcDbPolyline\") (90 . "+this["90"]+") (70 . "+this["70"]+") "+string.Join(" ",Vertices); break;
                default: throw new InvalidDataException("Unsupported DXF entity");
            }
            return "((0 . \""+this["0"]+"\") (100 . \"AcDbEntity\") (8 . \"0\") "+data+")";
        }
    }
    static Dictionary<string,Entity> ReadEntities(byte[] bytes) {
        var all=new Dictionary<string,Entity>();
        Entity e=null;
        bool inside=false;
        using(var input=new StringReader(Encoding.GetEncoding(932).GetString(bytes))) {
            string code;
            while((code=input.ReadLine())!=null) {
                code=code.Trim(); string value=input.ReadLine().Trim();
                if(!inside) {inside=code=="2" && value=="ENTITIES";continue;}
                if(code=="0") {
                    if(value=="ENDSEC") break;
                    e=new Entity();
                }
                e[code]=value;
                if(code=="5") all.Add(value,e);
                if(e["0"]=="LWPOLYLINE") {
                    if(code=="20") e.Vertices.Add("(10 "+e["10"]+" "+value+")");
                    if(code=="42") e.Vertices.Add("(42 . "+value+")");
                }
            }
        }
        return all;
    }
    static byte[] Fetch(string model) {
        var request=(HttpWebRequest)WebRequest.Create(Source+model+".dxf");
        request.Timeout=15000;request.ReadWriteTimeout=15000;
        request.UserAgent="Eyewear/0.1";
        using(var response=request.GetResponse())
        using(var stream=response.GetResponseStream())
        using(var output=new MemoryStream()) {
            byte[] buf=new byte[8192];int n;
            while((n=stream.Read(buf,0,buf.Length))>0) {
                if(output.Length+n>1024*1024) throw new InvalidDataException(model+" DXF 文件异常");
                output.Write(buf,0,n);
            }
            return output.ToArray();
        }
    }
    public static string Import(string[] manifest,string cache,bool download,Action<string> progress) {
        if(string.IsNullOrEmpty(cache)) cache=null;
        if(download) ServicePointManager.SecurityProtocol|=(SecurityProtocolType)3072;
        var parts=new List<string>();
        foreach(string row in manifest) {
            if(row.Length==0 || row.StartsWith("Model,")) continue;
            string[] fields=row.Split(',');string model=fields[0];
            if(progress!=null) progress(model);
            string path=cache==null?null:Path.Combine(cache,model+".dxf");
            bool fetch=download && !File.Exists(path);
            byte[] bytes=fetch?Fetch(model):File.ReadAllBytes(path);
            using(var sha=SHA256.Create()) {
                if(BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-","")!=fields[3])
                    throw new InvalidDataException(model+" 原图校验失败，请核对原厂版本。");
            }
            if(fetch && cache!=null) File.WriteAllBytes(path,bytes);
            var entities=ReadEntities(bytes);var dim=entities[fields[1]];
            if(dim["0"]!="DIMENSION") throw new InvalidDataException(model+" 缺少圆头中心");
            var lines=new List<string>();
            foreach(string handle in fields[2].Split(' ')) lines.Add(entities[handle].Export());
            parts.Add("(\""+model+"\" ("+dim["14"]+" "+dim["24"]+" 0.0)\n"+string.Join("\n",lines)+")");
        }
        if(parts.Count!=16) throw new InvalidDataException("铰链清单不完整");
        return Header+"\n(setq *lk:parts* '(\n"+string.Join("\n",parts)+"\n))";
    }
    public static int Install() {
        string file=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Eyewear-Hinges.lsp");
        string tmp=file+"."+Guid.NewGuid().ToString("N")+".tmp";
        const string title="Eyewear  |  铰链库";
        if(MessageBox.Show("此电脑尚未加载铰链库。\n\n从西村金属官网下载 16 份原厂 DXF（约 1.2 MB）并导入？\n导入一次后即可离线使用。",title,MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) return 1;
        try {
            if(File.Exists(file) && !File.ReadAllText(file).StartsWith(Header,StringComparison.Ordinal))
                throw new IOException("请先备份并移走同名文件："+file);
            string[] rows;
            using(var reader=new StreamReader(typeof(Hinges).Assembly.GetManifestResourceStream("models")))
                rows=reader.ReadToEnd().Replace("\r","").Split('\n');
            using(var form=new Form {Text=title,Width=400,Height=120,StartPosition=FormStartPosition.CenterScreen,
                    FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=false}) {
                var label=new Label {Left=20,Top=12,Width=350};
                var bar=new ProgressBar {Left=20,Top=38,Width=345,Maximum=16};
                form.Controls.Add(label);form.Controls.Add(bar);
                var worker=new System.ComponentModel.BackgroundWorker {WorkerReportsProgress=true};
                Exception failure=null;string data=null;
                worker.DoWork+=delegate(object sender,System.ComponentModel.DoWorkEventArgs e) {
                    int i=0;
                    e.Result=Import(rows,null,true,delegate(string model){worker.ReportProgress(i++,model);});
                };
                worker.ProgressChanged+=delegate(object sender,System.ComponentModel.ProgressChangedEventArgs e) {
                    if(form.IsDisposed) return;
                    bar.Value=e.ProgressPercentage;
                    label.Text=string.Format("正在下载并校验  {0}/16    {1}",bar.Value+1,e.UserState);
                };
                worker.RunWorkerCompleted+=delegate(object sender,System.ComponentModel.RunWorkerCompletedEventArgs e) {
                    if(form.IsDisposed) return;
                    failure=e.Error;if(failure==null) data=(string)e.Result;
                    form.Close();
                };
                form.Shown+=delegate {worker.RunWorkerAsync();};
                form.ShowDialog();
                if(failure!=null) throw failure;
                if(data==null) return 1;
                File.WriteAllText(tmp,data,Encoding.ASCII);
            }
            if(File.Exists(file)) File.Replace(tmp,file,null);else File.Move(tmp,file);
            return 0;
        } catch(Exception ex) {
            MessageBox.Show("导入失败："+ex.Message+"\n可改用带库安装包修复，或用 APPLOAD 加载离线图库。",title,MessageBoxButtons.OK,MessageBoxIcon.Warning);
            return 2;
        } finally {if(File.Exists(tmp)) File.Delete(tmp);}
    }
}

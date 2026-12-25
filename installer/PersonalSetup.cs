using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using System.Web.Script.Serialization;

// The API token is used only for provisioning and is never saved.
class PersonalSetup {
  static JavaScriptSerializer Json() { return new JavaScriptSerializer { MaxJsonLength=8*1024*1024 }; }
  static Dictionary<string,object> Obj(object o) { return o as Dictionary<string,object> ?? new Dictionary<string,object>(); }
  static string Field(object o,string name) { object v; return Obj(o).TryGetValue(name,out v) ? Convert.ToString(v) : null; }
  static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-","").ToLowerInvariant(); }
  static string RandomHex(int length) {
    byte[] b=new byte[length]; using(var rng=RandomNumberGenerator.Create()) rng.GetBytes(b);
    return Hex(b);
  }
  static string Hash(string value) {
    using(var sha=SHA256.Create()) return Hex(sha.ComputeHash(Encoding.UTF8.GetBytes(value)));
  }
  static object Api(HttpClient client,string method,string path,object body) {
    using(var request=new HttpRequestMessage(new HttpMethod(method), "https://api.cloudflare.com/client/v4/"+path)) {
      if(body is HttpContent) request.Content=(HttpContent)body;
      else if(body!=null) request.Content=new StringContent(Json().Serialize(body),Encoding.UTF8,"application/json");
      using(var response=client.SendAsync(request).GetAwaiter().GetResult()) {
        string raw=response.Content.ReadAsStringAsync().GetAwaiter().GetResult();
        Dictionary<string,object> envelope;
        try { envelope=Obj(Json().DeserializeObject(raw)); } catch { throw new IOException("Cloudflare returned an invalid response."); }
        object success;
        if(!response.IsSuccessStatusCode || !envelope.TryGetValue("success",out success) || !Object.Equals(success,true))
          throw new IOException("Cloudflare API failed at "+method+" "+path+" (HTTP "+(int)response.StatusCode+"). Check permissions.");
        object result; return envelope.TryGetValue("result",out result) ? result : null;
      }
    }
  }
  static string WorkerSource(string keyHash) {
    using(var stream=System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("personal-worker")) {
      if(stream==null) throw new IOException("Missing worker template");
      using(var reader=new StreamReader(stream,Encoding.UTF8))
        return reader.ReadToEnd().Replace("__KEY_HASH__",Json().Serialize(keyHash));
    }
  }
  public static Credentials Provision(string account,string apiToken,string domain,string zone) {
    return ProvisionWithHandler(account,apiToken,domain,zone,null);
  }
  internal static Credentials ProvisionWithHandler(string account,string apiToken,string domain,string zone,HttpMessageHandler handler) {
    if(!Regex.IsMatch(account ?? "","^[a-fA-F0-9]{32}$") || String.IsNullOrWhiteSpace(apiToken))
      throw new ArgumentException("נדרש Account ID תקין ואסימון API.");
    if(!String.IsNullOrEmpty(domain) && (!Regex.IsMatch(domain,@"^(?=.{1,253}$)[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$") ||
        !domain.Contains(".") || domain.Contains("..") || !Regex.IsMatch(zone ?? "","^[a-fA-F0-9]{32}$")))
      throw new ArgumentException("נדרשים שם מארח תקין ו־Zone ID עבור דומיין אישי.");
    ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
    string name="otzaria-mcp-"+RandomHex(8), tunnelId=null, serviceId=null;
    string key=RandomHex(32), prefix="accounts/"+account+"/";
    using(var client=handler==null ? new HttpClient() : new HttpClient(handler)) {
      client.Timeout=TimeSpan.FromSeconds(60);
      client.DefaultRequestHeaders.Authorization=new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer",apiToken);
      // Check the account's workers.dev subdomain before creating resources.
      string sub=Field(Api(client,"GET",prefix+"workers/subdomain",null),"subdomain");
      if(String.IsNullOrEmpty(sub) || !Regex.IsMatch(sub,"^[a-z0-9-]+$"))
        throw new IOException("יש להגדיר Workers subdomain בחשבון Cloudflare תחילה.");
      try {
        var tunnel=Api(client,"POST",prefix+"cfd_tunnel",new {name=name,config_src="cloudflare"});
        tunnelId=Field(tunnel,"id");
        if(String.IsNullOrEmpty(tunnelId)) throw new IOException("Missing tunnel ID");
        string tunnelToken=Convert.ToString(Api(client,"GET",prefix+"cfd_tunnel/"+tunnelId+"/token",null));
        if(String.IsNullOrEmpty(tunnelToken)) throw new IOException("Missing tunnel token");
        var service=Api(client,"POST",prefix+"connectivity/directory/services",new {
          name=name,type="http",host=new {hostname="localhost",resolver_network=new {tunnel_id=tunnelId}},http_port=8787
        });
        serviceId=Field(service,"service_id") ?? Field(service,"id");
        if(String.IsNullOrEmpty(serviceId)) throw new IOException("Missing VPC service ID");
        using(var form=new MultipartFormDataContent()) {
          var metadata=new {main_module="main.js",compatibility_date="2025-03-26",observability=new {enabled=false},
            bindings=new object[]{new {type="vpc_service",name="ORIGIN",service_id=serviceId}}};
          form.Add(new StringContent(Json().Serialize(metadata),Encoding.UTF8,"application/json"),"metadata");
          form.Add(new StringContent(WorkerSource(Hash(key)),Encoding.UTF8,"application/javascript+module"),"main.js","main.js");
          Api(client,"PUT",prefix+"workers/scripts/"+name,form);
        }
        Api(client,"POST",prefix+"workers/scripts/"+name+"/subdomain",new {enabled=true,previews_enabled=false});
        string url="https://"+name+"."+sub+".workers.dev";
        if(!String.IsNullOrEmpty(domain)) {
          Api(client,"PUT",prefix+"workers/domains",new {hostname=domain,zone_id=zone,service=name,environment="production"});
          url="https://"+domain;
        }
        return new Credentials {mcp=key,tunnel=tunnelToken,url=url,mode="personal",worker=name,tunnelId=tunnelId,serviceId=serviceId};
      } catch(Exception e) {
        throw new IOException(e.Message+"\nייתכן שנוצרו משאבים בחשבון. שם Worker ומנהרה: "+name+
          "\nTunnel ID: "+(tunnelId ?? "unknown")+"\nVPC ID: "+(serviceId ?? "unknown")+
          "\nבדקו בלוח Cloudflare לפני ניסיון חוזר.");
      }
    }
  }
  public static Credentials Show(IWin32Window owner,string guidePath) {
    using(var form=new Form()) {
      form.Text="Cloudflare אישי"; form.ClientSize=new System.Drawing.Size(570,350);
      form.StartPosition=FormStartPosition.CenterParent; form.RightToLeft=RightToLeft.Yes; form.RightToLeftLayout=true;
      var labels=new string[]{"Account ID","API Token","שם מארח אישי (אופציונלי)","Zone ID (רק עם דומיין)"};
      var fields=new TextBox[4];
      for(int i=0;i<4;i++) {
        var label=new Label {Text=labels[i],Left=20,Top=15+i*56,Width=520,Height=22};
        fields[i]=new TextBox {Left=20,Top=37+i*56,Width=520,UseSystemPasswordChar=i==1,RightToLeft=RightToLeft.No};
        form.Controls.Add(label); form.Controls.Add(fields[i]);
      }
      var info=new Label {Text="הפעולה תיצור מנהרה, שירות VPC ו־Worker בחשבון שהזנתם.",Left=20,Top=244,Width=520,Height=25};
      var go=new Button {Text="צור חיבור בחשבון שלי",Left=280,Top=280,Width=260,Height=34};
      var cancel=new Button {Text="ביטול",Left=20,Top=280,Width=120,Height=34};
      var guide=new Button {Text="מדריך",Left=150,Top=280,Width=110,Height=34};
      form.Controls.Add(info); form.Controls.Add(go); form.Controls.Add(cancel);
      form.Controls.Add(guide);
      guide.Click+=delegate {
        try { Process.Start(new ProcessStartInfo(guidePath) {UseShellExecute=true}); }
        catch { MessageBox.Show(form,"לא ניתן לפתוח את המדריך."); }
      };
      Credentials result=null; bool busy=false;
      form.FormClosing+=delegate(object sender,FormClosingEventArgs e) { if(busy) e.Cancel=true; };
      cancel.Click+=delegate { form.Close(); };
      go.Click+=delegate {
        string account=fields[0].Text.Trim(), token=fields[1].Text.Trim();
        string domain=fields[2].Text.Trim().ToLowerInvariant(), zone=fields[3].Text.Trim();
        if(String.IsNullOrEmpty(domain)!=String.IsNullOrEmpty(zone)) { info.Text="הזינו גם שם מארח וגם Zone ID, או השאירו את שניהם ריקים."; return; }
        busy=true; go.Enabled=false; cancel.Enabled=false; foreach(var f in fields) f.Enabled=false;
        fields[1].Clear(); info.Text="יוצר משאבים ב־Cloudflare…";
        ThreadPool.QueueUserWorkItem(delegate {
          try {
            result=Provision(account,token,domain,zone);
            form.BeginInvoke((Action)delegate { busy=false; form.DialogResult=DialogResult.OK; form.Close(); });
          } catch(Exception e) {
            string message=e.Message;
            form.BeginInvoke((Action)delegate {
              busy=false; go.Enabled=true; cancel.Enabled=true; foreach(var f in fields) f.Enabled=true;
              info.Text="ההקמה נכשלה.";
              MessageBox.Show(form,message,"Cloudflare",MessageBoxButtons.OK,MessageBoxIcon.Warning);
            });
          }
        });
      };
      return form.ShowDialog(owner)==DialogResult.OK ? result : null;
    }
  }
}

using System;
using System.IO;
using System.IO.Compression;
using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Net;
using System.Security.Cryptography;
using System.Windows.Forms;
using System.Drawing;
using System.Web.Script.Serialization;
using Microsoft.Win32;
using Thread = System.Threading.Thread;

class GuiBootstrap {
  [STAThread]
  static int Main(string[] args) {
    if (args.Length > 0 && (args[0] == "--verify" || args[0] == "--verify-official")) {
      foreach (string n in new string[]{"server","cloudflared","help","manifest","guide"})
        using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(n))
          if (s == null) return 1;
      if (args[0] == "--verify-official")
        using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("official"))
          if (s == null) return 1;
#if PERSONAL_SETUP
      if(args[0]=="--verify-official")
        using(var s=Assembly.GetExecutingAssembly().GetManifestResourceStream("personal-worker"))
          if(s==null) return 1;
#endif
      return 0;
    }
    using (var mutex = new Mutex(false, @"Local\OtzariaMcpFriend")) {
      if (!mutex.WaitOne(0)) {
        MessageBox.Show("אוצריא MCP כבר פועל במחשב.", "אוצריא MCP");
        return 1;
      }
      try {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new MainWindow(args.Length > 0 && args[0] == "--background"));
        return 0;
      } finally { mutex.ReleaseMutex(); }
    }
  }
}

class Credentials {
  public string mcp { get; set; }
  public string tunnel { get; set; }
  public string url { get; set; }
  public string mode { get; set; }
  public string worker { get; set; }
  public string tunnelId { get; set; }
  public string serviceId { get; set; }
}

class InstallRollbackException : IOException {
  public InstallRollbackException(string path) : base("השחזור לא הושלם. קובצי הגיבוי נמצאים ב־" + path) {}
}
static class InstallTransaction {
  public static void Commit(string home,string stage,System.Collections.Generic.List<string> files) {
    string backup=Path.Combine(stage,"backup");
    var touched=new System.Collections.Generic.List<string>();
    try {
      foreach(string name in files) {
        string dest=Path.Combine(home,name), saved=Path.Combine(backup,name);
        Directory.CreateDirectory(Path.GetDirectoryName(dest));
        Directory.CreateDirectory(Path.GetDirectoryName(saved));
        if(File.Exists(dest)) File.Move(dest,saved);
        touched.Add(name);
        File.Move(Path.Combine(stage,name),dest);
      }
    } catch {
      bool restored=true;
      for(int i=touched.Count-1;i>=0;i--) {
        string name=touched[i], dest=Path.Combine(home,name), saved=Path.Combine(backup,name);
        try {
          if(File.Exists(dest)) File.Delete(dest);
          if(File.Exists(saved)) File.Move(saved,dest);
        } catch { restored=false; }
      }
      if(!restored) throw new InstallRollbackException(backup);
      throw;
    }
  }
}

class MainWindow : Form {
  const string BaseUrl = "https://otzaria-shared.otzaria-mcp-f43054.workers.dev";
  const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
  readonly string home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OtzariaMCP-Friend");
  readonly TextBox code = new TextBox(), address = new TextBox();
  readonly Button activate = new Button(), copy = new Button(), help = new Button(), toggle = new Button(), guide = new Button();
  readonly CheckBox startup = new CheckBox();
  readonly Label status = new Label(), intro = new Label(), codeLabel = new Label();
  readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
  readonly NotifyIcon tray = new NotifyIcon();
  Process server, tunnel;
  Credentials credentials;
  volatile bool registered, healthy, checking, closing;
  int connectionGeneration, tunnelGeneration;
  bool running, installing, exiting, explainedTray, changingStartup, switchingShared;
#if PERSONAL_SETUP
  Button sharedSwitch;
#endif
  DateTime lastServer = DateTime.MinValue, lastTunnel = DateTime.MinValue;
  string CredentialFile { get { return Path.Combine(home, "credentials.dpapi"); } }
  string InstalledExe { get { return Path.Combine(home, "OtzariaSetup.exe"); } }

  public MainWindow(bool background) {
    Text = "אוצריא MCP";
    ClientSize = new Size(610, 455);
    FormBorderStyle = FormBorderStyle.FixedSingle;
    MaximizeBox = false;
    StartPosition = FormStartPosition.CenterScreen;
    BackColor = Color.FromArgb(245, 248, 252);
    Font = new Font("Segoe UI", 11);
    RightToLeft = RightToLeft.Yes;
    RightToLeftLayout = true;
    var title = new Label {Text="אוצריא MCP", Font=new Font("Segoe UI", 22, FontStyle.Bold), ForeColor=Color.FromArgb(30, 65, 110), AutoSize=true, Location=new Point(24,18)};
    Controls.Add(title);
    intro.SetBounds(24, 66, 560, 35);
    intro.Text = "החיבור לספרייה המקומית של אוצריא";
    Controls.Add(intro);
    status.SetBounds(24, 106, 560, 38);
    status.BackColor = Color.White;
    status.Padding = new Padding(8);
    status.Text = "ממתין להפעלה";
    Controls.Add(status);
    codeLabel.SetBounds(24, 153, 560, 26);
    codeLabel.Text = "קוד הפעלה אישי";
    Controls.Add(codeLabel);
    code.SetBounds(24, 181, 410, 30);
    code.UseSystemPasswordChar = true;
    code.RightToLeft = RightToLeft.No;
    Controls.Add(code);
    activate.SetBounds(444, 179, 140, 34);
    activate.Text = "הפעל";
    activate.Click += delegate { BeginActivation(); };
    Controls.Add(activate);
    var urlLabel = new Label {Text="כתובת החיבור האישית", Location=new Point(24,226), Size=new Size(560,26)};
    Controls.Add(urlLabel);
    address.SetBounds(24, 254, 410, 30);
    address.ReadOnly = true;
    address.RightToLeft = RightToLeft.No;
    address.UseSystemPasswordChar = true;
    Controls.Add(address);
    copy.SetBounds(444, 251, 140, 35);
    copy.Text = "העתק כתובת";
    copy.Enabled = false;
    copy.Click += delegate {
      try { Clipboard.SetText(address.Text); status.Text="הכתובת הועתקה ללוח"; }
      catch { status.Text="לא ניתן להעתיק כרגע. נסו שוב."; }
    };
    Controls.Add(copy);
    startup.SetBounds(24, 301, 560, 28);
    startup.Text = "הפעל אוטומטית בכניסה ל־Windows";
    startup.Checked = StartupEnabled();
    startup.Enabled=File.Exists(InstalledExe);
    startup.CheckedChanged += delegate { if(!changingStartup) SetStartup(startup.Checked); };
    Controls.Add(startup);
    help.SetBounds(24, 350, 160, 36);
    help.Text = "פתיחת מדריך";
    help.Click += delegate {
      try { Process.Start(new ProcessStartInfo(Path.Combine(home,"help.html")) { UseShellExecute=true }); }
      catch { status.Text="המדריך אינו זמין כרגע"; }
    };
    help.Enabled = false;
    Controls.Add(help);
    guide.SetBounds(198,350,190,36);
    guide.Text="תיקיית תוסף הדפדפן";
    guide.Enabled=false;
    guide.Click += delegate {
      try { Process.Start("explorer.exe", "\"" + Path.Combine(home,"guide") + "\""); }
      catch { status.Text="לא ניתן לפתוח את תיקיית התוסף"; }
    };
    Controls.Add(guide);
    toggle.SetBounds(424, 350, 160, 36);
    toggle.Text = "עצור חיבור";
    toggle.Enabled = false;
    toggle.Click += delegate { if (running) StopConnection(); else StartConnection(); };
    Controls.Add(toggle);
#if PERSONAL_SETUP
    var personal=new Button { Text="הגדרת Cloudflare אישי", Location=new Point(24,400), Size=new Size(220,35) };
    personal.Click+=delegate { ConfigurePersonal(); };
    Controls.Add(personal);
    sharedSwitch=new Button { Text="החלף לקוד משותף", Location=new Point(260,400), Size=new Size(250,35), Enabled=false };
    sharedSwitch.Click+=delegate {
      if(credentials==null) { code.Focus(); return; }
      if(switchingShared) { LoadCredentials(); return; }
      if(credentials.mode=="personal" && MessageBox.Show(this,
          "מעבר לקוד משותף ישאיר את המשאבים בחשבון Cloudflare שלכם. שם המשאבים הקודמים הוא " + credentials.worker + ". להמשיך?",
          "החלפת חיבור",MessageBoxButtons.YesNo,MessageBoxIcon.Information)!=DialogResult.Yes) return;
      switchingShared=true; code.Enabled=true; activate.Enabled=true;
      sharedSwitch.Text="ביטול החלפה"; codeLabel.Text="הזינו קוד הפעלה משותף"; code.Focus();
    };
    Controls.Add(sharedSwitch);
#endif
    AcceptButton = activate;
    timer.Interval = 3000;
    timer.Tick += delegate { MonitorConnection(); };
    tray.Icon=SystemIcons.Application;
    tray.Text="אוצריא MCP";
    var menu=new ContextMenuStrip();
    menu.Items.Add("הצג חלון",null,delegate { ShowWindow(); });
    menu.Items.Add("יציאה ועצירת החיבור",null,delegate { exiting=true; Close(); });
    tray.ContextMenuStrip=menu;
    tray.DoubleClick += delegate { ShowWindow(); };
    tray.Visible=true;
    FormClosing += delegate(object sender,FormClosingEventArgs e) {
      if (!exiting && e.CloseReason == CloseReason.UserClosing) {
        e.Cancel=true; Hide();
        if (!explainedTray) {
          tray.ShowBalloonTip(4000,"אוצריא MCP","החלון הוסתר ליד השעון. החיבור ממשיך לפעול.",ToolTipIcon.Info);
          explainedTray=true;
        }
        return;
      }
      closing=true; timer.Stop(); StopConnection(); tray.Visible=false; tray.Dispose(); menu.Dispose();
    };
    Shown += delegate {
      try {
        Directory.CreateDirectory(home);
        InstallFiles();
        if (File.Exists(CredentialFile)) {
          if (HasLegacyStartup()) SetStartup(true);
          LoadCredentials();
          StartConnection();
        }
      } catch (Exception e) { status.Text="שגיאה בהפעלה: " + e.Message; }
      if (background) Hide();
    };
  }
  void ShowWindow() {
    Show(); WindowState=FormWindowState.Normal; Activate();
  }
  bool StartupEnabled() {
    try { using (var k=Registry.CurrentUser.OpenSubKey(RunKey))
      return (k != null && k.GetValue("OtzariaMCP") != null) || HasLegacyStartup(); }
    catch { return false; }
  }
  string LegacyShortcutPath() {
    return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup),"Otzaria MCP.lnk");
  }
  bool HasLegacyStartup() {
    try {
      if (!File.Exists(LegacyShortcutPath())) return false;
      Type shellType=Type.GetTypeFromProgID("WScript.Shell");
      object shell=Activator.CreateInstance(shellType);
      object shortcut=shellType.InvokeMember("CreateShortcut",BindingFlags.InvokeMethod,null,shell,new object[]{LegacyShortcutPath()});
      string target=(string)shortcut.GetType().InvokeMember("TargetPath",BindingFlags.GetProperty,null,shortcut,null);
      return String.Equals(target,InstalledExe,StringComparison.OrdinalIgnoreCase);
    } catch { return false; }
  }
  void SetStartup(bool enabled) {
    try {
      using (var k=Registry.CurrentUser.CreateSubKey(RunKey)) {
        if (enabled) {
          if (!File.Exists(InstalledExe)) throw new Exception("יש להפעיל תחילה את המתקין");
          k.SetValue("OtzariaMCP", "\"" + InstalledExe + "\" --background");
        } else k.DeleteValue("OtzariaMCP", false);
      }
      if (HasLegacyStartup()) File.Delete(LegacyShortcutPath());
    } catch (Exception e) {
      status.Text="הגדרת ההפעלה האוטומטית נכשלה: " + e.Message;
      changingStartup=true;
      try { startup.Checked=StartupEnabled(); } finally { changingStartup=false; }
    }
  }
  void Extract(string name, string path, bool compressed) {
    using (var input=Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
    using (var output=File.Create(path)) {
      if (input == null) throw new Exception("Missing resource " + name);
      if (compressed) { using (var zip=new GZipStream(input,CompressionMode.Decompress)) zip.CopyTo(output); }
      else input.CopyTo(output);
    }
  }
  void InstallFiles() {
    string self=Assembly.GetExecutingAssembly().Location;
    if (!String.Equals(self,InstalledExe,StringComparison.OrdinalIgnoreCase)) {
      // Prepare every file before replacing the working installation.
      string stage=Path.Combine(home,"update-" + Guid.NewGuid().ToString("N"));
      Directory.CreateDirectory(Path.Combine(stage,"guide"));
      var files=new System.Collections.Generic.List<string>();
      bool cleanup=true;
      try {
        Extract("server",Path.Combine(stage,"otzaria-mcp.exe"),true); files.Add("otzaria-mcp.exe");
        using (var official=Assembly.GetExecutingAssembly().GetManifestResourceStream("official")) {
          if (official!=null) { Extract("official",Path.Combine(stage,"otzaria-official.exe"),true); files.Add("otzaria-official.exe"); }
        }
        Extract("cloudflared",Path.Combine(stage,"cloudflared.exe"),true); files.Add("cloudflared.exe");
        Extract("help",Path.Combine(stage,"help.html"),false); files.Add("help.html");
        Extract("manifest",Path.Combine(stage,"guide","manifest.json"),false); files.Add(Path.Combine("guide","manifest.json"));
        Extract("guide",Path.Combine(stage,"guide","guide.js"),false); files.Add(Path.Combine("guide","guide.js"));
        File.Copy(self,Path.Combine(stage,"OtzariaSetup.exe")); files.Add("OtzariaSetup.exe");
        InstallTransaction.Commit(home,stage,files);
      } catch (InstallRollbackException) {
        cleanup=false; throw;
      } finally {
        if(cleanup) { try { Directory.Delete(stage,true); } catch {} }
      }
    }
    help.Enabled=true; guide.Enabled=true;
    startup.Enabled=File.Exists(InstalledExe) && File.Exists(CredentialFile);
  }
  void LoadCredentials() {
    byte[] bytes=ProtectedData.Unprotect(File.ReadAllBytes(CredentialFile),null,DataProtectionScope.CurrentUser);
    try {
      credentials=new JavaScriptSerializer().Deserialize<Credentials>(Encoding.UTF8.GetString(bytes));
      if (credentials == null || !Regex.IsMatch(credentials.mcp ?? "", "^[a-f0-9]{64}$") || String.IsNullOrEmpty(credentials.tunnel))
        throw new Exception("פרטי הפעלה לא תקינים");
    } finally { Array.Clear(bytes,0,bytes.Length); }
    string origin=String.IsNullOrEmpty(credentials.url) ? BaseUrl : credentials.url;
    Uri uri;
    if(!Uri.TryCreate(origin,UriKind.Absolute,out uri) || uri.Scheme!="https" ||
       !String.IsNullOrEmpty(uri.UserInfo) || uri.AbsolutePath!="/" || !String.IsNullOrEmpty(uri.Query) ||
       !String.IsNullOrEmpty(uri.Fragment)) throw new Exception("כתובת חיבור לא תקינה");
    address.Text=origin.TrimEnd('/') + "/mcp/" + credentials.mcp;
    copy.Enabled=true;
    startup.Enabled=true;
    code.Clear(); code.Enabled=false; activate.Enabled=false;
    codeLabel.Text="ההפעלה האישית הושלמה";
    switchingShared=false;
#if PERSONAL_SETUP
    sharedSwitch.Enabled=true; sharedSwitch.Text="החלף לקוד משותף";
#endif
  }
  void ApplyCredentials(Credentials data) {
    if(data==null || !Regex.IsMatch(data.mcp ?? "","^[a-f0-9]{64}$") || String.IsNullOrEmpty(data.tunnel))
      throw new Exception("פרטי הפעלה לא תקינים");
    bool wasRunning=running;
    Credentials previous=credentials;
    StopConnection();
    try {
      InstallFiles();
      byte[] plain=Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(data));
      byte[] protectedData;
      try { protectedData=ProtectedData.Protect(plain,null,DataProtectionScope.CurrentUser); }
      finally { Array.Clear(plain,0,plain.Length); }
      string temp=CredentialFile + ".new";
      try {
        File.WriteAllBytes(temp,protectedData);
        if(File.Exists(CredentialFile)) File.Replace(temp,CredentialFile,null);
        else File.Move(temp,CredentialFile);
      } finally {
        Array.Clear(protectedData,0,protectedData.Length);
        if(File.Exists(temp)) File.Delete(temp);
      }
      LoadCredentials(); StartConnection();
    } catch {
      credentials=previous;
      if(wasRunning && previous!=null) StartConnection();
      throw;
    }
  }
#if PERSONAL_SETUP
  void ConfigurePersonal() {
    string warning=credentials!=null && credentials.mode=="personal" ?
      "\nהמשאבים הקודמים יישארו בחשבון בשם " + credentials.worker + "." : "";
    if(MessageBox.Show(this,"המסלול האישי ייצור משאבים בחשבון Cloudflare שלכם. לאחר ההקמה הוא יחליף את החיבור המקומי הנוכחי." + warning + "\nלהמשיך?",
        "Cloudflare אישי",MessageBoxButtons.YesNo,MessageBoxIcon.Information)!=DialogResult.Yes) return;
    Credentials personal=PersonalSetup.Show(this,Path.Combine(home,"help.html"));
    if(personal==null) return;
    try {
      ApplyCredentials(personal);
      status.Text="החיבור האישי נשמר. המתינו להתחברות.";
    } catch(Exception e) {
      status.Text="שמירת החיבור נכשלה: " + e.Message;
      MessageBox.Show(this,"המשאבים נוצרו ב־Cloudflare. בדקו בלוח Cloudflare לפני ניסיון חוזר. Worker: " + personal.worker,
        "Cloudflare",MessageBoxButtons.OK,MessageBoxIcon.Warning);
    }
  }
#endif
  void BeginActivation() {
    if (installing) return;
    string value=code.Text.Trim().ToLowerInvariant();
    if (!Regex.IsMatch(value,"^[a-f0-9]{64}$")) { status.Text="הזינו קוד אישי תקין באורך 64 תווים"; return; }
    installing=true; activate.Enabled=false; status.Text="מתחבר ל־Cloudflare…";
    ThreadPool.QueueUserWorkItem(delegate {
      byte[] response=null;
      try {
        ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
        using (var client=new WebClient()) {
          client.Headers[HttpRequestHeader.Authorization]="Bearer " + value;
          response=client.UploadData(BaseUrl + "/activate","POST",new byte[0]);
        }
        var data=new JavaScriptSerializer().Deserialize<Credentials>(Encoding.UTF8.GetString(response));
        if (data == null || !Regex.IsMatch(data.mcp ?? "","^[a-f0-9]{64}$") || String.IsNullOrEmpty(data.tunnel))
          throw new Exception("תגובה לא תקינה");
        data.url=null; data.mode=null; data.worker=null; data.tunnelId=null; data.serviceId=null;
        if (!closing) {
          BeginInvoke((Action)delegate {
            try {
              ApplyCredentials(data);
            } catch (Exception e) { status.Text="שגיאה בהתקנה: " + e.Message; }
            finally { installing=false; activate.Enabled=credentials == null || switchingShared; }
          });
        }
      } catch {
        if (!closing) BeginInvoke((Action)delegate {
          installing=false; activate.Enabled=true;
          status.Text="ההפעלה נכשלה. בדקו את הקוד ואת החיבור לאינטרנט.";
        });
      } finally { if (response != null) Array.Clear(response,0,response.Length); }
    });
  }
  Process Launch(string exe, string args, bool isTunnel) {
    var p=new Process();
    var si=new ProcessStartInfo(Path.Combine(home,exe),args);
    si.WorkingDirectory=home; si.UseShellExecute=false; si.CreateNoWindow=true;
    si.RedirectStandardOutput=true; si.RedirectStandardError=true;
    if (!isTunnel) si.EnvironmentVariables["MCP_AUTH_TOKEN"]=credentials.mcp;
    else si.EnvironmentVariables.Remove("MCP_AUTH_TOKEN");
    if (isTunnel) si.EnvironmentVariables["TUNNEL_TOKEN"]=credentials.tunnel;
    else si.EnvironmentVariables.Remove("TUNNEL_TOKEN");
    si.EnvironmentVariables["PORT"]="8787";
    p.StartInfo=si;
    int generation=isTunnel ? Interlocked.Increment(ref tunnelGeneration) : 0;
    p.OutputDataReceived += delegate { };
    p.ErrorDataReceived += delegate(object sender,DataReceivedEventArgs e) {
      if (isTunnel && generation==Volatile.Read(ref tunnelGeneration) &&
          e.Data != null && e.Data.Contains("Registered tunnel connection")) registered=true;
    };
    p.Start(); p.BeginOutputReadLine(); p.BeginErrorReadLine();
    return p;
  }
  void StartConnection() {
    if (credentials == null) return;
    Interlocked.Increment(ref connectionGeneration);
    running=true; toggle.Enabled=true; toggle.Text="עצור חיבור";
    lastServer=DateTime.MinValue; lastTunnel=DateTime.MinValue;
    status.Text="מפעיל את השרת המקומי…";
    MonitorConnection(); timer.Start();
  }
  static bool Alive(Process p) { try { return p != null && !p.HasExited; } catch { return false; } }
  void MonitorConnection() {
    if (!running || credentials == null) return;
    try {
      if (!Alive(server)) {
        healthy=false;
        if ((DateTime.UtcNow-lastServer).TotalSeconds < 10) return;
        lastServer=DateTime.UtcNow;
        // Avoid connecting the tunnel to an unrelated listener.
        var listener=new System.Net.Sockets.TcpListener(IPAddress.Loopback,8787);
        try { listener.Start(); } finally { listener.Stop(); }
        server=Launch("otzaria-mcp.exe","",false);
        status.Text="מפעיל את השרת המקומי…";
      }
      if (!checking) {
        checking=true;
        int generation=Volatile.Read(ref connectionGeneration);
        ThreadPool.QueueUserWorkItem(delegate {
          bool ok=false;
          try {
            var req=(HttpWebRequest)WebRequest.Create("http://127.0.0.1:8787/health");
            req.Proxy=null; req.Timeout=1000; req.ReadWriteTimeout=1000;
            using (var resp=req.GetResponse())
            using (var reader=new StreamReader(resp.GetResponseStream())) {
              var health=new JavaScriptSerializer().Deserialize<System.Collections.Generic.Dictionary<string,object>>(reader.ReadToEnd());
              ok=health != null && health.ContainsKey("status") && (string)health["status"]=="ok";
            }
          } catch { }
          if(generation==Volatile.Read(ref connectionGeneration)) { healthy=ok; checking=false; }
        });
      }
      if (healthy && !Alive(tunnel) && (DateTime.UtcNow-lastTunnel).TotalSeconds >= 10) {
        registered=false; lastTunnel=DateTime.UtcNow;
        tunnel=Launch("cloudflared.exe","tunnel --protocol http2 --no-autoupdate run",true);
      }
      status.ForeColor=registered && healthy ? Color.DarkGreen : Color.DarkSlateBlue;
      status.Text=registered && healthy && Alive(tunnel) ? "● מחובר ל־Cloudflare והשרת המקומי פעיל" :
        (healthy ? "מתחבר למנהרת Cloudflare…" : "ממתין לשרת המקומי…");
    } catch {
      status.ForeColor=Color.DarkRed;
      status.Text="החיבור ממתין. בדקו שאוצריא מותקן ושהפורט 8787 פנוי.";
    }
  }
  void StopConnection() {
    Interlocked.Increment(ref connectionGeneration);
    Interlocked.Increment(ref tunnelGeneration);
    checking=false;
    running=false; timer.Stop(); registered=false; healthy=false;
    foreach (var p in new Process[]{tunnel,server}) {
      if (Alive(p)) { try { p.Kill(); p.WaitForExit(2000); } catch { } }
      if (p != null) p.Dispose();
    }
    tunnel=null; server=null;
    toggle.Text="הפעל חיבור"; status.Text="החיבור הופסק";
    status.ForeColor=Color.DarkSlateBlue;
  }
}

using System;
using System.IO;
using System.IO.Compression;
using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Net;
using System.Security.Cryptography;

class SharedBootstrap {
  const string Endpoint = "https://otzaria-shared.otzaria-mcp-f43054.workers.dev/activate";
  static void Extract(string name, string path, bool compressed) {
    using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
      if (input == null) throw new Exception("Missing resource " + name);
      using (var output = File.Create(path)) {
        if (compressed) { using (var zip = new GZipStream(input, CompressionMode.Decompress)) zip.CopyTo(output); }
        else input.CopyTo(output);
      }
    }
  }
  static string ReadCode() {
    var s = new StringBuilder();
    while (true) {
      var k = Console.ReadKey(true);
      if (k.Key == ConsoleKey.Enter) break;
      if (k.Key == ConsoleKey.Backspace) { if (s.Length > 0) s.Length--; continue; }
      if ((k.Modifiers & ConsoleModifiers.Control) != 0 && k.Key == ConsoleKey.V) {
        try {
          string pasted = System.Windows.Forms.Clipboard.GetText().Trim();
          if (System.Text.RegularExpressions.Regex.IsMatch(pasted, "^[a-fA-F0-9]{64}$")) { s.Clear(); s.Append(pasted); }
        } catch (System.Runtime.InteropServices.ExternalException) { }
        continue;
      }
      if (!Char.IsControl(k.KeyChar) && s.Length < 64) s.Append(k.KeyChar);
    }
    Console.WriteLine(); return s.ToString().Trim().ToLowerInvariant();
  }
  [STAThread]
  static int Main(string[] args) {
    Console.OutputEncoding = Encoding.UTF8;
    try {
      if (args.Length > 0 && args[0] == "--verify") {
        foreach (string n in new string[]{"server","cloudflared","script","help","manifest","guide"})
          using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(n)) { if (s == null) throw new Exception("Missing " + n); }
        Console.WriteLine("Embedded resources verified"); return 0;
      }
      using (var mutex = new Mutex(false, @"Local\OtzariaMcpFriend")) {
        if (!mutex.WaitOne(0)) { Console.WriteLine("Otzaria MCP is already running."); return 1; }
        try {
          string home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OtzariaMCP-Friend");
          Directory.CreateDirectory(home);
          string credential = Path.Combine(home,"credentials.dpapi");
          if (!File.Exists(credential)) {
            Console.WriteLine("הדביקו את קוד ההפעלה האישי שקיבלתם ולחצו Enter. הקוד מוסתר.");
            string code = ReadCode();
            if (!System.Text.RegularExpressions.Regex.IsMatch(code, "^[a-f0-9]{64}$")) throw new Exception("קוד ההפעלה אינו תקין.");
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            byte[] response;
            using (var client = new WebClient()) {
              client.Headers[HttpRequestHeader.Authorization] = "Bearer " + code;
              response = client.UploadData(Endpoint, "POST", new byte[0]);
            }
            try { File.WriteAllBytes(credential, ProtectedData.Protect(response, null, DataProtectionScope.CurrentUser)); }
            finally { Array.Clear(response,0,response.Length); }
          }
          string self = Assembly.GetExecutingAssembly().Location;
          string installed = Path.Combine(home,"OtzariaSetup.exe");
          if (!String.Equals(self, installed, StringComparison.OrdinalIgnoreCase)) {
            File.Copy(self,installed,true);
            Extract("server",Path.Combine(home,"otzaria-mcp.exe"),true);
            Extract("cloudflared",Path.Combine(home,"cloudflared.exe"),true);
            Extract("script",Path.Combine(home,"run.ps1"),false);
            Extract("help",Path.Combine(home,"help.html"),false);
            Directory.CreateDirectory(Path.Combine(home,"guide"));
            Extract("manifest",Path.Combine(home,"guide","manifest.json"),false);
            Extract("guide",Path.Combine(home,"guide","guide.js"),false);
          }
          var psi = new ProcessStartInfo("powershell.exe","-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(home,"run.ps1") + "\"" + (!File.Exists(Path.Combine(home,"installed.flag")) ? " -First" : ""));
          psi.UseShellExecute = false; psi.WorkingDirectory = home;
          using (var p = Process.Start(psi)) { p.WaitForExit(); return p.ExitCode; }
        } finally { mutex.ReleaseMutex(); }
      }
    } catch (Exception e) { Console.WriteLine("ההפעלה נכשלה. בדקו את הקוד והחיבור לאינטרנט."); Console.WriteLine(e.Message); Console.ReadLine(); return 1; }
  }
}

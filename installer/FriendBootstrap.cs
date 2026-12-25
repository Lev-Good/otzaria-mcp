using System;
using System.IO;
using System.IO.Compression;
using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Threading;

class FriendBootstrap {
  static byte[] Resource(string name) {
    using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
    using (var m = new MemoryStream()) {
      if (s == null) throw new Exception("Missing resource " + name);
      s.CopyTo(m); return m.ToArray();
    }
  }
  static void Extract(string name, string path, bool compressed) {
    using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
      if (input == null) throw new Exception("Missing resource " + name);
      using (var output = File.Create(path)) {
        if (compressed) {
          using (var zip = new GZipStream(input, CompressionMode.Decompress)) zip.CopyTo(output);
        } else input.CopyTo(output);
      }
    }
  }
  static int Main(string[] args) {
    Console.OutputEncoding = Encoding.UTF8;
    try {
      if (args.Length > 0 && args[0] == "--verify") {
        foreach (string n in new string[] {"server","cloudflared","script","help","manifest","guide","bundle"}) Resource(n);
        Console.WriteLine("Embedded resources verified"); return 0;
      }
      using (var mutex = new Mutex(false, @"Local\OtzariaMcpFriend")) {
        if (!mutex.WaitOne(0)) { Console.WriteLine("Otzaria MCP is already running."); return 1; }
        try {
          string home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OtzariaMCP-Friend");
          Directory.CreateDirectory(home);
          string self = Assembly.GetExecutingAssembly().Location;
          string installed = Path.Combine(home, "OtzariaSetup.exe");
          bool first = !File.Exists(Path.Combine(home, "installed.flag"));
          if (!String.Equals(self, installed, StringComparison.OrdinalIgnoreCase)) {
            File.Copy(self, installed, true);
            Extract("server", Path.Combine(home,"otzaria-mcp.exe"), true);
            Extract("cloudflared", Path.Combine(home,"cloudflared.exe"), true);
            Extract("script", Path.Combine(home,"run.ps1"), false);
            Extract("help", Path.Combine(home,"help.html"), false);
            Directory.CreateDirectory(Path.Combine(home,"guide"));
            Extract("manifest", Path.Combine(home,"guide","manifest.json"), false);
            Extract("guide", Path.Combine(home,"guide","guide.js"), false);
          }
          var psi = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(home,"run.ps1") + "\"" + (first ? " -First" : ""));
          psi.UseShellExecute = false;
          psi.WorkingDirectory = home;
          psi.EnvironmentVariables["OTZARIA_FRIEND_BUNDLE"] = Convert.ToBase64String(Resource("bundle"));
          using (var p = Process.Start(psi)) { p.WaitForExit(); return p.ExitCode; }
        } finally { mutex.ReleaseMutex(); }
      }
    } catch (Exception e) { Console.WriteLine(e.Message); Console.ReadLine(); return 1; }
  }
}

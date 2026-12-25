using System;
using System.IO;
using System.Diagnostics;
using System.Reflection;
using System.Text;

class Bootstrap {
  static void Extract(string name, string path) {
    Directory.CreateDirectory(Path.GetDirectoryName(path));
    using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
      if (input == null) throw new Exception("Missing resource: " + name);
      using (var output = File.Create(path + ".new")) {
        if (name == "server" || name == "cloudflared") {
          using (var zip = new System.IO.Compression.GZipStream(input, System.IO.Compression.CompressionMode.Decompress)) zip.CopyTo(output);
        } else input.CopyTo(output);
      }
    }
    if (File.Exists(path)) File.Delete(path);
    File.Move(path + ".new", path);
  }
  static int Main(string[] args) {
    try {
      Console.OutputEncoding = Encoding.UTF8;
      if (args.Length > 0 && args[0] == "--verify") {
        foreach (string name in new string[] {"server","cloudflared","script","manifest","guide","help"}) {
          using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)) {
            if (input == null) throw new Exception("Missing resource: " + name);
            using (var hash = System.Security.Cryptography.SHA256.Create()) {
              byte[] digest;
              if (name == "server" || name == "cloudflared") {
                using (var zip = new System.IO.Compression.GZipStream(input, System.IO.Compression.CompressionMode.Decompress)) digest = hash.ComputeHash(zip);
              } else digest = hash.ComputeHash(input);
              Console.WriteLine(name + " " + BitConverter.ToString(digest).Replace("-","").ToLowerInvariant());
            }
          }
        }
        return 0;
      }
      string home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OtzariaMCP");
      Directory.CreateDirectory(home);
      string exe = Path.Combine(home, "OtzariaSetup.exe");
      string self = Assembly.GetExecutingAssembly().Location;
      bool run = (args.Length > 0 && args[0] == "--run") ||
        (String.Equals(self, exe, StringComparison.OrdinalIgnoreCase) && File.Exists(Path.Combine(home,"settings.json")) && args.Length == 0);
      if (args.Length > 0 && args[0] == "--setup") run = false;
      if (!run && !String.Equals(self, exe, StringComparison.OrdinalIgnoreCase)) File.Copy(self, exe, true);
      // Do not replace running executables on subsequent starts.
      if (!run) {
        Extract("server", Path.Combine(home, "otzaria-mcp.exe"));
        Extract("cloudflared", Path.Combine(home, "cloudflared.exe"));
      }
      if (!run) {
        Extract("script", Path.Combine(home, "setup.ps1"));
        Extract("manifest", Path.Combine(home, "guide", "manifest.json"));
        Extract("guide", Path.Combine(home, "guide", "guide.js"));
        Extract("help", Path.Combine(home, "מדריך.html"));
      }
      var psi = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(home,"setup.ps1") + "\"" + (run ? " -Run" : ""));
      psi.UseShellExecute = false;
      using (var p = Process.Start(psi)) { p.WaitForExit(); return p.ExitCode; }
    } catch (Exception e) { Console.WriteLine(e.Message); Console.WriteLine("Press Enter to close."); Console.ReadLine(); return 1; }
  }
}

using System;
using System.Collections.Generic;
using System.IO;
class InstallTransactionTests {
  static void Check(bool condition,string message) { if(!condition) throw new Exception(message); }
  static void Write(string root,string name,string value) {
    string path=Path.Combine(root,name);
    Directory.CreateDirectory(Path.GetDirectoryName(path)); File.WriteAllText(path,value);
  }
  static string Read(string root,string name) { return File.ReadAllText(Path.Combine(root,name)); }
  static int Main(string[] args) {
    string root=args[0], home=Path.Combine(root,"home"), stage=Path.Combine(root,"stage");
    Write(home,"server.exe","old-server"); Write(home,"guide/help.txt","old-guide");
    Write(stage,"server.exe","new-server"); Write(stage,"new.txt","new-file");
    // A missing final staged file forces rollback after replacing and adding files.
    try {
      InstallTransaction.Commit(home,stage,new List<string>{"server.exe","new.txt","guide/help.txt"});
      throw new Exception("Expected failure");
    } catch(FileNotFoundException) {}
    Check(Read(home,"server.exe")=="old-server","Server not restored");
    Check(Read(home,"guide/help.txt")=="old-guide","Guide not restored");
    Check(!File.Exists(Path.Combine(home,"new.txt")),"New file not removed");
    Write(stage,"server.exe","new-server"); Write(stage,"new.txt","new-file"); Write(stage,"guide/help.txt","new-guide");
    InstallTransaction.Commit(home,stage,new List<string>{"server.exe","new.txt","guide/help.txt"});
    Check(Read(home,"server.exe")=="new-server","Server not updated");
    Check(Read(home,"guide/help.txt")=="new-guide","Guide not updated");
    Check(Read(home,"new.txt")=="new-file","New file missing");
    return 0;
  }
}

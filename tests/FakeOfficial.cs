using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
class FakeOfficial {
  static void Main() {
    Console.InputEncoding=new UTF8Encoding(false);
    Console.OutputEncoding=new UTF8Encoding(false);
    var json=new JavaScriptSerializer();
    string line;
    while((line=Console.ReadLine())!=null) {
      var m=json.Deserialize<System.Collections.Generic.Dictionary<string,object>>(line);
      if(!m.ContainsKey("id")) continue;
      string method=(string)m["method"];
      if(method=="tools/list") {
        string signal=Environment.GetEnvironmentVariable("FAKE_SIGNAL");
        string mode="";
        if(File.Exists(signal)) { mode=File.ReadAllText(signal); File.Delete(signal); }
        if(mode=="crash") return;
        if(mode=="invalid") { Console.WriteLine("invalid json"); Console.Out.Flush(); continue; }
        if(mode=="wrong-id") { Console.WriteLine("{\"jsonrpc\":\"2.0\",\"id\":-1,\"result\":{}}"); Console.Out.Flush(); continue; }
        if(mode=="slow") { File.WriteAllText(signal+".entered","1"); Thread.Sleep(6000); }
      }
      object result=method=="tools/list" ? (object)new { tools=new object[0] } : new { ok=true };
      Console.WriteLine(json.Serialize(new { jsonrpc="2.0", id=m["id"], result=result }));
      Console.Out.Flush();
    }
  }
}

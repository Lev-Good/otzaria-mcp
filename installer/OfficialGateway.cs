using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

// Loopback-only HTTP to official MCP stdio bridge. Each session is serialized.
class OfficialGateway {
  class ClientInputException : Exception {
    public ClientInputException(string message) : base(message) {}
  }
  static readonly object gate = new object();
  static readonly SemaphoreSlim connections = new SemaphoreSlim(32);
  static readonly UTF8Encoding utf8 = new UTF8Encoding(false,true);
  static string token, executable, dataDir;
  static Process child;
  static volatile bool backendReady;
  static IntPtr job;
  static long sequence;
  static JavaScriptSerializer Json() { return new JavaScriptSerializer { MaxJsonLength=16*1024*1024, RecursionLimit=100 }; }
  static Dictionary<string,object> Obj(object value) { return value as Dictionary<string,object> ?? new Dictionary<string,object>(); }
  static object Get(Dictionary<string,object> d,string k) { object v; return d.TryGetValue(k,out v) ? v : null; }
  static bool Equal(string a,string b) {
    if (a==null || b==null || a.Length!=b.Length) return false;
    int diff=0; for(int i=0;i<a.Length;i++) diff |= a[i]^b[i]; return diff==0;
  }
  [StructLayout(LayoutKind.Sequential)] struct BasicLimit {
    public long PerProcessUserTimeLimit, PerJobUserTimeLimit;
    public uint LimitFlags;
    public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
    public uint ActiveProcessLimit;
    public UIntPtr Affinity;
    public uint PriorityClass, SchedulingClass;
  }
  [StructLayout(LayoutKind.Sequential)] struct IoCounters {
    public ulong ReadOperationCount, WriteOperationCount, OtherOperationCount, ReadTransferCount, WriteTransferCount, OtherTransferCount;
  }
  [StructLayout(LayoutKind.Sequential)] struct ExtendedLimit {
    public BasicLimit BasicLimitInformation;
    public IoCounters IoInfo;
    public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed;
  }
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern IntPtr CreateJobObject(IntPtr a,string name);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool SetInformationJobObject(IntPtr h,int info,ref ExtendedLimit data,uint length);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool AssignProcessToJobObject(IntPtr job,IntPtr process);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  static void InitJob() {
    job=CreateJobObject(IntPtr.Zero,null);
    var limits=new ExtendedLimit(); limits.BasicLimitInformation.LimitFlags=0x2000; // KILL_ON_JOB_CLOSE
    if(job==IntPtr.Zero || !SetInformationJobObject(job,9,ref limits,(uint)Marshal.SizeOf(typeof(ExtendedLimit))))
      throw new Exception("Cannot create child process job");
  }
  static void StopChild() {
    backendReady=false;
    var p=child; child=null;
    if(p!=null) { try { if(!p.HasExited) p.Kill(); } catch {} p.Dispose(); }
  }
  static void Send(object message) {
    byte[] bytes=utf8.GetBytes(Json().Serialize(message)+"\n");
    var stream=child.StandardInput.BaseStream;
    if(!stream.WriteAsync(bytes,0,bytes.Length).Wait(120000)) throw new IOException("Backend input timeout");
    stream.Flush();
  }
  static Dictionary<string,object> Call(string method,object parameters) {
    long id=++sequence;
    Send(new { jsonrpc="2.0", id=id, method=method, @params=parameters });
    var elapsed=Stopwatch.StartNew();
    while(true) {
      var task=child.StandardOutput.ReadLineAsync();
      int remaining=120000-(int)elapsed.ElapsedMilliseconds;
      if(remaining<=0 || !task.Wait(remaining) || task.Result==null) throw new IOException("Backend timeout or exit");
      var result=Obj(Json().DeserializeObject(task.Result));
      if(!result.ContainsKey("id")) continue;
      if(Convert.ToInt64(Get(result,"id"))!=id) throw new IOException("Unexpected response");
      return result;
    }
  }
  static void EnsureChild() {
    if(child!=null && !child.HasExited) return;
    StopChild();
    var si=new ProcessStartInfo(executable);
    si.UseShellExecute=false; si.CreateNoWindow=true;
    si.RedirectStandardInput=true; si.RedirectStandardOutput=true; si.RedirectStandardError=true;
    si.StandardOutputEncoding=utf8;
    si.EnvironmentVariables.Remove("MCP_AUTH_TOKEN"); si.EnvironmentVariables.Remove("TUNNEL_TOKEN");
    if(!String.IsNullOrEmpty(dataDir)) si.Arguments="--data-dir \"" + dataDir.Replace("\"","") + "\"";
    child=new Process(); child.StartInfo=si;
    child.ErrorDataReceived += delegate { }; // Drain stderr without exposing source text.
    child.Start();
    if(!AssignProcessToJobObject(job,child.Handle)) throw new Exception("Cannot assign backend to job");
    child.BeginErrorReadLine();
    child.StandardInput.AutoFlush=true;
    var init=Call("initialize",new { protocolVersion="2025-03-26", capabilities=new {}, clientInfo=new { name="otzaria-local-gateway", version="1" } });
    if(!init.ContainsKey("result")) throw new IOException("Initialization failed");
    Send(new { jsonrpc="2.0", method="notifications/initialized" });
    backendReady=true;
  }
  static Dictionary<string,object> OfficialCall(string name,object args) {
    return Call("tools/call",new { name=name, arguments=args });
  }
  static Dictionary<string,object> ToolData(Dictionary<string,object> response) {
    var result=Obj(Get(response,"result"));
    var content=Get(result,"content") as object[];
    if(content==null || content.Length==0) throw new IOException("Missing tool content");
    return Obj(Json().DeserializeObject((string)Get(Obj(content[0]),"text")));
  }
  static long ResolveBook(string book) {
    long id;
    if(Int64.TryParse(book,out id) && id>0) return id;
    var data=ToolData(OfficialCall("lookup_title",new { name=book, limit=10 }));
    var books=Get(data,"books") as object[];
    if(books==null || books.Length==0) throw new ClientInputException("Book not found");
    var exact=new List<long>();
    foreach(var b in books) {
      var item=Obj(b);
      if((Get(item,"title") as string)==book) exact.Add(Convert.ToInt64(Get(item,"book_id")));
    }
    if(exact.Count==1) return exact[0];
    if(exact.Count==0 && books.Length==1 && (Get(Obj(books[0]),"match_kind") as string)=="exact")
      return Convert.ToInt64(Get(Obj(books[0]),"book_id"));
    throw new ClientInputException("Ambiguous book title; use book_id from search_books");
  }
  static object Alias(string name,Dictionary<string,object> properties,string[] required) {
    return new { name=name, description="Compatibility tool for older clients.",
      inputSchema=new { type="object", properties=properties, required=required },
      annotations=new { readOnlyHint=true } };
  }
  static Dictionary<string,object> AdaptList(Dictionary<string,object> response) {
    var result=Obj(Get(response,"result"));
    var tools=Get(result,"tools") as object[];
    if(tools==null) return response;
    var list=new List<object>(tools);
    foreach(var t in list) {
      var tool=Obj(t); string name=Get(tool,"name") as string;
      if(name!="get_text" && name!="get_book_toc") continue;
      var schema=Obj(Get(tool,"inputSchema"));
      var props=Obj(Get(schema,"properties"));
      props["book"]=new { type="string", description="Legacy book title or ID." };
      if(name=="get_text") {
        props["start_line"]=new { type="integer", minimum=0 };
        props["count"]=new { type="integer", minimum=1, maximum=120 };
      } else {
        schema.Remove("required");
        schema["anyOf"]=new object[]{new { required=new string[]{"book_id"} },new { required=new string[]{"book"} }};
      }
    }
    list.Add(Alias("search_otzaria",new Dictionary<string,object> {
      {"query",new {type="string"}},{"limit",new {type="integer",minimum=1,maximum=50}},
      {"book",new {type="string"}},{"category",new {type="string"}}
    },new string[]{"query"}));
    list.Add(Alias("list_books",new Dictionary<string,object> {
      {"filter",new {type="string"}},{"limit",new {type="integer",minimum=1,maximum=100}}
    },new string[0]));
    list.Add(Alias("get_library_status",new Dictionary<string,object>(),new string[0]));
    result["tools"]=list;
    return response;
  }
  static Dictionary<string,object> AdaptCall(Dictionary<string,object> parameters) {
    string name=Get(parameters,"name") as string;
    var args=Obj(Get(parameters,"arguments"));
    if(name=="get_library_status") return LegacyResult(OfficialCall("library_info",new {}),name,args);
    if(name=="list_books") {
      if(!String.IsNullOrWhiteSpace(Get(args,"category") as string))
        throw new ClientInputException("Use search_books with category_id or browse_categories");
      string filter=Get(args,"filter") as string;
      if(String.IsNullOrWhiteSpace(filter)) throw new ClientInputException("Provide a title filter or use browse_categories");
      return LegacyResult(OfficialCall("search_books",new { query=filter, limit=Get(args,"limit") ?? 30 }),name,args);
    }
    if(name=="search_otzaria") {
      if(Object.Equals(Get(args,"bold_only"),true))
        throw new ClientInputException("Bold-only search is unavailable in the official engine");
      var filters=new Dictionary<string,object>();
      string book=Get(args,"book") as string, category=Get(args,"category") as string;
      if(!String.IsNullOrWhiteSpace(book)) filters["book_ids"]=new long[]{ResolveBook(book)};
      if(!String.IsNullOrWhiteSpace(category)) filters["categories"]=new string[]{category};
      return LegacyResult(OfficialCall("full_text_search",new { query=Get(args,"query"), limit=Get(args,"limit") ?? 12, filters=filters }),name,args);
    }
    if((name=="get_text" || name=="get_book_toc") && Get(args,"book") is string) {
      if(Get(args,"book_id")!=null || Get(args,"url")!=null)
        throw new ClientInputException("Supply only one book selector");
      long bookId=ResolveBook((string)Get(args,"book"));
      var mapped=new Dictionary<string,object>(); mapped["book_id"]=bookId;
      if(name=="get_text") {
        mapped["line_index"]=Get(args,"start_line") ?? 0;
        mapped["limit"]=Get(args,"count") ?? 25;
      } else mapped["limit"]=Get(args,"limit") ?? 80;
      return LegacyResult(OfficialCall(name,mapped),name,mapped);
    }
    return Call("tools/call",parameters);
  }
  static Dictionary<string,object> LegacyResult(Dictionary<string,object> response,string name,Dictionary<string,object> args) {
    var result=Obj(Get(response,"result"));
    if(result.Count==0 || Object.Equals(Get(result,"isError"),true)) return response;
    var data=ToolData(response);
    if(name=="search_otzaria") {
      var hits=Get(data,"hits") as object[] ?? new object[0];
      foreach(var value in hits) {
        var hit=Obj(value);
        if(Get(hit,"book_id")!=null) hit["id"]=Convert.ToString(Get(hit,"book_id"));
        hit["segment"]=Get(hit,"line_index");
      }
      data.Remove("hits");
      data["query"]=Get(args,"query"); data["count"]=hits.Length; data["results"]=hits;
    } else if(name=="list_books") {
      foreach(var value in Get(data,"books") as object[] ?? new object[0]) {
        var book=Obj(value); book["id"]=Get(book,"book_id");
      }
    } else if(name=="get_text") {
      foreach(var value in Get(data,"lines") as object[] ?? new object[0]) {
        var line=Obj(value); line["text"]=Get(line,"content"); line["reference"]=Get(line,"he_ref");
      }
      data["book"]=new { id=Get(data,"book_id"), title=Get(data,"book_title") };
      data["start_line"]=Get(args,"line_index");
      data["count"]=(Get(data,"lines") as object[] ?? new object[0]).Length;
    } else if(name=="get_book_toc") {
      var entries=Get(data,"entries") as object[] ?? new object[0];
      foreach(var value in entries) { var entry=Obj(value); entry["title"]=Get(entry,"text"); }
      data["toc"]=entries; data["count"]=entries.Length; data["book"]=new { id=Get(args,"book_id") };
    } else if(name=="get_library_status") {
      data["db_connected"]=true;
      data["tantivy_ready"]=Get(Obj(Get(data,"index")),"available");
    }
    result["structuredContent"]=data;
    result["content"]=new object[]{new { type="text", text=Json().Serialize(data) }};
    return response;
  }
  static object Dispatch(Dictionary<string,object> request) {
    object id=Get(request,"id"); string method=Get(request,"method") as string;
    if((Get(request,"jsonrpc") as string)!="2.0" || String.IsNullOrEmpty(method))
      return new { jsonrpc="2.0", id=id, error=new { code=-32600, message="Invalid request" } };
    if(!request.ContainsKey("id")) return null;
    if(id==null || (!(id is string) && !(id is int) && !(id is long)))
      return new { jsonrpc="2.0", id=(object)null, error=new { code=-32600, message="Invalid request id" } };
    if(Get(request,"params")!=null && !(Get(request,"params") is Dictionary<string,object>))
      return new { jsonrpc="2.0", id=id, error=new { code=-32602, message="Invalid params" } };
    if(method=="initialize") return new { jsonrpc="2.0", id=id, result=new {
      protocolVersion="2025-03-26", capabilities=new { tools=new {} },
      serverInfo=new { name="otzaria-mcp-gateway",version="1.0.0" } } };
    if(method=="ping") return new { jsonrpc="2.0", id=id, result=new {} };
    if(method!="tools/list" && method!="tools/call")
      return new { jsonrpc="2.0", id=id, error=new { code=-32601, message="Method not found" } };
    if(!Monitor.TryEnter(gate,2000))
      return new { jsonrpc="2.0", id=id, error=new { code=-32001, message="Backend busy; retry" } };
    try {
      try {
        EnsureChild();
        var parameters=Obj(Get(request,"params"));
        var result=method=="tools/list" ? AdaptList(Call(method,parameters)) : AdaptCall(parameters);
        result["id"]=id; return result;
      } catch(ClientInputException e) {
        return new { jsonrpc="2.0", id=id, error=new { code=-32602, message=e.Message } };
      } catch {
        StopChild();
        return new { jsonrpc="2.0", id=id, error=new { code=-32000, message="Official backend unavailable; retry" } };
      }
    } finally { Monitor.Exit(gate); }
  }
  static string ReadLine(Stream s,int max) {
    var bytes=new List<byte>();
    while(bytes.Count<max) {
      int b=s.ReadByte(); if(b<0) throw new EndOfStreamException();
      if(b==10) { if(bytes.Count>0 && bytes[bytes.Count-1]==13) bytes.RemoveAt(bytes.Count-1); return utf8.GetString(bytes.ToArray()); }
      bytes.Add((byte)b);
    }
    throw new IOException("Header too large");
  }
  static byte[] ReadBytes(Stream s,int count) {
    byte[] b=new byte[count]; int n=0;
    while(n<count) { int r=s.Read(b,n,count-n); if(r==0) throw new EndOfStreamException(); n+=r; }
    return b;
  }
  static byte[] Body(Stream s,Dictionary<string,string> headers) {
    string transfer, length;
    if(headers.TryGetValue("transfer-encoding",out transfer)) {
      if(!String.Equals(transfer,"chunked",StringComparison.OrdinalIgnoreCase) || headers.ContainsKey("content-length")) throw new IOException();
      using(var ms=new MemoryStream()) {
        while(true) {
          int size=Convert.ToInt32(ReadLine(s,128).Split(';')[0],16);
          if(size==0) break;
          if(size<0 || ms.Length+size>1048576) throw new IOException();
          byte[] part=ReadBytes(s,size); ms.Write(part,0,part.Length);
          if(ReadLine(s,2)!="") throw new IOException();
        }
        return ms.ToArray();
      }
    }
    if(!headers.TryGetValue("content-length",out length)) return new byte[0];
    int count=Int32.Parse(length); if(count<0 || count>1048576) throw new IOException();
    return ReadBytes(s,count);
  }
  static void Reply(Stream s,int status,object value) {
    byte[] body=utf8.GetBytes(Json().Serialize(value));
    string reason=status==200?"OK":status==202?"Accepted":status==401?"Unauthorized":status==404?"Not Found":"Bad Request";
    byte[] head=Encoding.ASCII.GetBytes("HTTP/1.1 "+status+" "+reason+"\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: "+body.Length+"\r\n\r\n");
    s.Write(head,0,head.Length); s.Write(body,0,body.Length);
  }
  static void Handle(object state) {
    using(var client=(TcpClient)state) {
      try {
        client.ReceiveTimeout=10000; client.SendTimeout=30000;
        var s=client.GetStream(); string[] first=ReadLine(s,8192).Split(' ');
        if(first.Length!=3) throw new IOException();
        var headers=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        int total=0;
        while(true) {
          string line=ReadLine(s,8192); total+=line.Length;
          if(total>32768) throw new IOException();
          if(line.Length==0) break;
          int colon=line.IndexOf(':'); if(colon<1 || headers.ContainsKey(line.Substring(0,colon))) throw new IOException();
          headers.Add(line.Substring(0,colon),line.Substring(colon+1).Trim());
        }
        if(first[0]=="GET" && first[1]=="/health") {
          Reply(s,backendReady?200:503,new { status=backendReady?"ok":"starting", backend="official-stdio" }); return;
        }
        string path=first[1], pathToken=null;
        if(path.StartsWith("/mcp/",StringComparison.Ordinal)) pathToken=path.Substring(5);
        else if(path!="/mcp") { Reply(s,404,new { error="Not found" }); return; }
        if(first[0]!="POST") { Reply(s,404,new { error="Not found" }); return; }
        string auth; headers.TryGetValue("Authorization",out auth);
        if(!Equal(pathToken,token) && !Equal(auth,"Bearer "+token)) { Reply(s,401,new { error="Unauthorized" }); return; }
        var request=Obj(Json().DeserializeObject(utf8.GetString(Body(s,headers))));
        object response=Dispatch(request);
        if(response==null) Reply(s,202,new {}); else Reply(s,200,response);
      } catch { try { Reply(client.GetStream(),400,new { error="Invalid request" }); } catch {} }
    }
  }
  static int Main() {
    try {
      token=Environment.GetEnvironmentVariable("MCP_AUTH_TOKEN");
      if(String.IsNullOrEmpty(token) || token.Length<16) return 1;
      executable=Environment.GetEnvironmentVariable("OTZARIA_OFFICIAL_EXE") ?? Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"otzaria-official.exe");
      dataDir=Environment.GetEnvironmentVariable("OTZARIA_PATH");
      if(!File.Exists(executable)) return 2;
      InitJob();
      var listener=new TcpListener(IPAddress.Loopback,Int32.Parse(Environment.GetEnvironmentVariable("PORT") ?? "8787"));
      listener.Start();
      var monitor=new Thread(delegate() {
        while(true) {
          lock(gate) {
            try { EnsureChild(); } catch { StopChild(); }
          }
          Thread.Sleep(10000);
        }
      });
      monitor.IsBackground=true; monitor.Start();
      while(true) {
        var client=listener.AcceptTcpClient();
        if(!connections.Wait(0)) { client.Close(); continue; }
        if(!ThreadPool.QueueUserWorkItem(delegate(object state) {
          try { Handle(state); } finally { connections.Release(); }
        },client)) { client.Close(); connections.Release(); }
      }
    } catch { return 3; }
    finally { StopChild(); if(job!=IntPtr.Zero) CloseHandle(job); }
  }
}

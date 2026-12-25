using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
class PersonalSetupTests {
  class FakeApi : HttpMessageHandler {
    public List<string> paths=new List<string>();
    public string upload;
    public bool failService;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken ct) {
      string path=request.RequestUri.AbsolutePath;
      paths.Add(request.Method.Method+" "+path);
      if(request.Headers.Authorization==null || request.Headers.Authorization.Parameter!="test-api-token")
        throw new Exception("Missing test authorization");
      object result=new {};
      if(path.EndsWith("/workers/subdomain")) result=new {subdomain="myaccount"};
      else if(path.EndsWith("/cfd_tunnel")) result=new {id="test-tunnel-id"};
      else if(path.EndsWith("/token")) result="test-tunnel-token";
      else if(path.EndsWith("/connectivity/directory/services")) {
        if(failService) return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Forbidden) {
          Content=new StringContent("{\"success\":false}") });
        result=new {service_id="test-service-id"};
      } else if(path.Contains("/workers/scripts/") && request.Method.Method=="PUT") {
        upload=request.Content.ReadAsStringAsync().GetAwaiter().GetResult();
      }
      string json=new System.Web.Script.Serialization.JavaScriptSerializer().Serialize(new {success=true,result=result});
      return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) {Content=new StringContent(json)});
    }
  }
  static void Check(bool ok,string message) { if(!ok) throw new Exception(message); }
  static string Hash(string value) {
    using(var sha=SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(value))).Replace("-","").ToLowerInvariant();
  }
  static int Main() {
    string account=new string('a',32), zone=new string('b',32);
    var api=new FakeApi();
    var c=PersonalSetup.ProvisionWithHandler(account,"test-api-token","","",api);
    Check(c.url.EndsWith(".myaccount.workers.dev") && c.tunnel=="test-tunnel-token","Invalid workers.dev result");
    Check(api.upload.Contains(Hash(c.mcp)) && !api.upload.Contains(c.mcp) && !api.upload.Contains("test-api-token"),"Secret leaked in worker");
    Check(api.paths.Count==6,"Unexpected API call count");
    api=new FakeApi();
    c=PersonalSetup.ProvisionWithHandler(account,"test-api-token","otzaria.example.com",zone,api);
    Check(c.url=="https://otzaria.example.com" && api.paths[api.paths.Count-1].EndsWith("/workers/domains"),"Custom domain failed");
    api=new FakeApi(); api.failService=true;
    try { PersonalSetup.ProvisionWithHandler(account,"test-api-token","","",api); throw new Exception("Expected failure"); }
    catch(System.IO.IOException e) { Check(e.Message.Contains("test-tunnel-id") && !e.Message.Contains("test-api-token"),"Unsafe failure message"); }
    api=new FakeApi();
    try { PersonalSetup.ProvisionWithHandler("bad","test-api-token","","",api); throw new Exception("Expected validation"); }
    catch(ArgumentException) { Check(api.paths.Count==0,"Invalid input reached API"); }
    return 0;
  }
}

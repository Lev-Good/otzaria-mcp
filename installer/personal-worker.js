// Generated locally. Only the hash of the personal MCP key is embedded.
const keyHash=__KEY_HASH__;
const guidance=__GUIDANCE__;
const encoder=new TextEncoder();
const hex=bytes=>[...new Uint8Array(bytes)].map(b=>b.toString(16).padStart(2,"0")).join("");
const decode=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
const json=(value,status=200)=>Response.json(value,{status,headers:{"Cache-Control":"no-store"}});
__SKILLS_ADAPTER__
async function enrichMetadata(method,response) {
  if(method!=="tools/list" || !response.ok) return response;
  try {
    const data=await response.clone().json();
    if(!Array.isArray(data.result?.tools)) return response;
    for(const tool of data.result.tools) {
      if(Object.hasOwn(guidance.descriptions,tool.name))
        tool.description=guidance.descriptions[tool.name];
    }
    const headers=new Headers(response.headers);
    for(const name of ["Content-Length","Content-Encoding","ETag"]) headers.delete(name);
    return new Response(JSON.stringify(data),{status:response.status,headers});
  } catch { return response; }
}
export default {
  async fetch(request,env) {
    const url=new URL(request.url);
    const path=/^\/mcp(?:\/([a-f0-9]{64}))?$/.exec(url.pathname);
    if(!path || url.search || request.method!=="POST") return json({error:"Not found"},404);
    const bearer=/^Bearer ([a-f0-9]{64})$/.exec(request.headers.get("Authorization")||"");
    const token=path[1] || bearer?.[1];
    if(!token || hex(await crypto.subtle.digest("SHA-256",encoder.encode(token)))!==keyHash)
      return json({error:"Unauthorized"},401);
    const record={binding:"ORIGIN"};
    if(request.headers.get("MCP-Protocol-Version")==="2026-07-28")
      return modernRequest(request,env,record,token);
    try {
      const headers=new Headers({"Authorization":"Bearer "+token,"Content-Type":"application/json","Accept":"application/json"});
      const response=await env.ORIGIN.fetch(new Request("http://localhost:8787/mcp",{
        method:"POST",headers,body:request.body,redirect:"manual"
      }));
      if(response.status>=300 && response.status<400) return json({error:"Redirect rejected"},502);
      const out=new Headers(response.headers); out.set("Cache-Control","no-store");
      return new Response(response.body,{status:response.status,headers:out});
    } catch { return json({error:"Personal tunnel unavailable"},503); }
  }
};

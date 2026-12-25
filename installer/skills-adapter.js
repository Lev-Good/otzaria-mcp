// Stateless 2026 MCP facade for the existing local 2025 server.
const skillText = __SKILL_TEXT__;
const skillUri = "skill://otzaria-research/SKILL.md";
const skillFrontmatter = {
  name:"otzaria-research",
  description:"Search the connected Otzaria Jewish library for Hebrew and Aramaic sources, verify passages in context, and cite the references returned by the MCP tools."
};
const skillBytes = encoder.encode(skillText);
const skillEntry = (async () => ({
  uri:skillUri, frontmatter:skillFrontmatter,
  resources:[{uri:skillUri, digest:"sha256:" + hex(await crypto.subtle.digest("SHA-256",skillBytes)), size:skillBytes.byteLength}]
}))();
const cache = {resultType:"complete", ttlMs:300000, cacheScope:"public"};
const rpc = (id,result) => json({jsonrpc:"2.0",id,result});
const rpcError = (id,code,message,status=200,data) =>
  json({jsonrpc:"2.0",id:id ?? null,error:{code,message,...(data ? {data} : {})}},status);
function decodeHeader(value) {
  if (value?.startsWith("=?base64?") && value.endsWith("?="))
    return new TextDecoder("utf-8",{fatal:true}).decode(decode(value.slice(9,-2)));
  return value;
}
async function modernRequest(request,env,record,token) {
  let message;
  try {
    const length = Number(request.headers.get("Content-Length"));
    if (length > 1048576 || !request.body) return rpcError(null,-32600,"Invalid request",400);
    const reader=request.body.getReader(), chunks=[];
    let size=0;
    while (true) {
      const {done,value}=await reader.read();
      if (done) break;
      size+=value.byteLength;
      if (size>1048576) { void reader.cancel(); return rpcError(null,-32600,"Request too large",413); }
      chunks.push(value);
    }
    const bytes=new Uint8Array(size); let offset=0;
    for (const chunk of chunks) { bytes.set(chunk,offset); offset+=chunk.byteLength; }
    message=JSON.parse(new TextDecoder().decode(bytes));
  } catch { return rpcError(null,-32700,"Parse error",400); }
  const {id,method,params}=message || {};
  if (message?.jsonrpc !== "2.0" || typeof method !== "string" || id === undefined)
    return rpcError(id,-32600,"Invalid request",400);
  const meta=params?._meta;
  const nameField=method==="tools/call" ? params?.name :
    ["resources/read","prompts/get"].includes(method) ? params?.uri ?? params?.name : undefined;
  try {
    if (request.headers.get("Mcp-Method") !== method ||
        meta?.["io.modelcontextprotocol/protocolVersion"] !== "2026-07-28" ||
        (nameField !== undefined && decodeHeader(request.headers.get("Mcp-Name")) !== nameField) ||
        (["tools/call","resources/read","prompts/get"].includes(method) && typeof nameField !== "string"))
      return rpcError(id,-32020,"Header mismatch",400);
  } catch { return rpcError(id,-32020,"Invalid header encoding",400); }
  switch (method) {
    case "server/discover":
      return rpc(id,{...cache,supportedVersions:["2026-07-28","2025-03-26"],
        capabilities:{tools:{},resources:{},extensions:{"io.modelcontextprotocol/skills":{}}},
        instructions:guidance.instructions + " The server also offers skill://otzaria-research/SKILL.md.",
        _meta:{"io.modelcontextprotocol/serverInfo":{name:"otzaria-mcp-server",version:"0.2.0"}}});
    case "skills/list":
      if (params?.cursor) return rpcError(id,-32602,"Invalid cursor");
      return rpc(id,{...cache,skills:[await skillEntry]});
    case "skills/get":
      if (params?.uri !== skillUri) return rpcError(id,-32602,"Unknown skill URI");
      return rpc(id,{...cache,skill:await skillEntry});
    case "resources/list":
      if (params?.cursor) return rpcError(id,-32602,"Invalid cursor");
      return rpc(id,{...cache,resources:[{uri:skillUri,name:skillFrontmatter.name,
        description:skillFrontmatter.description,mimeType:"text/markdown",size:skillBytes.byteLength}]});
    case "resources/templates/list":
      if (params?.cursor) return rpcError(id,-32602,"Invalid cursor");
      return rpc(id,{...cache,resourceTemplates:[]});
    case "resources/read":
      if (params?.uri !== skillUri) return rpcError(id,-32602,"Unknown resource URI");
      return rpc(id,{...cache,contents:[{uri:skillUri,mimeType:"text/markdown",text:skillText}]});
    case "ping": return rpc(id,{resultType:"complete"});
    case "tools/list":
    case "tools/call": {
      if (method==="tools/list" && params?.cursor) return rpcError(id,-32602,"Invalid cursor");
      try {
        const upstream=await env[record.binding].fetch(new Request("http://localhost:8787/mcp",{
          method:"POST",headers:{"Content-Type":"application/json",Accept:"application/json",Authorization:"Bearer " + token},
          body:JSON.stringify(message)
        }));
        if (!upstream.ok) return upstream;
        const enhanced=await enrichMetadata(method,upstream);
        const data=await enhanced.json();
        if (data.result) {
          data.result.resultType="complete";
          if (method==="tools/list") { data.result.ttlMs=300000; data.result.cacheScope="private"; }
        }
        return json(data);
      } catch { return json({error:"Personal tunnel unavailable"},503); }
    }
    default: return rpcError(id,-32601,"Method not found",404);
  }
}

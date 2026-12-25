// The deployment replaces this marker with encrypted, administrator-generated records.
const records = __ROUTES__;
const guidance = __CHAT_GUIDANCE__;
const byMcp = new Map(Object.values(records).map(r => [r.mcpHash, r]));
const encoder = new TextEncoder();
const hex = bytes => [...new Uint8Array(bytes)].map(b => b.toString(16).padStart(2, "0")).join("");
const hash = async s => hex(await crypto.subtle.digest("SHA-256", encoder.encode(s)));
const decode = s => Uint8Array.from(atob(s), c => c.charCodeAt(0));
const json = (value, status = 200) => Response.json(value, {status, headers: {"Cache-Control":"no-store"}});
__SKILLS_ADAPTER__
// Only modify protocol metadata. Tool calls and their results pass through unchanged.
async function metadataMethod(request) {
  if (request.method !== "POST" || !request.body) return null;
  const length = Number(request.headers.get("Content-Length"));
  if (length > 8192) return null;
  try {
    const reader = request.clone().body.getReader(), chunks = [];
    let size = 0;
    while (true) {
      const {done,value} = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 8192) { void reader.cancel(); return null; }
      chunks.push(value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk,offset); offset += chunk.byteLength; }
    const method = JSON.parse(new TextDecoder().decode(bytes)).method;
    return method === "initialize" || method === "tools/list" ? method : null;
  } catch { return null; }
}
async function enrichMetadata(method, response) {
  if (!method || !response.ok ||
      !response.headers.get("Content-Type")?.includes("application/json")) return response;
  try {
    const data = await response.clone().json();
    if (!data.result) return response;
    if (method === "initialize") data.result.instructions = guidance.instructions;
    else if (Array.isArray(data.result.tools)) {
      for (const tool of data.result.tools) {
        if (Object.hasOwn(guidance.descriptions, tool.name)) {
          tool.description = guidance.descriptions[tool.name];
          tool.annotations = {...tool.annotations, readOnlyHint:true};
        }
      }
    } else return response;
    const headers = new Headers(response.headers);
    for (const name of ["Content-Length","Content-Encoding","ETag"]) headers.delete(name);
    return new Response(JSON.stringify(data),{status:response.status,headers});
  } catch { return response; }
}
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.search) return json({error:"Not found"}, 404);
    const auth = /^Bearer ([a-f0-9]{64})$/.exec(request.headers.get("Authorization") || "");
    if (url.pathname === "/activate" && request.method === "POST") {
      if (!auth) return json({error:"Unauthorized"}, 401);
      const code = auth[1], record = records[await hash(code)];
      if (!record) return json({error:"Unauthorized"}, 401);
      try {
        const key = await crypto.subtle.importKey("raw", await crypto.subtle.digest("SHA-256", encoder.encode("otzaria-activation:" + code)), "AES-GCM", false, ["decrypt"]);
        const plain = await crypto.subtle.decrypt({name:"AES-GCM", iv:decode(record.iv)}, key, decode(record.data));
        return json({tunnel:new TextDecoder().decode(plain), mcp:await hash("otzaria-mcp:" + code)});
      } catch { return json({error:"Activation unavailable"}, 503); }
    }
    const path = /^\/mcp(?:\/([a-f0-9]{64}))?$/.exec(url.pathname);
    if (!path || !["GET","POST"].includes(request.method)) return json({error:"Not found"}, 404);
    const token = path[1] || auth?.[1];
    if (!token) return json({error:"Unauthorized"}, 401);
    const record = byMcp.get(await hash(token));
    if (!record || !env[record.binding]) return json({error:"Unauthorized"}, 401);
    if (request.method === "POST" && request.headers.get("MCP-Protocol-Version") === "2026-07-28")
      return modernRequest(request,env,record,token);
    const headers = new Headers();
    for (const name of ["Accept","Content-Type","Mcp-Session-Id","Mcp-Protocol-Version"]) {
      const value = request.headers.get(name);
      if (value) headers.set(name,value);
    }
    headers.set("Authorization","Bearer " + token);
    try {
      const method = await metadataMethod(request);
      const upstream = new Request("http://localhost:8787/mcp", {
        method:request.method, headers, body:request.method === "POST" ? request.body : undefined, redirect:"manual"
      });
      const raw = await env[record.binding].fetch(upstream);
      const response = await enrichMetadata(method, raw);
      if (response.status >= 300 && response.status < 400) return json({error:"Redirect rejected"}, 502);
      const out = new Headers(response.headers); out.set("Cache-Control","no-store");
      return new Response(response.body,{status:response.status,headers:out});
    } catch { return json({error:"Personal tunnel unavailable"}, 503); }
  }
};

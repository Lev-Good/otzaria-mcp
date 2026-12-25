import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash, webcrypto} from "node:crypto";
globalThis.crypto ??= webcrypto;
// Node requires duplex for streaming request bodies, unlike the Workers runtime.
const NativeRequest = globalThis.Request;
globalThis.Request = class extends NativeRequest {
  constructor(input, init) { super(input,init ? {...init,duplex:"half"} : init); }
};
const hash = s => createHash("sha256").update(s).digest("hex");
const token = "a".repeat(64);
const template = await readFile(new URL("./shared-worker.js",import.meta.url),"utf8");
const guidance = JSON.parse(await readFile(new URL("./chat-guidance.json",import.meta.url),"utf8"));
const adapter = await readFile(new URL("./skills-adapter.js",import.meta.url),"utf8");
const skill = await readFile(new URL("../skills/otzaria-research/SKILL.md",import.meta.url),"utf8");
const source = template.replace("__ROUTES__",JSON.stringify({[hash("code")]:{binding:"F001",mcpHash:hash(token)}}))
  .replace("__CHAT_GUIDANCE__",JSON.stringify(guidance)).replace("__SKILLS_ADAPTER__",adapter).replace("__SKILL_TEXT__",JSON.stringify(skill));
const {default:worker} = await import("data:text/javascript;base64," + Buffer.from(source).toString("base64"));
const env = {F001:{async fetch(request) {
  const body = await request.json();
  const result = body.method === "initialize" ? {protocolVersion:"2025-03-26"} :
    body.method === "tools/list" ? {tools:["search_otzaria","list_books","get_book_toc","get_text","get_library_status"].map(name=>({name,description:"old"}))} :
    {unchanged:true};
  return Response.json({jsonrpc:"2.0",id:body.id,result});
}}};
async function call(method) {
  const response = await worker.fetch(new Request("https://example.test/mcp/"+token,{
    method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({jsonrpc:"2.0",id:1,method})
  }),env);
  return response.json();
}
assert.equal((await call("initialize")).result.instructions,guidance.instructions);
const tools = (await call("tools/list")).result.tools;
assert.equal(tools.length,5);
for (const tool of tools) {
  assert.equal(tool.description,guidance.descriptions[tool.name]);
  assert.equal(tool.annotations.readOnlyHint,true);
}
assert.deepEqual((await call("tools/call")).result,{unchanged:true});
const denied = await worker.fetch(new Request("https://example.test/mcp/"+"b".repeat(64),{method:"POST",body:"{}"}),env);
assert.equal(denied.status,401);
async function modern(method, params={}, name) {
  const meta={"io.modelcontextprotocol/protocolVersion":"2026-07-28",
    "io.modelcontextprotocol/clientInfo":{name:"test",version:"1"},
    "io.modelcontextprotocol/clientCapabilities":{}};
  const headers={"Content-Type":"application/json","MCP-Protocol-Version":"2026-07-28","Mcp-Method":method};
  if (name) headers["Mcp-Name"]=name;
  const response=await worker.fetch(new Request("https://example.test/mcp/"+token,{
    method:"POST",headers,body:JSON.stringify({jsonrpc:"2.0",id:7,method,params:{...params,_meta:meta}})
  }),env);
  return {status:response.status,body:await response.json()};
}
const discovery=await modern("server/discover");
assert.ok(discovery.body.result.capabilities.extensions["io.modelcontextprotocol/skills"]);
const listing=await modern("skills/list");
const entry=listing.body.result.skills[0];
assert.equal(entry.resources[0].digest,"sha256:"+hash(skill));
assert.equal(entry.resources[0].size,Buffer.byteLength(skill));
assert.deepEqual((await modern("skills/get",{uri:entry.uri})).body.result.skill,entry);
const read=await modern("resources/read",{uri:entry.uri},entry.uri);
assert.equal(read.body.result.contents[0].text,skill);
assert.equal((await modern("resources/read",{uri:"skill://unknown/SKILL.md"},"skill://unknown/SKILL.md")).body.error.code,-32602);
assert.equal((await modern("resources/read",{uri:entry.uri},"wrong")).status,400);
assert.equal((await modern("tools/list")).body.result.tools.length,5);
assert.equal((await modern("tools/call",{name:"search_otzaria",arguments:{query:"test"}},"search_otzaria")).body.result.resultType,"complete");
console.log("Metadata, passthrough and authentication tests passed.");

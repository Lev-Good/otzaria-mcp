import test from "node:test";
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash, webcrypto, randomBytes} from "node:crypto";
globalThis.crypto ??= webcrypto;
const NativeRequest=globalThis.Request;
globalThis.Request=class extends NativeRequest {
  constructor(input,init) { super(input,init ? {...init,duplex:"half"} : init); }
};
const hash = s => createHash("sha256").update(s).digest("hex");
const codeA="1".repeat(64), codeB="2".repeat(64);
const mcp = code => hash("otzaria-mcp:" + code);
async function record(code,binding) {
  const iv=randomBytes(12);
  const key=await crypto.subtle.importKey("raw",Buffer.from(hash("otzaria-activation:"+code),"hex"),"AES-GCM",false,["encrypt"]);
  const encrypted=await crypto.subtle.encrypt({name:"AES-GCM",iv},key,Buffer.from("test-tunnel-"+binding));
  return [hash(code),{binding,mcpHash:hash(mcp(code)),iv:iv.toString("base64"),data:Buffer.from(encrypted).toString("base64")}];
}
const records=Object.fromEntries(await Promise.all([record(codeA,"F001"),record(codeB,"F002")]));
const read = p => readFile(new URL(p,import.meta.url),"utf8");
const source=(await read("./shared-worker.js"))
  .replace("__ROUTES__",JSON.stringify(records))
  .replace("__CHAT_GUIDANCE__",await read("./chat-guidance.json"))
  .replace("__SKILLS_ADAPTER__",await read("./skills-adapter.js"))
  .replace("__SKILL_TEXT__",JSON.stringify(await read("../skills/otzaria-research/SKILL.md")));
const {default:worker}=await import("data:text/javascript;base64,"+Buffer.from(source).toString("base64"));
const env=Object.fromEntries(["F001","F002"].map(binding=>[binding,{async fetch(req) {
  const body=await req.json();
  if(req.headers.get("Authorization")!=="Bearer "+mcp(binding==="F001"?codeA:codeB))
    return new Response("wrong tenant",{status:401});
  return Response.json({jsonrpc:"2.0",id:body.id,result:body.method==="tools/list"
    ? {tools:[{name:"get_text",inputSchema:{type:"object"}}]} : {binding}});
}}]));
const base="https://test.invalid";
const fetch=(path,init={})=>worker.fetch(new Request(base+path,init),env);
test("activation decrypts only the matching code",async()=>{
  const res=await fetch("/activate",{method:"POST",headers:{Authorization:"Bearer "+codeA}});
  assert.equal(res.status,200);
  assert.deepEqual(await res.json(),{tunnel:"test-tunnel-F001",mcp:mcp(codeA)});
  assert.equal((await fetch("/activate",{method:"POST",headers:{Authorization:"Bearer "+"3".repeat(64)}})).status,401);
  assert.equal((await fetch("/activate?x=1",{method:"POST"})).status,404);
  const broken=structuredClone(records);
  broken[hash(codeB)].data=Buffer.alloc(32).toString("base64");
  const brokenSource=source.replace(JSON.stringify(records),JSON.stringify(broken));
  const {default:brokenWorker}=await import("data:text/javascript;base64,"+Buffer.from(brokenSource).toString("base64"));
  const rejected=await brokenWorker.fetch(new Request(base+"/activate",{method:"POST",headers:{Authorization:"Bearer "+codeB}}),env);
  assert.equal(rejected.status,503);
});
test("legacy calls route to the correct personal service",async()=>{
  for(const [code,binding] of [[codeA,"F001"],[codeB,"F002"]]) {
    const res=await fetch("/mcp/"+mcp(code),{method:"POST",headers:{"Content-Type":"application/json"},
      body:JSON.stringify({jsonrpc:"2.0",id:1,method:"tools/call",params:{name:"get_text"}})});
    assert.equal((await res.json()).result.binding,binding);
  }
  assert.equal((await fetch("/mcp/"+codeA)).status,401);
  assert.equal((await fetch("/mcp?token="+mcp(codeA))).status,404);
});
function modern(method,params={},name,headers={}) {
  return fetch("/mcp/"+mcp(codeA),{method:"POST",headers:{
    "Content-Type":"application/json","MCP-Protocol-Version":"2026-07-28","Mcp-Method":method,
    ...(name?{"Mcp-Name":name}:{}),...headers
  },body:JSON.stringify({jsonrpc:"2.0",id:2,method,params:{...params,
    _meta:{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}})});
}
test("modern discovery, skill integrity and tool calls",async()=>{
  assert.ok((await (await modern("server/discover")).json()).result.capabilities.tools);
  const entry=(await (await modern("skills/list")).json()).result.skills[0];
  const body=await (await modern("resources/read",{uri:entry.uri},entry.uri)).json();
  assert.equal(entry.resources[0].digest,"sha256:"+hash(body.result.contents[0].text));
  const result=await (await modern("tools/call",{name:"get_text"},"get_text")).json();
  assert.equal(result.result.binding,"F001");
  assert.equal(result.result.resultType,"complete");
});
test("invalid modern requests fail before upstream",async()=>{
  assert.equal((await modern("tools/call",{name:"get_text"},"wrong")).status,400);
  assert.equal((await modern("tools/list",{},undefined,{"Mcp-Method":"wrong"})).status,400);
  assert.equal((await (await modern("resources/read",{uri:"unknown"},"unknown")).json()).error.code,-32602);
  assert.equal((await modern("tools/list",{cursor:"bad"})).status,200);
  const oversized=await fetch("/mcp/"+mcp(codeA),{method:"POST",headers:{
    "MCP-Protocol-Version":"2026-07-28"} ,body:"x".repeat(1048577)});
  assert.equal(oversized.status,413);
});
test("unavailable personal service returns 503",async()=>{
  const response=await worker.fetch(new Request(base+"/mcp/"+mcp(codeA),{method:"POST",
    headers:{"MCP-Protocol-Version":"2026-07-28","Mcp-Method":"tools/list"},
    body:JSON.stringify({jsonrpc:"2.0",id:1,method:"tools/list",
      params:{_meta:{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}})}),
    {F001:{async fetch(){throw new Error("offline");}}});
  assert.equal(response.status,503);
});

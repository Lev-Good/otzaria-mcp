import test from "node:test";
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash,webcrypto} from "node:crypto";
globalThis.crypto ??= webcrypto;
const NativeRequest=globalThis.Request;
globalThis.Request=class extends NativeRequest {
  constructor(input,init) { super(input,init ? {...init,duplex:"half"} : init); }
};
const hash=s=>createHash("sha256").update(s).digest("hex");
const read=p=>readFile(new URL(p,import.meta.url),"utf8");
const token="a".repeat(64);
const source=(await read("./personal-worker.js"))
  .replace("__KEY_HASH__",JSON.stringify(hash(token)))
  .replace("__GUIDANCE__",await read("./chat-guidance.json"))
  .replace("__SKILLS_ADAPTER__",await read("./skills-adapter.js"))
  .replace("__SKILL_TEXT__",JSON.stringify(await read("../skills/otzaria-research/SKILL.md")));
const {default:worker}=await import("data:text/javascript;base64,"+Buffer.from(source).toString("base64"));
const env={ORIGIN:{async fetch(req) {
  assert.equal(req.headers.get("Authorization"),"Bearer "+token);
  const body=await req.json();
  return Response.json({jsonrpc:"2.0",id:body.id,result:body.method==="tools/list"
    ? {tools:[{name:"get_text",inputSchema:{type:"object"}}]} : {ok:true}});
}}};
async function call(method,params={},modern=false,name) {
  const headers={"Content-Type":"application/json"};
  if(modern) {
    headers["MCP-Protocol-Version"]="2026-07-28"; headers["Mcp-Method"]=method;
    if(name) headers["Mcp-Name"]=name;
    params={...params,_meta:{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}};
  }
  return worker.fetch(new Request("https://test.invalid/mcp/"+token,{method:"POST",headers,
    body:JSON.stringify({jsonrpc:"2.0",id:1,method,params})}),env);
}
test("personal worker rejects invalid access",async()=>{
  assert.equal((await worker.fetch(new Request("https://test.invalid/mcp/"+"b".repeat(64),{method:"POST"}),env)).status,401);
  assert.equal((await worker.fetch(new Request("https://test.invalid/other",{method:"POST"}),env)).status,404);
});
test("personal worker forwards legacy and modern requests",async()=>{
  assert.equal((await (await call("initialize")).json()).result.ok,true);
  const list=await (await call("tools/list",{},true)).json();
  assert.equal(list.result.tools[0].name,"get_text");
  assert.equal(list.result.resultType,"complete");
  const result=await (await call("tools/call",{name:"get_text",arguments:{book_id:1}},true,"get_text")).json();
  assert.equal(result.result.ok,true);
});
test("personal worker provides skill and validates headers",async()=>{
  const list=await (await call("skills/list",{},true)).json();
  const uri=list.result.skills[0].uri;
  const read=await (await call("resources/read",{uri},true,uri)).json();
  assert.equal(list.result.skills[0].resources[0].digest,"sha256:"+hash(read.result.contents[0].text));
  assert.equal((await call("tools/call",{name:"get_text"},true,"wrong")).status,400);
});

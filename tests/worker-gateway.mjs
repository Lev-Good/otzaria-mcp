// Local integration test. Credentials are supplied by the parent process only.
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createHash, webcrypto} from "node:crypto";
globalThis.crypto ??= webcrypto;
const NativeRequest=globalThis.Request;
globalThis.Request=class extends NativeRequest {
  constructor(input,init) { super(input,init ? {...init,duplex:"half"} : init); }
};
const token=process.env.TEST_GATEWAY_TOKEN, port=process.env.TEST_GATEWAY_PORT;
if(!token || !port) throw new Error("Missing local test configuration");
const hash=s=>createHash("sha256").update(s).digest("hex");
const read=p=>readFile(new URL(p,import.meta.url),"utf8");
const source=(await read("../installer/shared-worker.js"))
  .replace("__ROUTES__",JSON.stringify({fixture:{binding:"F001",mcpHash:hash(token)}}))
  .replace("__CHAT_GUIDANCE__",await read("../installer/chat-guidance.json"))
  .replace("__SKILLS_ADAPTER__",await read("../installer/skills-adapter.js"))
  .replace("__SKILL_TEXT__",JSON.stringify(await read("../skills/otzaria-research/SKILL.md")));
const {default:worker}=await import("data:text/javascript;base64,"+Buffer.from(source).toString("base64"));
const env={F001:{async fetch(request) {
  const body=request.method==="POST" ? await request.arrayBuffer() : undefined;
  return fetch("http://127.0.0.1:"+port+"/mcp",{method:request.method,headers:request.headers,body});
}}};
async function call(method,params={},modern=false,name) {
  const headers={"Content-Type":"application/json"};
  if(modern) {
    headers["MCP-Protocol-Version"]="2026-07-28";
    headers["Mcp-Method"]=method;
    if(name) headers["Mcp-Name"]=name;
    params={...params,_meta:{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}};
  }
  const response=await worker.fetch(new Request("https://local.invalid/mcp/"+token,{
    method:"POST",headers,body:JSON.stringify({jsonrpc:"2.0",id:1,method,params})
  }),env);
  assert.equal(response.status,200);
  const data=await response.json();
  assert.equal(data.error,undefined);
  return data.result;
}
assert.equal((await call("initialize")).protocolVersion,"2025-03-26");
assert.equal((await call("tools/list")).tools.length,18);
assert.equal((await call("tools/list",{},true)).tools.length,18);
const legacy=await call("tools/call",{name:"search_otzaria",arguments:{query:"שבת",limit:2}});
assert.equal(legacy.structuredContent.count,2);
const modern=await call("tools/call",{name:"full_text_search",arguments:{query:"שבת",limit:2}},true,"full_text_search");
assert.equal(modern.resultType,"complete");
assert.equal(modern.isError,false);
const skills=await call("skills/list",{},true);
const skill=await call("resources/read",{uri:skills.skills[0].uri},true,skills.skills[0].uri);
assert.equal(skills.skills[0].resources[0].digest,"sha256:"+hash(skill.contents[0].text));
const personalSource=(await read("../installer/personal-worker.js"))
  .replace("__KEY_HASH__",JSON.stringify(hash(token)))
  .replace("__GUIDANCE__",await read("../installer/chat-guidance.json"))
  .replace("__SKILLS_ADAPTER__",await read("../installer/skills-adapter.js"))
  .replace("__SKILL_TEXT__",JSON.stringify(await read("../skills/otzaria-research/SKILL.md")));
const {default:personal}=await import("data:text/javascript;base64,"+Buffer.from(personalSource).toString("base64"));
const personalEnv={ORIGIN:env.F001};
const personalResponse=await personal.fetch(new Request("https://personal.invalid/mcp/"+token,{
  method:"POST",headers:{"Content-Type":"application/json","MCP-Protocol-Version":"2026-07-28","Mcp-Method":"tools/list"},
  body:JSON.stringify({jsonrpc:"2.0",id:3,method:"tools/list",params:{_meta:{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}})
}),personalEnv);
assert.equal(personalResponse.status,200);
assert.equal((await personalResponse.json()).result.tools.length,18);
console.log("Local shared and personal Workers → gateway → official engine integration passed");

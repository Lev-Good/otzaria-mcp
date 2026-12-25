import test from "node:test";
import assert from "node:assert/strict";
import worker from "./worker.js";
import { createHash } from "node:crypto";

const tokenA = "a".repeat(64);
const tokenB = "b".repeat(64);
const hash = s => createHash("sha256").update(s).digest("hex");
const env = {
  ROUTES: JSON.stringify({ [hash(tokenA)]: "A", [hash(tokenB)]: "B" }),
  A: { fetch: async request => new Response("A:" + request.headers.get("Authorization")) },
  B: { fetch: async request => new Response("B:" + request.headers.get("Authorization")) }
};
test("each token selects its own service", async () => {
  const a = await worker.fetch(new Request("https://example.test/mcp", {method:"POST",headers:{Authorization:"Bearer " + tokenA}}), env);
  assert.equal(await a.text(), "A:Bearer " + tokenA);
  const b = await worker.fetch(new Request("https://example.test/mcp/" + tokenB), env);
  assert.equal(await b.text(), "B:Bearer " + tokenB);
});
test("unknown credentials and paths are rejected", async () => {
  assert.equal((await worker.fetch(new Request("https://example.test/mcp"), env)).status, 401);
  assert.equal((await worker.fetch(new Request("https://example.test/mcp/" + "c".repeat(64)), env)).status, 401);
  assert.equal((await worker.fetch(new Request("https://example.test/api/status"), env)).status, 404);
  assert.equal((await worker.fetch(new Request("https://example.test/mcp?token=x"), env)).status, 404);
});

// ROUTES is a Cloudflare binding containing SHA-256(token) -> VPC binding name.
// Only fixed, administrator-provisioned VPC bindings may be selected.
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = /^\/mcp(?:\/([a-f0-9]{64}))?$/.exec(url.pathname);
    if (!path || url.search || !["GET", "POST"].includes(request.method)) {
      return new Response("Not found", { status: 404 });
    }
    const auth = request.headers.get("Authorization") || "";
    const bearer = /^Bearer ([a-f0-9]{64})$/i.exec(auth);
    const token = path[1] || bearer?.[1];
    if (!token) return new Response("Unauthorized", { status: 401 });
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
    const hash = [...new Uint8Array(digest)].map(b => b.toString(16).padStart(2, "0")).join("");
    let routes;
    try { routes = JSON.parse(env.ROUTES); } catch { return new Response("Unavailable", { status: 503 }); }
    const binding = Object.hasOwn(routes, hash) ? routes[hash] : null;
    if (!binding || !env[binding]) return new Response("Unauthorized", { status: 401 });
    const headers = new Headers();
    for (const name of ["Accept", "Content-Type", "Mcp-Session-Id", "Mcp-Protocol-Version"]) {
      const value = request.headers.get(name);
      if (value) headers.set(name, value);
    }
    headers.set("Authorization", "Bearer " + token);
    try {
      const upstream = new Request("http://localhost:8787/mcp", {
        method: request.method, headers,
        body: request.method === "POST" ? request.body : undefined,
        redirect: "manual"
      });
      const response = await env[binding].fetch(upstream);
      if (response.status >= 300 && response.status < 400) return new Response("Redirect rejected", { status: 502 });
      const out = new Headers(response.headers);
      out.set("Cache-Control", "no-store");
      return new Response(response.body, { status: response.status, headers: out });
    } catch {
      return new Response("Personal tunnel unavailable", { status: 503 });
    }
  }
};

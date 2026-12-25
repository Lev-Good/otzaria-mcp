# 7. חיבור ל-Claude ול-ChatGPT

## Claude (claude.ai)

1. Settings → Connectors → Add custom connector.
2. הדבק את ה-MCP URL (from ACTIVE_URL.txt / clipboard): `https://<tunnel>.trycloudflare.com/mcp`.
3. Set Authorization header: `Bearer <token>` (from ACTIVE_URL.txt).
4. Auth: No sign-in.
5. Keep the window open.

**הערות:**
- Connectors available on supported plans.
- URL changes each run → re-add or update.
- Backup (no header support): `https://<tunnel>.trycloudflare.com/mcp/<token>`.

## ChatGPT (chatgpt.com)

**Option A — MCP server (preferred):**
1. Plugins → + → Add custom MCP server.
2. הדבק את ה-MCP URL.
3. Set Authorization header: `Bearer <token>`.
4. Auth: No auth.
5. Worked on a regular account (not only Business/Enterprise).

**Option B — Custom Actions (REST):**
1. Create GPT → Actions → import from URL: `https://<tunnel>.trycloudflare.com/openapi.json`.
2. Auth: Bearer token (paste token).
3. Uses `/api/*` endpoints.
4. Earlier error "שירות הדרוש ליצירת האפליקציה אינו זמין באופן זמני" resolved itself.

## מגבלות שגילינו

- Tunnel URL changes every run → must re-paste each session.
- claude.ai requires the server window open (tunnel dies when closed).
- NetFree/Etrog may block QUIC → use http2 (default in kit).
- GPT Custom Actions may be temporarily unavailable; retry later or use MCP path.

## שגיאות נפוצות

| שגיאה | סיבה | פתרון |
|-------|------|--------|
| 401 Unauthorized | טוקן שגוי/חסר | בדוק token in header/path |
| Tunnel not connecting | NetFree blocks QUIC | fix-certs.cmd; TUNNEL_PROTOCOL=http2 |
| Server not healthy | binary missing / port in use | rebuild; check port 8787 |
| URL changed | new run | re-paste from ACTIVE_URL.txt |
| SSE unknown sessionId | stale session | reconnect |

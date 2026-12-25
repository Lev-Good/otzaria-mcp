# 3. אדריכלות

## רכיבים

```
┌─────────────┐      HTTPS tunnel       ┌──────────────────┐
│ claude.ai / │ ─────────────────────►  │ cloudflared.exe  │
│ chatgpt.com │                          │ (http2/auto)     │
└─────────────┘                          └────────┬─────────┘
                                                  │
                                                  ▼
                                          ┌───────────────┐
                                          │ otzaria-mcp   │ 127.0.0.1:8787 (axum)
                                          │ (Rust)        │
                                          └───────┬───────┘
                                                  │ read-only
                                                  ▼
                                          ┌───────────────┐
                                          │ C:\ProgramData│
                                          │ \otzaria      │
                                          │ seforim.db +  │
                                          │ index (Tantivy│
                                          │ 0.26 Schema10)│
                                          └───────────────┘
```

## תהליכים

1. `otzaria-mcp.exe` — שרת HTTP (axum) על 127.0.0.1:8787. פותח seforim.db + Tantivy index ב-read-only.
2. `cloudflared.exe` — מנהרה ציבורית (quick tunnel) מ-HTTPS ציבורי ל-127.0.0.1:8787.
3. `start.cmd`/`start.ps1` — מפעיל את שניהם, ממתין ל-/health, קורא URL מ-tunnel.log, שומר ACTIVE_URL.txt, מעתיק ללוח.

## פורטים

- **8787** — פורט ברירת המחדל של שרת MCP (env PORT). axum bind на 127.0.0.1 only.
- **8765** — פורט использованный в старой версии (Documents\Otzaria-MCP, tiny_http). Не используется в текущей.
- Cloudflare tunnel — HTTPS на 443 (внешний).

## זרימת בקשה (MCP)

1. Client POST `/mcp` (or `/mcp/{token}`) with JSON-RPC body.
2. `is_authorized` checks: path token / Bearer / x-api-key / query token. Constant-time compare. If fail → 401.
3. `handle_jsonrpc`: initialize / ping / tools/list / tools/call.
4. tools/call → `call_mcp_tool` → library search/db → JSON result wrapped in MCP content.

## מצבי התחברות (transports)

- **Streamable HTTP** (modern): `POST /mcp`, `GET /mcp` (info). Used by claude.ai Connectors and ChatGPT MCP.
- **Path-token variant**: `/mcp/{token}` (for clients that can't send headers).
- **Legacy SSE**: `GET /sse`, `GET /sse/{token}`, `POST /messages`, `POST /messages/{token}` with sessionId.
- **REST mirror** (ChatGPT Custom Actions): `/api/status`, `/api/search`, `/api/books`, `/api/toc`, `/api/text`.
- **OpenAPI**: `GET /openapi.json` (schema for GPT Actions).
- **Health**: `GET /health` (no auth).
- **CORS**: Any origin/method/header (tower-http).

## אימות (auth)

- Token from env `MCP_AUTH_TOKEN` (≥16 chars). Loaded from `.env` via dotenvy.
- Methods: Authorization: Bearer, x-api-key, query `?token=`, path `/mcp/{token}`.
- Constant-time compare (subtle::ConstantTimeEq) to avoid timing attacks.
- All endpoints except /health require token.

## state

- `AppState`: library (Arc), tokens (Arc<Vec<TokenEntry>>, multi-token), public_url (optional, for OpenAPI server URL), default_limit (1-50), sse_sessions (HashMap sessionId → mpsc sender).
- Library opened once at startup; Tantivy reader ReloadPolicy::Manual.
- Index watcher: background task every 5s checks mtime of index files; if changed, reloads Tantivy index in-process (no manual restart). If reload fails, error stored in status.
- Auth: multiple tokens supported (tokens.txt); any valid token grants access.

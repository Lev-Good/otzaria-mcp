# 5. אבטחה

## טוקן (multi-token)

- Sources: `tokens.txt` (one per line: `token [name]`) and/or env `MCP_AUTH_TOKEN` (becomes "default").
- Multiple tokens can be active simultaneously; revoke one without affecting others.
- Manage via `kit\tokens.cmd` (list/new/revoke).
- Source (legacy): env `MCP_AUTH_TOKEN` (loaded from `.env`).
- Minimum length: 16 chars (server refuses to start otherwise).
- Auto-generated in kit: 28 chars from safe alphabet (no ambiguous chars).
- Compare: constant-time (subtle::ConstantTimeEq) to avoid timing attacks.
- Wrong/missing token → HTTP 401 `{ error: "Unauthorized: valid MCP token required" }`.

## איפה נשמר

- **kit:** `C:\otzaria-mcp\kit\.env` (MCP_AUTH_TOKEN=...).
- **project root (dev):** `C:\otzaria-mcp\.env`.
- **old kit (legacy):** `%LOCALAPPDATA%\OtzariaMCP\token.txt` (not used by current kit).
- **ACTIVE_URL.txt:** contains token too — do not share.

## שיטות אימות (4 options)

1. Path: `/mcp/{token}` (or `/sse/{token}`, `/messages/{token}`).
2. Header: `Authorization: Bearer {token}` (or `bearer`).
3. Header: `x-api-key: {token}`.
4. Query: `?token={token}`.

## מה חשוף ומה לא

- **חשוף (read-only):** search, list books, TOC, text lines, status. No write/delete.
- **לא חשוף:** seforim.db itself, file system, any write operation.
- **לא authenticated:** only `/health` (returns status ok, no data).
- **CORS:** Any origin (needed for web clients). Token still required.

## המלצות

- אל תשתף את `.env`, `ACTIVE_URL.txt`, או את הטוקן.
- אם הטוקן דלף: החלף את `MCP_AUTH_TOKEN` ב-`.env` והפעל מחדש.
- השתמש ב-HTTPS (tunnel) — niemals HTTP ציבורי прямой.
- אל תפתח את הפורט 8787 ל-0.0.0.0 (server binds 127.0.0.1 only).
- NetFree/Etrog: הפעל fix-certs.cmd כמנהל פעם ראשונה.
- Keep the window open; closing stops server + tunnel.
- For production: use named tunnel + domain + proper auth (not quick tunnel).

## מה לא

- אין rate limiting.
- אין audit log.
- אין multi-user / per-user tokens.
- אין encryption at rest (data is local; tunnel is HTTPS).
- Token in URL path may appear in logs/proxies — prefer Bearer header when possible.

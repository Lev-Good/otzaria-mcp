# 2. היסטוריה: גרסאות, ניסיונות וכשלונות

## גרסה 1: ניסיון עם Python (tantivy-py) — נ discart

- **מה נבנה:** סקריפט Python שמשתמש ב-`tantivy-py` לקריאת האינדקס.
- **מה קרה:** `tantivy-py` **לא תומך** ב-zstd-compression. האינדקס של אוצריא דחוס ב-zstd, לכן Python לא יכל לקרוא את התוכן (textStored) ולא decompress.
- **תוצאה:** נ discart. לא ניתן להשתמש ב-Python לקריאת האינדקס הקיים.

## גרסה 2: קורא Rust עם tantivy 0.27 — לא עבד

- **מה נבנה:** פרויקט Rust (`Documents\Otzaria-MCP\rust-reader`) עם tantivy 0.27 + zstd-compression, שרת MCP עם טוקן על פורט 8765 (tiny_http), 3 כלים.
- **תקלה:** שגיאת קומפילציה של `TopDocs` — ב-tantivy 0.27 ה-API של `TopDocs::with_limit` השתנה; required `.order_by_score()`. תוקן בהחלפת `&TopDocs::with_limit(3)` ל-`&TopDocs::with_limit(3).order_by_score()`.
- **תקלה נוספת:** `use tantivy::schema::IndexRecordOption` → needed also `Value`.
- **תקלה נוספת:** NetFree/Etrog חוסם גישה ל-cargo registry → needed CA bundle + CARGO_HTTP_CAINFO + CARGO_HTTP_CHECK_REVOKE=false.
- **但是:** tantivy 0.27 לא תאם את האינדקס (Schema 10 built with tantivy 0.26). פתיחת האינדקס נכשלה / schema mismatch.
- **תוצאה:** נ discart tantivy 0.27. המעבר ל-0.26.

## גרסה 3: C:\otzaria-mcp (v0.2.0) — מה ש עובד היום

- **מה נבנה:** שרת Rust עם axum 0.7, tantivy 0.26 (zstd-compression), rusqlite 0.32 (bundled), 5 כלים, REST + OpenAPI + SSE + Streamable HTTP.
- ** pourquoi axum ולא tiny_http:** תמיכה ב-Streamable HTTP (MCP 2025-03-26) needed for claude.ai/chatgpt.com web.
- **修正 TopDocs:** `TopDocs::with_limit(fetch_limit).order_by_score()` (tantivy 0.26).
- **Hydration:** טקסט נקרא מה-Tantivy (textStored) או hydrate מ-seforim.db via zstd_dict when empty.
- **Token:** length ≥ 16, constant-time compare (subtle), 401 on failure.
- **Port:** 8787 (default).

## אריזה (Packaging) — מה done

- **Documents\Otzaria-MCP** (tiny_http, 3 tools) had удоб packaging: auto-token, single start.cmd, bundled cloudflared, clean start/stop, shareable ZIP. **Decision:** keep C:\otzaria-mcp server logic, port only the packaging.
- Created `C:\otzaria-mcp\kit\`: copied `otzaria-mcp-server.exe` → `kit\otzaria-mcp.exe` (14MB), copied `cloudflared.exe` (54MB), certs, plus `start.cmd`/`start.ps1`, `fix-certs.cmd`/`fix-certs.ps1`, README.txt.
- Token auto-generated (28 chars) into `kit\.env` on first run.
- ZIP: `C:\otzaria-mcp\Otzaria-MCP-kit.zip` (24MB), contains only kit contents (no .env/token/log).
- **NetFree blocked QUIC** → cloudflared fell back to http2 automatically (handled in start.ps1 with fallback to auto/quic).

## ניקוי (Cleanup) — what was deleted

- `Documents\Otzaria-MCP` (398MB) — old version.
- `C:\otzaria-mcp\target` (1017MB) — build artifacts.
- `C:\otzaria-mcp\toolchain` (950MB) — MinGW toolchain.
- Root intermediate files: `ACTIVE_URL.txt`, `tunnel.log`.
- Temp files: `/c/temp/listproc.ps1`, `/tmp/kit-run.log`.
- Freed ~2.4GB. Final project size 145MB.

## מה נשמר

- Source code (`src\`), `Cargo.toml`, `Cargo.lock`.
- Scripts (`scripts\`).
- Certs (`certs\`).
- `.env` (token + port) at project root.
- `kit\` + `Otzaria-MCP-kit.zip`.
- `cloudflared.exe`, `README-HE.md`.
- `C:\ProgramData\otzaria` (12GB) — untouched.

## תקלות שנתקלנו وما הפתרון

| תקלה | פתרון |
|------|--------|
| tantivy-py לא תומך ב-zstd | מעבר ל-Rust עם tantivy |
| tantivy 0.27 schema mismatch (index built with 0.26) | downgrade to tantivy 0.26 |
| TopDocs API change (required order_by_score) | `.order_by_score()` |
| NetFree/Etrog blocks cargo registry | CA bundle + env vars + check_revoke false |
| NetFree blocks QUIC (cloudflared) | http2 first, fallback to auto |
| GPT "שירות הדרוש ליצירת האפליקציה אינו זמין באופן זמני" | הוספת REST endpoints + OpenAPI; ניסיונות Custom Actions |
| Tunnel URL changes each run | ACTIVE_URL.txt + clipboard + הדבקה מחדש |
| Wrong token → 401 | проверка constant-time, token in URL path as backup |
| SSE session unknown → 404 | dispatch by sessionId |
| שרת לא responds behind filter | fix-certs.cmd imports CA into Windows store |

## מה לא עבד / remains unresolved

- ChatGPT Custom MCP servers require Business/Enterprise account (not available on free/Plus in some cases).
- GPT Custom Actions showed "שירות הדרוש ליצירת האפליקציה אינו זמין באופן זמני" during attempts.
- cloudflared quick tunnel URL changes every run → must re-paste.
- Rebuilding requires restoring the MinGW toolchain (deleted to save space).
- No automated tests.
- No persistent public URL (would need named tunnel + domain).

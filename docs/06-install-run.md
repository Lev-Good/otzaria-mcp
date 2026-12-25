# 6. התקנה והפעלה (משתמש לא טכני)

## ערכת השיתוף (kit)

- Path: `C:\otzaria-mcp\kit\`
- ZIP: `C:\otzaria-mcp\Otzaria-MCP-kit.zip` (24MB) — חלץ לתיקייה קבועה.

**קבצים inside kit:**
- `otzaria-mcp.exe` — שרת MCP (Rust, 14MB)
- `cloudflared.exe` — מנהור HTTPS (54MB)
- `start.cmd` — הפעלה (לחיצה כפולה)
- `fix-certs.cmd` — תיקון אישורי NetFree/Etrog
- `certs\` — ca-bundle.pem, netfree-etrog-ca.pem
- `.env` — נוצר אוטומטית בהפעלה ראשונה (טוקן + פורט)
- `ACTIVE_URL.txt` — נוצר אוטומטית עם הכתובת
- `README.txt` — הוראות בעברית

## צעדים (פעם ראשונה)

1. behind NetFree/Etrog: הפעל `fix-certs.cmd` **כמנהל** (right-click → Run as administrator).
2. לחץ כפולה על `start.cmd`.
3. המתן עד שמופיעה "ACTIVE TUNNEL URL". הכתובת מועתקת ללוח.
4. הדבק ב-Claude/ChatGPT (see 07).

## מה start.cmd עושה

1. אם `.env` חסר או טוקן <16 — מייצר טוקן 28 chars ושומר `.env`.
2. טוען `.env` לתוך process.
3. Sets CA bundle env vars (SSL_CERT_FILE etc.).
4. מפעיל `otzaria-mcp.exe`, ממתין ל-`/health` (30 × 500ms).
5. מפעיל `cloudflared.exe` tunnel (http2 first, fallback auto), edge-ip-version 4.
6. קורא URL מ-`tunnel.log` (40 × 750ms).
7. If http2 failed → retry auto/quic.
8. Saves `ACTIVE_URL.txt`, copies MCP URL to clipboard.
9. Keeps window open; Ctrl+C stops both processes cleanly.

## הפעלה מחדש

- בכל הפעלה הכתובת הציבורית **משתנה** (quick tunnel).
- הרץ `start.cmd` שוב, הדבק את הכתובת החדשה ב-Claude/ChatGPT.
- הטוקן stays same (stored in `.env`/`tokens.txt`) unless you delete them.
- Auto-restart: if server or cloudflared crash, start.cmd restarts them automatically with a short wait, until you close the window.

## טוקנים אישיים (multi-token)

- Tokens stored in `kit\tokens.txt` (one per line: `token name`).
- Manage: run `kit\tokens.cmd`:
  - `tokens.cmd list` — list (masked).
  - `tokens.cmd new Name` — create new token.
  - `tokens.cmd revoke Name` — revoke by name.
- Restart start.cmd after changes.
- Existing `.env` token becomes "default" token on first run.

## אימות בכותרת

- Primary: `Authorization: Bearer <token>` (see ACTIVE_URL.txt).
- Backup (no header): `https://<tunnel>/mcp/<token>`.
- Wrong/missing token → 401.

## אם המנהור נתקע

- הפעל `fix-certs.cmd` כמנהל.
- או שנה `TUNNEL_PROTOCOL=http2` ב-`.env`.
- behind NetFree: http2 is default already.

## rebuild (if needed)

- Binary was built before `target` deleted. To rebuild: restore MinGW toolchain + Rust, then `scripts\build-gnu.ps1`.
- See 08-build-developers.md.

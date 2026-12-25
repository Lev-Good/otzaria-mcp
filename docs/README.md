# תיעוד פרויקט Otzaria MCP

שרת MCP lokal (Rust) שמחבר את **claude.ai** ו-**chatgpt.com** לספריית **אוצריא** שבמחשב שלך, בקריאה בלבד, עם טוקן אימות, מנהרה ציבורית (Cloudflare Tunnel) ותמיכה בתעודות NetFree/Etrog.

## תוכן העניינים

1. [סקירה כללית](01-overview.md) — מה הפרויקט עושה, למי הוא מיועד, ואיך הוא קורא את האינדקס הקיים.
2. [היסטוריה: גרסאות, ניסיונות וכשלונות](02-history.md) — מה נבנה, מה נזרק, ומה לא עבד.
3. [אדריכלות](03-architecture.md) — רכיבים, תהליכים, פורטים, זרימת בקשה, מצבי התחברות.
4. [רשימת הכלים (Tools)](04-tools.md) — כל 5 הכלים עם פרמטרים ודוגמאות, ותחביר החיפוש.
5. [אבטחה](05-security.md) — טוקן, אחסון, אימות 401, מה חשוף ומה לא, המלצות.
6. [התקנה והפעלה (לא טכני)](06-install-run.md) — kit, start.cmd, fix-certs.cmd, README, הפעלה מחדש.
7. [חיבור ל-Claude ול-ChatGPT](07-connect-claude-chatgpt.md) — צעד אחר צעד, מגבלות, שגיאות.
8. [בנייה מחדש למפתחים](08-build-developers.md) — דרישות, Rust, פקודות build, מבנה קוד, הוספת כלי.
9. [ניקוי וגודל](09-cleanup-size.md) — מה נמחק, מה נשאר, גדלים, הערה על ProgramData.
10. [בעיות פתוחות והמשך מומלץ](10-open-issues.md) — מה לא סגור ומה לעשות הלאה.

## נתיבים חשובים

- פרויקט: `C:\otzaria-mcp`
- חבילת שיתוף: `C:\otzaria-mcp\Otzaria-MCP-kit.zip` (24MB)
- ערכת הפעלה: `C:\otzaria-mcp\kit\`
- נתוני אוצריא (לא בפרויקט): `C:\ProgramData\otzaria` (12GB: index 3.7GB, books 5.4GB)
- תיעוד זה: `C:\otzaria-mcp\docs\`

## גרסה

- שרת: `otzaria-mcp-server` v0.2.0 (Cargo.toml)
- פרוטוקול MCP: `2025-03-26`
- Tantivy: 0.26 (zstd-compression)
- SQLite: rusqlite 0.32 (bundled)

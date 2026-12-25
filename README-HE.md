# אוצריא Rust MCP — מדריך הפעלה קצר (Windows)

חבילה זו מחברת את ספריית **אוצריא** המקומית (`seforim.db` + אינדקס Tantivy החדש סכמות 10/11/12) ל-**Claude** ול-**ChatGPT**, בקריאה בלבד, עם טוקן בסיסי, מנהרת **Cloudflare Tunnel**, ותמיכה בתעודות **נטפרי ואתרוג/רימון**.

## הפעלה ב-2 לחיצות
1. חלץ את כל קבצי ה-ZIP לתיקייה קבועה במחשב (למשל `C:\otzaria-mcp`).
2. הפעל בלחיצה כפולה את **`1-INSTALL.bat`** (מכין את תעודות נטפרי/אתרוג, מתקין Rust ו-`cloudflared` אם חסרים, מאתר את תיקיית אוצריא ומקמפל את השרת).
3. הפעל בלחיצה כפולה את **`2-START.bat`** — החלון יפתח את השרת והמנהרה ויציג את הכתובת הפעילה (והיא תישמר גם בקובץ `ACTIVE_URL.txt`).
4. אם בעתיד מתעדכנת תעודת הסינון במחשב, הפעל את **`3-FIX-CERTS.bat`**.

## חיבור ל-Claude / ChatGPT
- **כתובת MCP (עם Bearer Token):** `https://YOUR-TUNNEL.trycloudflare.com/mcp`
- **כותרת Authorization:** `Bearer YOUR_TOKEN`
- **כתובת גיבוי (ללקוח בלי כותרת):** `https://YOUR-TUNNEL.trycloudflare.com/mcp/YOUR_TOKEN`
- **סכמת OpenAPI ל-ChatGPT Actions:** `https://YOUR-TUNNEL.trycloudflare.com/openapi.json`

## הערות אבטחה
- גישה לספריית אוצריא מתבצעת במצב **READ_ONLY** בלבד.
- אל תשתף את הטוקן או את הקובץ `.env` עם אחרים.
- להחלפת טוקן: עדכן את `MCP_AUTH_TOKEN` בקובץ `.env` והפעל מחדש את `2-START.bat`.

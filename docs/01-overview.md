# 1. סקירה כללית

## מה הפרויקט עושה

Otzaria MCP הוא **שרת lokal בלבד** (רץ על מחשב המשתמש) שמחבר את ספריית **אוצריא** (ספרים יהודיים עם ניקוד) ל-AI שבאתר:

- **Claude** בclaude.ai
- **ChatGPT** ב-chatgpt.com

ה-AI יכול **לקרוא** את הספרייה (חיפוש, список ספרים, תוכן עניינים, קריאת שורות) — אך **לא לשנות** כלום. השרת הוא read-only.

## למי הוא מיועד

- משתמשים לא טכניים שרוצים לשאול AI שאלות על ספרי אוצריא without installing Python or building.
- חבילת "kit" (ZIP ~24MB) מכילה כל מה שצריך: שרת Rust קומפילד + cloudflared + תעודות. לחיצה כפולה על `start.cmd`.

## איך הוא קורא את האינדקס הקיים (בלי לבנות חדש)

השרת **לא בונה** אינדקס. הוא פותח את מה שאוצריא כבר יצרה:

- `C:\ProgramData\otzaria\seforim.db` — SQLite (Schema 7, V2: טבלאות book/line/line_content/zstd_dict/category).
- `C:\ProgramData\otzaria\index\...` — אינדקס Tantivy (Schema 10/11/12), נפתח ב-read-only.
- `zstd_dict` — מילון דחיסה שנטען מ-seforim.db (used to decompress line_content).

הנתונים themselves remain in `C:\ProgramData\otzaria` (12GB). הפרויקט רק קורא אותם. hiçbir veri kopyalanmaz.

## מה חשוף ל-AI

5 כלים (Tools): search_otzaria, list_books, get_book_toc, get_text, get_library_status. כל קריאה דורשת טוקן (see 05-security.md).

## מה לא כלול

- אין ממשק web propio.
- אין מסד נתונים proprio.
- אין sign-in (האימות הוא טוקן ב-URL/כותרת).
- אין גיבוי/סנכרון.

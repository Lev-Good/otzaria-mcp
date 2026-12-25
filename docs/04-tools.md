# 4. רשימת הכלים (Tools)

השרת מספק 5 כלים. כלים מוחזרים ב-`tools/list`. תוצאות מוחזרות כ-text + structuredContent.

## 1. search_otzaria

חיפוש בטקסט של ספרי אוצריא через Tantivy (Schema 10/11/12), עם hydration מ-seforim.db.

**פרמטרים:**

| פרמטר | סוג | חובה | תיאור |
|-------|-----|------|--------|
| query | string | כן | שאילתה בעברית/ארמית |
| limit | integer 1-50 | לא (default 12) | מקסימום תוצאות |
| book | string | לא | סינון לפי כותרת ספר |
| category | string | לא | סינון לפי קטגוריה/נושא |
| bold_only | boolean | לא | אם true, חיפוש רק בטקסט מודגש/כותרות (textBold) |

** пример:**
```json
{ "name": "search_otzaria", "arguments": { "query": "תפילה", "limit": 5 } }
```

** пример עם סינון:**
```json
{ "name": "search_otzaria", "arguments": { "query": "שבת", "book": "משנה", "category": "משנה", "bold_only": true } }
```

** 输出:** `{ query, count, results: [ { score, id, segment, title, category, file_path, reference, snippet, source, matched_bold } ] }`

## 2. list_books

רשימת/סינון ספרים מ-seforim.db.

**פרמטרים:**

| פרמטר | סוג | חובה | תיאור |
|-------|-----|------|--------|
| filter | string | לא | подстрока в названии книги (title/heRef/acronym) |
| category | string | לא | סינון לפי קטגוריה |
| limit | integer 1-100 | לא (default 30) | מקסימום |

** пример:**
```json
{ "name": "list_books", "arguments": { "filter": "רמב", "limit": 10 } }
```

** 输出:** `{ count, books: [ { id, title, he_ref, category, total_lines, short_desc } ] }`

## 3. get_book_toc

תוכן עניינים / כותרות סעיפים של ספר לפי ID או כותרת.

**פרמטרים:**

| פרמטר | סוג | חובה | תיאור |
|-------|-----|------|--------|
| book | string | כן | ID או כותרת ספר |
| limit | integer 1-200 | לא (default 80) | מקסימום סעיפים |

** пример:**
```json
{ "name": "get_book_toc", "arguments": { "book": "123", "limit": 50 } }
```

** 输出:** `{ book: {id,title,...} | null, count, toc: [ { title, level, line_id, line_index } ] }`

## 4. get_text

קריאת שורות רצופות מספר ספציפי (read-only).

**פרמטרים:**

| פרמטר | סוג | חובה | תיאור |
|-------|-----|------|--------|
| book | string | כן | ID או כותרת ספר |
| start_line | integer ≥0 | לא (default 0) | אינדקס שורה התחלתית |
| count | integer 1-100 | לא (default 25, max 120 schema but clamped to 100) | מספר שורות |

** пример:**
```json
{ "name": "get_text", "arguments": { "book": "משנה", "start_line": 0, "count": 10 } }
```

** 输出:** `{ book, start_line, count, lines: [ { line_id, line_index, reference, text, notes } ] }`

## 5. get_library_status

אבחון: נתיבים, מape טבלאות, גרסת סכמת Tantivy.

**פרמטרים:** none.

** пример:**
```json
{ "name": "get_library_status", "arguments": {} }
```

** 输出:** `{ root_dir, db_path, db_connected, db_schema, zstd_dict_loaded, books_count, lines_count, index_dir, tantivy_ready, tantivy_docs, tantivy_schema_hint, tantivy_fields, tantivy_note, read_only }`

## תחביר החיפוש (search_otzaria)

השאילתה מנותחת על ידי Tantivy QueryParser:

- **AND/OR:** conjunction by default (AND). OR via `OR` keyword.
- ** Marxאות:** `"..."` — חיפוש ביטוי מדוייק (phrase).
- **שלילה:** `-word` — לא לכלול מילה.
- **סינון ספר:** פרמטר `book` (contains).
- **bold_only:** true → textBold fields or HTML bold/header tags detection.

** דוגמאות:**
- `"תפילה"` — ביטוי.
- `שבת AND יום` — AND (default).
- `שבת OR חג` — OR.
- `תפילה -מנחה` — שלילה.
- `query: "משה"`, `book: "תורה"`.

**הערות:**
- Nikud stripped before search (strip_nikud).
- If query parse fails, sanitized (remove special chars) and retried.
- limit clamped 1-50; fetch_limit ×12 when filters applied (max 400).
- Snippet trimmed to 480 chars.

## REST mirror (ChatGPT Custom Actions)

Endpoints תחת `/api/*` עם אותם פרמטרים כ-query params + token:

- `GET /api/status?token=...`
- `GET /api/search?q=...&limit=...&book=...&category=...&bold_only=...&token=...`
- `GET /api/books?filter=...&category=...&limit=...&token=...`
- `GET /api/toc?book=...&limit=...&token=...`
- `GET /api/text?book=...&start_line=...&count=...&token=...`

OpenAPI schema: `GET /openapi.json`.

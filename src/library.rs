use anyhow::{anyhow, Result};
use rusqlite::{params, Connection, OpenFlags};
use serde::Serialize;
use serde_json::{json, Value as JsonValue};
use std::collections::HashMap;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use tantivy::collector::TopDocs;
use tantivy::query::QueryParser;
use tantivy::schema::{Field, Schema, Value as TantivyValue};
use tantivy::tokenizer::{LowerCaser, RemoveLongFilter, SimpleTokenizer, TextAnalyzer};
use tantivy::{Index, IndexReader, ReloadPolicy, TantivyDocument};
use tracing::{info, warn};
use walkdir::WalkDir;

#[derive(Debug, Clone, Serialize)]
pub struct LibraryPaths {
    pub root_dir: PathBuf,
    pub db_path: Option<PathBuf>,
    pub index_dir: Option<PathBuf>,
}

#[derive(Debug, Clone)]
#[allow(dead_code)]
struct TantivyFieldMap {
    text_field: Option<Field>,
    text_vocalized_field: Option<Field>,
    text_stored_field: Option<Field>,
    text_vocalized_stored_field: Option<Field>,
    bold_fields: Vec<Field>,
    reference_field: Option<Field>,
    title_field: Option<Field>,
    id_field: Option<Field>,
    segment_field: Option<Field>,
    file_path_field: Option<Field>,
    topics_field: Option<Field>,
    schema_version_hint: String,
    all_field_names: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct SearchHit {
    pub score: f32,
    pub id: Option<String>,
    pub segment: Option<u64>,
    pub title: String,
    pub category: String,
    pub file_path: String,
    pub reference: String,
    pub snippet: String,
    pub source: String,
    pub matched_bold: bool,
}

#[derive(Debug, Clone, Serialize)]
pub struct BookEntry {
    pub id: i64,
    pub title: String,
    pub he_ref: String,
    pub category: String,
    pub total_lines: i64,
    pub short_desc: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct TocEntry {
    pub title: String,
    pub level: i64,
    pub line_id: Option<i64>,
    pub line_index: Option<i64>,
}

#[derive(Debug, Clone, Serialize)]
pub struct TextSegment {
    pub line_id: i64,
    pub line_index: i64,
    pub reference: String,
    pub text: String,
    pub notes: Vec<String>,
}

#[derive(Default)]
struct TantivyState {
    index: Option<Index>,
    reader: Option<IndexReader>,
    fields: Option<TantivyFieldMap>,
    error: Option<String>,
    index_mtime: Option<std::time::SystemTime>,
}

pub struct OtzariaLibrary {
    pub paths: LibraryPaths,
    db_conn: Option<Mutex<Connection>>,
    zstd_dict: Option<Vec<u8>>,
    categories: HashMap<i64, String>,
    is_v2_schema: bool,
    tantivy: Mutex<TantivyState>,
}

impl OtzariaLibrary {
    pub fn open(configured_path: Option<&str>) -> Result<Arc<Self>> {
        let paths = locate_otzaria_paths(configured_path)?;
        info!(?paths, "Resolved Otzaria library paths");

        let mut db_conn = None;
        let mut zstd_dict = None;
        let mut categories = HashMap::new();
        let mut is_v2_schema = false;

        if let Some(db_path) = &paths.db_path {
            if db_path.exists() {
                let flags = OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX;
                match Connection::open_with_flags(db_path, flags) {
                    Ok(conn) => {
                        let _ = conn.busy_timeout(std::time::Duration::from_secs(5));
                        is_v2_schema = has_table(&conn, "book")
                            && has_table(&conn, "line")
                            && has_table(&conn, "line_content");

                        if has_table(&conn, "zstd_dict") {
                            if let Ok(dict_blob) = conn.query_row(
                                "SELECT dict FROM zstd_dict ORDER BY id DESC LIMIT 1",
                                [],
                                |r| r.get::<_, Vec<u8>>(0),
                            ) {
                                info!(dict_bytes = dict_blob.len(), "Loaded zstd_dict from seforim.db");
                                zstd_dict = Some(dict_blob);
                            }
                        }

                        if has_table(&conn, "category") {
                            categories = load_category_paths(&conn);
                            info!(categories = categories.len(), "Loaded category hierarchy");
                        }

                        info!(is_v2_schema, "Opened seforim.db in READ_ONLY mode");
                        db_conn = Some(Mutex::new(conn));
                    }
                    Err(err) => {
                        warn!(error = %err, path = %db_path.display(), "Failed to open seforim.db");
                    }
                }
            }
        }

        let mut tantivy_state = TantivyState::default();

        if let Some(ref idx_dir) = paths.index_dir {
            reopen_tantivy(idx_dir, &mut tantivy_state);
        }

        if db_conn.is_none() && tantivy_state.index.is_none() {
            return Err(anyhow!(
                "Neither seforim.db nor Tantivy index found under {}",
                paths.root_dir.display()
            ));
        }

        Ok(Arc::new(Self {
            paths,
            db_conn,
            zstd_dict,
            categories,
            is_v2_schema,
            tantivy: Mutex::new(tantivy_state),
        }))
    }

    pub fn status(&self) -> JsonValue {
        let (books_count, lines_count) = self
            .db_conn
            .as_ref()
            .and_then(|m| m.lock().ok())
            .map(|c| {
                let b_tbl = if self.is_v2_schema { "book" } else { "books" };
                let l_tbl = if self.is_v2_schema { "line" } else { "lines" };
                let b = c
                    .query_row(&format!("SELECT COUNT(*) FROM \"{b_tbl}\""), [], |r| {
                        r.get::<_, i64>(0)
                    })
                    .ok();
                let l = c
                    .query_row(&format!("SELECT COUNT(*) FROM \"{l_tbl}\""), [], |r| {
                        r.get::<_, i64>(0)
                    })
                    .ok();
                (b, l)
            })
            .unwrap_or((None, None));

        let ts = self.tantivy.lock().unwrap_or_else(|e| e.into_inner());
        let tantivy_docs = ts.reader.as_ref().map(|r| r.searcher().num_docs());

        json!({
            "root_dir": self.paths.root_dir.display().to_string(),
            "db_path": self.paths.db_path.as_ref().map(|p| p.display().to_string()),
            "db_connected": self.db_conn.is_some(),
            "db_schema": if self.is_v2_schema { "Otzaria DB V2 (Schema 7 + zstd_dict)" } else { "Legacy / Custom" },
            "zstd_dict_loaded": self.zstd_dict.is_some(),
            "books_count": books_count,
            "lines_count": lines_count,
            "index_dir": self.paths.index_dir.as_ref().map(|p| p.display().to_string()),
            "tantivy_ready": ts.index.is_some(),
            "tantivy_docs": tantivy_docs,
            "tantivy_schema_hint": ts.fields.as_ref().map(|f| f.schema_version_hint.clone()),
            "tantivy_fields": ts.fields.as_ref().map(|f| f.all_field_names.clone()),
            "tantivy_note": ts.error.clone(),
            "read_only": true
        })
    }

    pub fn refresh_index(&self) {
        if let Some(idx_dir) = self.paths.index_dir.clone() {
            let mut guard = self.tantivy.lock().unwrap_or_else(|e| e.into_inner());
            let new_mtime = index_dir_mtime(&idx_dir);
            if guard.index_mtime != new_mtime {
                reopen_tantivy(&idx_dir, &mut guard);
            }
        }
    }

    pub fn search(
        &self,
        query: &str,
        limit: usize,
        book_filter: Option<&str>,
        category_filter: Option<&str>,
        bold_only: bool,
    ) -> Result<Vec<SearchHit>> {
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(vec![]);
        }
        let clamped_limit = limit.clamp(1, 50);

        // Refresh index if changed on disk
        let mut guard = self.tantivy.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(idx_dir) = self.paths.index_dir.clone() {
            let new_mtime = index_dir_mtime(&idx_dir);
            if guard.index_mtime != new_mtime {
                reopen_tantivy(&idx_dir, &mut guard);
            }
        }

        let (Some(index), Some(reader), Some(fmap)) = (
            guard.index.as_ref(),
            guard.reader.as_ref(),
            guard.fields.as_ref(),
        ) else {
            return Err(anyhow!("Tantivy index is not loaded"));
        };
        // `guard` stays in scope until end of function, keeping index/reader alive

        let mut search_fields = Vec::new();
        if bold_only && !fmap.bold_fields.is_empty() {
            search_fields.extend(fmap.bold_fields.clone());
        } else {
            if let Some(tf) = fmap.text_field {
                search_fields.push(tf);
            }
            if let Some(tv) = fmap.text_vocalized_field {
                if search_fields.is_empty() {
                    search_fields.push(tv);
                }
            }
        }
        if search_fields.is_empty() {
            return Err(anyhow!("No searchable text field found in Tantivy schema"));
        }

        let mut parser = QueryParser::for_index(index, search_fields);
        parser.set_conjunction_by_default();

        let normalized = strip_nikud(trimmed);
        let parsed = match parser.parse_query(&normalized) {
            Ok(q) => q,
            Err(_) => {
                let sanitized = normalized
                    .chars()
                    .map(|c| {
                        if matches!(c, '\\' | '"' | ':' | '(' | ')' | '[' | ']' | '{' | '}' | '^' | '~') {
                            ' '
                        } else {
                            c
                        }
                    })
                    .collect::<String>();
                parser
                    .parse_query(&sanitized)
                    .map_err(|e| anyhow!("Failed to parse search query: {e}"))?
            }
        };

        let searcher = reader.searcher();
        let needs_filter = book_filter.is_some()
            || category_filter.is_some()
            || (bold_only && fmap.bold_fields.is_empty());
        let fetch_limit = if needs_filter {
            (clamped_limit * 12).min(400)
        } else {
            clamped_limit
        };

        let top_docs = searcher.search(&parsed, &TopDocs::with_limit(fetch_limit).order_by_score())?;

        let book_filter_lc = book_filter
            .map(|s| s.trim().to_lowercase())
            .filter(|s| !s.is_empty());
        let cat_filter_lc = category_filter
            .map(|s| s.trim().to_lowercase())
            .filter(|s| !s.is_empty());

        let mut hits = Vec::new();
        for (score, doc_addr) in top_docs {
            let doc: TantivyDocument = searcher.doc(doc_addr)?;
            let id_num = fmap.id_field.and_then(|f| get_doc_u64(&doc, f));
            let segment = fmap.segment_field.and_then(|f| get_doc_u64(&doc, f));
            let reference = fmap
                .reference_field
                .and_then(|f| get_doc_text(&doc, f))
                .unwrap_or_default();

            let mut title = String::new();
            let mut file_path = String::new();
            let mut category = String::new();

            // Read fast fields title & filePath from segment column reader
            if let Some(seg_reader) = searcher.segment_readers().get(doc_addr.segment_ord as usize) {
                let schema = index.schema();
                if let Some(f) = fmap.title_field {
                    let name = schema.get_field_name(f);
                    if let Ok(Some(col)) = seg_reader.fast_fields().str(name) {
                        if let Some(ord) = col.term_ords(doc_addr.doc_id).next() {
                            let mut buf = String::new();
                            if col.ord_to_str(ord, &mut buf).unwrap_or(false) {
                                title = buf;
                            }
                        }
                    }
                }
                if let Some(f) = fmap.file_path_field {
                    let name = schema.get_field_name(f);
                    if let Ok(Some(col)) = seg_reader.fast_fields().str(name) {
                        if let Some(ord) = col.term_ords(doc_addr.doc_id).next() {
                            let mut buf = String::new();
                            if col.ord_to_str(ord, &mut buf).unwrap_or(false) {
                                file_path = buf;
                            }
                        }
                    }
                }
            }

            if title.is_empty() && !file_path.is_empty() {
                title = Path::new(&file_path)
                    .file_stem()
                    .and_then(|s| s.to_str())
                    .unwrap_or(&file_path)
                    .to_string();
            }

            if let Some(ref bf) = book_filter_lc {
                if !title.to_lowercase().contains(bf)
                    && !file_path.to_lowercase().contains(bf)
                    && !reference.to_lowercase().contains(bf)
                {
                    continue;
                }
            }

            // Read stored text (Schema 10 textStored) or hydrate from seforim.db via zstd_dict
            let mut raw_text = fmap
                .text_stored_field
                .and_then(|f| get_doc_text(&doc, f))
                .or_else(|| fmap.text_vocalized_stored_field.and_then(|f| get_doc_text(&doc, f)))
                .unwrap_or_default();

            let mut source = "tantivy".to_string();
            let parsed_book_id = file_path
                .strip_prefix("id:")
                .and_then(|s| s.parse::<i64>().ok());
            if category.is_empty() {
                if let Some(bid) = parsed_book_id {
                    if let Some(cat) = self.lookup_book_category(bid) {
                        category = cat;
                    }
                }
            }
            if raw_text.trim().is_empty() {
                if let (Some(bid), Some(lid)) = (parsed_book_id, id_num) {
                    let line_idx = (lid & 0xFFFF_FFFF) as i64;
                    if let Some(hydrated) = self.read_lines_window(bid, line_idx) {
                        raw_text = hydrated;
                        source = "tantivy+seforim.db".to_string();
                    }
                }
            }
            if raw_text.trim().is_empty() {
                if let Some(lid) = id_num {
                    if let Some(hydrated) = self.read_line_content_by_id(lid as i64) {
                        raw_text = hydrated;
                        source = "tantivy+seforim.db".to_string();
                    }
                }
            }

            // If bold_only requested on Schema 10 index, check HTML bold/header tags
            let is_bold_hit = if !fmap.bold_fields.is_empty() {
                bold_only
            } else {
                let lc = raw_text.to_lowercase();
                lc.contains("<b") || lc.contains("<strong") || lc.contains("<h1") || lc.contains("<h2") || lc.contains("<h3")
            };
            if bold_only && !is_bold_hit {
                continue;
            }

            // Derive category from filePath if available
            if category.is_empty() && !file_path.is_empty() {
                let parts: Vec<&str> = file_path.split(['/', '\\']).collect();
                if parts.len() >= 2 {
                    category = parts[..parts.len() - 1].join(" / ");
                }
            }

            if let Some(ref cf) = cat_filter_lc {
                if !category.to_lowercase().contains(cf) && !file_path.to_lowercase().contains(cf) {
                    continue;
                }
            }

            hits.push(SearchHit {
                score,
                id: id_num.map(|n| n.to_string()),
                segment,
                title: if title.is_empty() { "ספר".to_string() } else { title },
                category,
                file_path,
                reference,
                snippet: trim_snippet(&raw_text, 480),
                source,
                matched_bold: is_bold_hit,
            });

            if hits.len() >= clamped_limit {
                break;
            }
        }

        Ok(hits)
    }

    pub fn list_books(
        &self,
        filter: Option<&str>,
        category: Option<&str>,
        limit: usize,
    ) -> Result<Vec<BookEntry>> {
        let Some(conn_mutex) = &self.db_conn else {
            return Ok(vec![]);
        };
        let conn = conn_mutex
            .lock()
            .map_err(|_| anyhow!("SQLite lock poisoned"))?;
        let lim = limit.clamp(1, 100) as i64;

        let filter_pattern = filter
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| format!("%{s}%"));

        let mut sql = String::from(
            "SELECT DISTINCT b.id, b.title, COALESCE(b.heRef, ''), b.categoryId, b.totalLines, COALESCE(b.heShortDesc, '')              FROM book b              LEFT JOIN book_acronym a ON a.bookId = b.id              WHERE 1=1",
        );

        let mut results = Vec::new();
        if let Some(ref fp) = filter_pattern {
            sql.push_str(" AND (b.title LIKE ?1 OR b.heRef LIKE ?1 OR a.term LIKE ?1) ORDER BY b.orderIndex ASC, b.title ASC LIMIT ?2");
            let mut stmt = conn.prepare(&sql)?;
            let rows = stmt.query_map(params![fp, lim * 4], |r| {
                let cat_id: i64 = r.get(3).unwrap_or(0);
                Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, cat_id, r.get::<_, i64>(4).unwrap_or(0), r.get::<_, String>(5)?))
            })?;
            let cat_lc = category.map(|s| s.trim().to_lowercase()).filter(|s| !s.is_empty());
            for row in rows.flatten() {
                let cat_name = self.categories.get(&row.3).cloned().unwrap_or_default();
                if let Some(ref cl) = cat_lc {
                    if !cat_name.to_lowercase().contains(cl) {
                        continue;
                    }
                }
                results.push(BookEntry {
                    id: row.0,
                    title: row.1,
                    he_ref: row.2,
                    category: cat_name,
                    total_lines: row.4,
                    short_desc: trim_snippet(&row.5, 180),
                });
                if results.len() >= lim as usize {
                    break;
                }
            }
        } else {
            sql.push_str(" ORDER BY b.orderIndex ASC, b.title ASC LIMIT ?1");
            let mut stmt = conn.prepare(&sql)?;
            let rows = stmt.query_map(params![lim * 4], |r| {
                let cat_id: i64 = r.get(3).unwrap_or(0);
                Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, cat_id, r.get::<_, i64>(4).unwrap_or(0), r.get::<_, String>(5)?))
            })?;
            let cat_lc = category.map(|s| s.trim().to_lowercase()).filter(|s| !s.is_empty());
            for row in rows.flatten() {
                let cat_name = self.categories.get(&row.3).cloned().unwrap_or_default();
                if let Some(ref cl) = cat_lc {
                    if !cat_name.to_lowercase().contains(cl) {
                        continue;
                    }
                }
                results.push(BookEntry {
                    id: row.0,
                    title: row.1,
                    he_ref: row.2,
                    category: cat_name,
                    total_lines: row.4,
                    short_desc: trim_snippet(&row.5, 180),
                });
                if results.len() >= lim as usize {
                    break;
                }
            }
        }

        Ok(results)
    }

    pub fn get_book_toc(&self, book_identifier: &str, limit: usize) -> Result<(Option<BookEntry>, Vec<TocEntry>)> {
        let Some(book) = self.resolve_book(book_identifier) else {
            return Ok((None, vec![]));
        };
        let Some(conn_mutex) = &self.db_conn else {
            return Ok((Some(book), vec![]));
        };
        let conn = conn_mutex
            .lock()
            .map_err(|_| anyhow!("SQLite lock poisoned"))?;
        let lim = limit.clamp(1, 200) as i64;

        let mut stmt = conn.prepare(
            "SELECT x.text, t.level, t.lineId, l.lineIndex              FROM tocEntry t              JOIN tocText x ON x.id = t.textId              LEFT JOIN line l ON l.id = t.lineId              WHERE t.bookId = ?1              ORDER BY t.id ASC              LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![book.id, lim], |r| {
            Ok(TocEntry {
                title: r.get(0).unwrap_or_default(),
                level: r.get(1).unwrap_or(0),
                line_id: r.get(2).ok(),
                line_index: r.get(3).ok(),
            })
        })?;
        Ok((Some(book), rows.flatten().collect()))
    }

    pub fn get_text(
        &self,
        book_identifier: &str,
        start_line: i64,
        count: usize,
    ) -> Result<(Option<BookEntry>, Vec<TextSegment>)> {
        let Some(book) = self.resolve_book(book_identifier) else {
            return Ok((None, vec![]));
        };
        let Some(conn_mutex) = &self.db_conn else {
            return Ok((Some(book), vec![]));
        };
        let conn = conn_mutex
            .lock()
            .map_err(|_| anyhow!("SQLite lock poisoned"))?;
        let lim = count.clamp(1, 100) as i64;

        let mut stmt = conn.prepare(
            "SELECT l.id, l.lineIndex, COALESCE(l.heRef, ''), lc.content              FROM line l              JOIN line_content lc ON lc.id = l.id              WHERE l.bookId = ?1 AND l.lineIndex >= ?2              ORDER BY l.lineIndex ASC              LIMIT ?3",
        )?;
        let raw_rows: Vec<(i64, i64, String, Vec<u8>)> = stmt
            .query_map(params![book.id, start_line.max(0), lim], |r| {
                let blob: Vec<u8> = match r.get_ref(3)? {
                    rusqlite::types::ValueRef::Blob(b) => b.to_vec(),
                    rusqlite::types::ValueRef::Text(t) => t.to_vec(),
                    _ => Vec::new(),
                };
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, blob))
            })?
            .flatten()
            .collect();

        let mut segments = Vec::with_capacity(raw_rows.len());
        for (line_id, line_index, reference, raw_blob) in raw_rows {
            let decompressed = self.decompress_content(&raw_blob);
            let notes = if has_table(&conn, "line_note") {
                conn.prepare("SELECT body FROM line_note WHERE lineId = ?1 ORDER BY noteIndex ASC")
                    .and_then(|mut s| {
                        let it = s.query_map(params![line_id], |r| r.get::<_, String>(0))?;
                        Ok(it.flatten().map(|n| strip_html(&n)).collect::<Vec<_>>())
                    })
                    .unwrap_or_default()
            } else {
                vec![]
            };
            segments.push(TextSegment {
                line_id,
                line_index,
                reference,
                text: strip_html(&decompressed),
                notes,
            });
        }

        Ok((Some(book), segments))
    }

    fn resolve_book(&self, identifier: &str) -> Option<BookEntry> {
        let trimmed = identifier.trim();
        if trimmed.is_empty() {
            return None;
        }
        if let Ok(id_num) = trimmed.parse::<i64>() {
            if let Some(found) = self.lookup_book_by_id(id_num) {
                return Some(found);
            }
        }
        if let Some(conn_mutex) = &self.db_conn {
            if let Ok(conn) = conn_mutex.lock() {
                if let Ok(exact) = conn.query_row(
                    "SELECT id, title, COALESCE(heRef, ''), categoryId, totalLines, COALESCE(heShortDesc, '') FROM book WHERE title = ?1 OR heRef = ?1 LIMIT 1",
                    params![trimmed],
                    |r| {
                        let cat_id: i64 = r.get(3).unwrap_or(0);
                        Ok(BookEntry {
                            id: r.get(0)?,
                            title: r.get(1)?,
                            he_ref: r.get(2)?,
                            category: self.categories.get(&cat_id).cloned().unwrap_or_default(),
                            total_lines: r.get(4).unwrap_or(0),
                            short_desc: trim_snippet(&r.get::<_, String>(5).unwrap_or_default(), 180),
                        })
                    },
                ) {
                    return Some(exact);
                }
            }
        }
        self.list_books(Some(trimmed), None, 1)
            .ok()
            .and_then(|mut v| v.pop())
    }

    fn lookup_book_by_id(&self, id: i64) -> Option<BookEntry> {
        let conn = self.db_conn.as_ref()?.lock().ok()?;
        conn.query_row(
            "SELECT id, title, COALESCE(heRef, ''), categoryId, totalLines, COALESCE(heShortDesc, '')              FROM book WHERE id = ?1 LIMIT 1",
            params![id],
            |r| {
                let cat_id: i64 = r.get(3).unwrap_or(0);
                Ok(BookEntry {
                    id: r.get(0)?,
                    title: r.get(1)?,
                    he_ref: r.get(2)?,
                    category: self.categories.get(&cat_id).cloned().unwrap_or_default(),
                    total_lines: r.get(4).unwrap_or(0),
                    short_desc: trim_snippet(&r.get::<_, String>(5).unwrap_or_default(), 180),
                })
            },
        )
        .ok()
    }

    fn lookup_book_category(&self, book_id: i64) -> Option<String> {
        let conn = self.db_conn.as_ref()?.lock().ok()?;
        let cat_id: i64 = conn
            .query_row(
                "SELECT categoryId FROM book WHERE id = ?1 LIMIT 1",
                params![book_id],
                |r| r.get(0),
            )
            .ok()?;
        self.categories.get(&cat_id).cloned()
    }

    fn read_lines_window(&self, book_id: i64, center_line: i64) -> Option<String> {
        let conn = self.db_conn.as_ref()?.lock().ok()?;
        let start = (center_line - 1).max(0);
        let end = center_line + 1;
        let mut stmt = conn
            .prepare(
                "SELECT l.lineIndex, lc.content                  FROM line l                  JOIN line_content lc ON lc.id = l.id                  WHERE l.bookId = ?1 AND l.lineIndex BETWEEN ?2 AND ?3                  ORDER BY l.lineIndex ASC",
            )
            .ok()?;
        let blobs: Vec<(i64, Vec<u8>)> = stmt
            .query_map(params![book_id, start, end], |r| {
                let blob = match r.get_ref(1)? {
                    rusqlite::types::ValueRef::Blob(b) => b.to_vec(),
                    rusqlite::types::ValueRef::Text(t) => t.to_vec(),
                    _ => Vec::new(),
                };
                Ok((r.get::<_, i64>(0)?, blob))
            })
            .ok()?
            .flatten()
            .collect();
        if blobs.is_empty() {
            return None;
        }
        let mut parts = Vec::new();
        for (idx, b) in blobs {
            let txt = self.decompress_content(&b);
            let clean = strip_html(&txt);
            if !clean.is_empty() {
                if idx == center_line && clean.chars().count() >= 25 {
                    return Some(txt);
                }
                parts.push(clean);
            }
        }
        if parts.is_empty() {
            None
        } else {
            Some(parts.join(" | "))
        }
    }

    fn read_line_content_by_id(&self, line_id: i64) -> Option<String> {
        let conn = self.db_conn.as_ref()?.lock().ok()?;
        let raw_blob: Vec<u8> = conn
            .query_row(
                "SELECT content FROM line_content WHERE id = ?1 LIMIT 1",
                params![line_id],
                |r| match r.get_ref(0)? {
                    rusqlite::types::ValueRef::Blob(b) => Ok(b.to_vec()),
                    rusqlite::types::ValueRef::Text(t) => Ok(t.to_vec()),
                    _ => Ok(Vec::new()),
                },
            )
            .ok()?;
        let text = self.decompress_content(&raw_blob);
        if text.is_empty() { None } else { Some(text) }
    }

    fn decompress_content(&self, raw: &[u8]) -> String {
        if raw.is_empty() {
            return String::new();
        }
        // Check zstd magic frame header: 0x28 0xB5 0x2F 0xFD
        if raw.len() >= 4 && raw[0] == 0x28 && raw[1] == 0xB5 && raw[2] == 0x2F && raw[3] == 0xFD {
            if let Some(ref dict) = self.zstd_dict {
                if let Ok(mut decoder) = zstd::stream::Decoder::with_dictionary(raw, dict) {
                    let mut out = String::new();
                    if decoder.read_to_string(&mut out).is_ok() {
                        return out;
                    }
                }
            }
            if let Ok(bytes) = zstd::decode_all(raw) {
                if let Ok(s) = String::from_utf8(bytes) {
                    return s;
                }
            }
        }
        String::from_utf8_lossy(raw).to_string()
    }
}

fn index_dir_mtime(dir: &Path) -> Option<std::time::SystemTime> {
    let mut latest = None;
    if let Ok(entries) = std::fs::read_dir(dir) {
        for e in entries.flatten() {
            if let Ok(meta) = e.metadata() {
                if let Ok(mtime) = meta.modified() {
                    latest = Some(match latest {
                        Some(l) if l > mtime => l,
                        _ => mtime,
                    });
                }
            }
        }
    }
    if let Ok(meta) = std::fs::metadata(dir) {
        if let Ok(mtime) = meta.modified() {
            latest = Some(match latest {
                Some(l) if l > mtime => l,
                _ => mtime,
            });
        }
    }
    latest
}

fn reopen_tantivy(idx_dir: &Path, ts: &mut TantivyState) {
    match Index::open_in_dir(idx_dir) {
        Ok(idx) => {
            let hebrew_analyzer = TextAnalyzer::builder(SimpleTokenizer::default())
                .filter(RemoveLongFilter::limit(100))
                .filter(LowerCaser)
                .build();
            idx.tokenizers().register("hebrew", hebrew_analyzer.clone());
            idx.tokenizers().register("hebrew_vocalized", hebrew_analyzer);

            let fields = map_tantivy_fields(&idx.schema(), idx_dir);
            match idx
                .reader_builder()
                .reload_policy(ReloadPolicy::Manual)
                .try_into()
            {
                Ok(reader) => {
                    ts.index = Some(idx);
                    ts.reader = Some(reader);
                    let schema_hint = fields.schema_version_hint.clone();
                    ts.fields = Some(fields);
                    ts.error = None;
                    ts.index_mtime = index_dir_mtime(idx_dir);
                    info!(
                        schema_hint = %schema_hint,
                        "Reloaded Tantivy 0.26 index"
                    );
                }
                Err(err) => {
                    let msg = format!("Could not build Tantivy reader: {err}");
                    warn!("{}", msg);
                    ts.error = Some(msg);
                }
            }
        }
        Err(err) => {
            let msg = format!("Could not open Tantivy index at {}: {err}", idx_dir.display());
            warn!("{}", msg);
            ts.error = Some(msg);
        }
    }
}

fn has_table(conn: &Connection, table: &str) -> bool {
    conn.query_row(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?1 LIMIT 1",
        params![table],
        |_| Ok(()),
    )
    .is_ok()
}

fn load_category_paths(conn: &Connection) -> HashMap<i64, String> {
    let mut raw: HashMap<i64, (Option<i64>, String)> = HashMap::new();
    if let Ok(mut stmt) = conn.prepare("SELECT id, parentId, title FROM category") {
        if let Ok(rows) = stmt.query_map([], |r| {
            Ok((r.get::<_, i64>(0)?, r.get::<_, Option<i64>>(1)?, r.get::<_, String>(2)?))
        }) {
            for (id, parent, title) in rows.flatten() {
                raw.insert(id, (parent, title));
            }
        }
    }

    let mut out = HashMap::with_capacity(raw.len());
    for &id in raw.keys() {
        let mut chain = Vec::new();
        let mut cur = Some(id);
        let mut guard = 0;
        while let Some(cid) = cur {
            if guard > 12 {
                break;
            }
            guard += 1;
            if let Some((parent, title)) = raw.get(&cid) {
                chain.push(title.clone());
                cur = *parent;
            } else {
                break;
            }
        }
        chain.reverse();
        out.insert(id, chain.join(" / "));
    }
    out
}

fn locate_otzaria_paths(configured_path: Option<&str>) -> Result<LibraryPaths> {
    let mut candidates = Vec::new();
    if let Some(cfg) = configured_path.map(str::trim).filter(|s| !s.is_empty()) {
        candidates.push(PathBuf::from(cfg));
    }
    candidates.push(PathBuf::from("C:\\ProgramData\\otzaria"));
    if let Ok(local) = std::env::var("LOCALAPPDATA") {
        candidates.push(PathBuf::from(&local).join("otzaria"));
    }
    if let Ok(roaming) = std::env::var("APPDATA") {
        candidates.push(PathBuf::from(&roaming).join("otzaria"));
    }
    candidates.push(PathBuf::from("C:\\otzaria"));
    candidates.push(PathBuf::from("D:\\otzaria"));

    let root_dir = candidates
        .into_iter()
        .find(|p| p.exists() && p.is_dir())
        .ok_or_else(|| anyhow!("Otzaria library directory not found"))?;

    let mut db_path = None;
    let mut index_dir = None;

    for entry in WalkDir::new(&root_dir)
        .max_depth(3)
        .follow_links(false)
        .into_iter()
        .filter_map(Result::ok)
    {
        let p = entry.path();
        if !p.is_file() {
            continue;
        }
        if let Some(name) = p.file_name().and_then(|n| n.to_str()) {
            let lc = name.to_lowercase();
            if db_path.is_none() && lc == "seforim.db" {
                db_path = Some(p.to_path_buf());
            } else if index_dir.is_none() && lc == "meta.json" {
                if let Some(parent) = p.parent() {
                    if let Ok(raw) = std::fs::read_to_string(p) {
                        if raw.contains("index_settings") {
                            index_dir = Some(parent.to_path_buf());
                        }
                    }
                }
            }
        }
        if db_path.is_some() && index_dir.is_some() {
            break;
        }
    }

    Ok(LibraryPaths {
        root_dir,
        db_path,
        index_dir,
    })
}

fn map_tantivy_fields(schema: &Schema, idx_dir: &Path) -> TantivyFieldMap {
    let mut all_names = Vec::new();
    let mut bold_fields = Vec::new();
    for (field, entry) in schema.fields() {
        let name = entry.name().to_string();
        let lc = name.to_lowercase();
        all_names.push(name);
        if matches!(lc.as_str(), "textbold" | "text_bold" | "textboldvocalized") {
            bold_fields.push(field);
        }
    }
    let find = |n: &str| schema.get_field(n).ok();

    let meta_hint = std::fs::read_to_string(idx_dir.join("otzaria_index_meta.json"))
        .ok()
        .and_then(|raw| serde_json::from_str::<JsonValue>(&raw).ok())
        .map(|v| {
            format!(
                "Schema {} (tantivy {}, engine {})",
                v.get("schema_version").and_then(|x| x.as_u64()).unwrap_or(0),
                v.get("tantivy_version").and_then(|x| x.as_str()).unwrap_or("?"),
                v.get("engine_version").and_then(|x| x.as_str()).unwrap_or("?")
            )
        })
        .unwrap_or_else(|| "Tantivy Index".to_string());

    TantivyFieldMap {
        text_field: find("text"),
        text_vocalized_field: find("textVocalized"),
        text_stored_field: find("textStored"),
        text_vocalized_stored_field: find("textVocalizedStored"),
        bold_fields,
        reference_field: find("reference"),
        title_field: find("title"),
        id_field: find("id"),
        segment_field: find("segment"),
        file_path_field: find("filePath"),
        topics_field: find("topics"),
        schema_version_hint: meta_hint,
        all_field_names: all_names,
    }
}

fn get_doc_text(doc: &TantivyDocument, field: Field) -> Option<String> {
    doc.get_first(field)
        .and_then(|v| v.as_str())
        .map(|s| s.to_string())
}

fn get_doc_u64(doc: &TantivyDocument, field: Field) -> Option<u64> {
    let v = doc.get_first(field)?;
    v.as_u64().or_else(|| v.as_i64().and_then(|i| u64::try_from(i).ok()))
}

fn strip_nikud(s: &str) -> String {
    s.chars()
        .filter(|&c| !('\u{0591}'..='\u{05C7}').contains(&c))
        .collect()
}

fn strip_html(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut in_tag = false;
    for ch in input.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => out.push(ch),
            _ => {}
        }
    }
    out.replace("&nbsp;", " ")
        .replace("&quot;", "\"")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .trim()
        .to_string()
}

fn trim_snippet(text: &str, max_chars: usize) -> String {
    let clean = strip_html(text);
    let mut chars = clean.chars();
    let collected: String = chars.by_ref().take(max_chars).collect();
    if chars.next().is_some() {
        format!("{collected}...")
    } else {
        collected
    }
}

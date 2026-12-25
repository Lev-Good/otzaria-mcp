mod library;

use axum::{
    extract::{Path, Query, State},
    http::{header, HeaderMap, StatusCode},
    response::{
        sse::{Event, KeepAlive, Sse},
        IntoResponse, Response,
    },
    routing::{get, post},
    Json, Router,
};
use futures_util::stream::Stream;
use library::OtzariaLibrary;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    convert::Infallible,
    env,
    net::SocketAddr,
    sync::{Arc, Mutex},
    time::Duration,
};
use subtle::ConstantTimeEq;
use tokio::sync::mpsc;
use tokio_stream::wrappers::ReceiverStream;
use tower_http::cors::{Any, CorsLayer};
use tracing::{info, warn};
use uuid::Uuid;

#[derive(Clone)]
struct TokenEntry {
    token: String,
    name: String,
}

#[derive(Clone)]
struct AppState {
    library: Arc<OtzariaLibrary>,
    tokens: Arc<Vec<TokenEntry>>,
    public_url: Option<String>,
    default_limit: usize,
    sse_sessions: Arc<Mutex<HashMap<String, mpsc::Sender<Value>>>>,
}

// Remove the session when the client disconnects or the response is dropped.
struct SseSessionGuard {
    sessions: Arc<Mutex<HashMap<String, mpsc::Sender<Value>>>>,
    id: String,
}

impl Drop for SseSessionGuard {
    fn drop(&mut self) {
        if let Ok(mut sessions) = self.sessions.lock() {
            sessions.remove(&self.id);
        }
    }
}

#[derive(Deserialize)]
struct AuthQuery {
    token: Option<String>,
}

#[derive(Deserialize)]
struct SseMessageQuery {
    #[serde(rename = "sessionId")]
    session_id: String,
    token: Option<String>,
}

#[derive(Deserialize)]
struct SearchApiQuery {
    q: String,
    limit: Option<usize>,
    book: Option<String>,
    category: Option<String>,
    bold_only: Option<bool>,
    token: Option<String>,
}

#[derive(Deserialize)]
struct BooksApiQuery {
    filter: Option<String>,
    category: Option<String>,
    limit: Option<usize>,
    token: Option<String>,
}

#[derive(Deserialize)]
struct TocApiQuery {
    book: String,
    limit: Option<usize>,
    token: Option<String>,
}

#[derive(Deserialize)]
struct TextApiQuery {
    book: String,
    start_line: Option<i64>,
    count: Option<usize>,
    token: Option<String>,
}

#[derive(Serialize)]
struct ErrorBody {
    error: &'static str,
}

fn load_tokens() -> Vec<TokenEntry> {
    let mut out = Vec::new();
    // tokens.txt: one token per line, optional name after whitespace
    if let Ok(content) = std::fs::read_to_string("tokens.txt") {
        for line in content.lines() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let mut parts = line.splitn(2, char::is_whitespace);
            let token = parts.next().unwrap_or("").trim();
            if token.len() < 16 {
                continue;
            }
            let name = parts.next().unwrap_or("").trim();
            let name = if name.is_empty() {
                "unnamed".to_string()
            } else {
                name.to_string()
            };
            out.push(TokenEntry {
                token: token.to_string(),
                name,
            });
        }
    }
    // Fallback to single env token
    if out.is_empty() {
        if let Ok(t) = env::var("MCP_AUTH_TOKEN") {
            let t = t.trim();
            if t.len() >= 16 {
                out.push(TokenEntry {
                    token: t.to_string(),
                    name: "default".to_string(),
                });
            }
        }
    }
    out
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    dotenvy::dotenv().ok();
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "otzaria_mcp_server=info".into()),
        )
        .init();

    let port: u16 = env::var("PORT")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(8787);

    let tokens = load_tokens();
    if tokens.is_empty() {
        anyhow::bail!(
            "No valid tokens found. Configure MCP_AUTH_TOKEN in .env or tokens.txt (each line: token [name])."
        );
    }
    info!(count = tokens.len(), "Loaded MCP auth tokens");

    let otzaria_path = env::var("OTZARIA_PATH").ok();
    let public_url = env::var("PUBLIC_URL")
        .ok()
        .map(|s| s.trim_end_matches('/').to_string())
        .filter(|s| !s.is_empty());

    let default_limit: usize = env::var("DEFAULT_MAX_RESULTS")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(12)
        .clamp(1, 50);

    let library = OtzariaLibrary::open(otzaria_path.as_deref())?;

    let state = AppState {
        library: library.clone(),
        tokens: Arc::new(tokens),
        public_url,
        default_limit,
        sse_sessions: Arc::new(Mutex::new(HashMap::new())),
    };

    let cors = CorsLayer::new()
        .allow_origin(Any)
        .allow_methods(Any)
        .allow_headers(Any);

    let app = Router::new()
        .route("/health", get(health_handler))
        .route("/openapi.json", get(openapi_handler))
        // Streamable HTTP MCP (Claude Web, ChatGPT MCP, modern clients)
        .route("/mcp", post(mcp_http_handler).get(mcp_info_handler))
        .route(
            "/mcp/:path_token",
            post(mcp_http_path_token_handler).get(mcp_info_path_token_handler),
        )
        // Legacy SSE MCP transport
        .route("/sse", get(sse_handler))
        .route("/sse/:path_token", get(sse_path_token_handler))
        .route("/messages", post(sse_message_handler))
        .route("/messages/:path_token", post(sse_message_path_token_handler))
        // Direct REST mirror for ChatGPT Custom Actions
        .route("/api/status", get(api_status_handler))
        .route("/api/search", get(api_search_handler))
        .route("/api/books", get(api_books_handler))
        .route("/api/toc", get(api_toc_handler))
        .route("/api/text", get(api_text_handler))
        .layer(cors)
        .with_state(state.clone());

    // Background index watcher: reload Tantivy index when files change
    let watcher_lib = state.library.clone();
    tokio::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(5));
        loop {
            interval.tick().await;
            watcher_lib.refresh_index();
        }
    });

    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    info!("Otzaria Rust MCP server listening on http://{}", addr);
    let listener = tokio::net::TcpListener::bind(addr).await?;
    axum::serve(listener, app).await?;
    Ok(())
}

fn verify_token(expected: &str, provided: Option<&str>) -> bool {
    let Some(candidate) = provided.map(str::trim).filter(|s| !s.is_empty()) else {
        return false;
    };
    let a = expected.as_bytes();
    let b = candidate.as_bytes();
    if a.len() != b.len() {
        return false;
    }
    a.ct_eq(b).into()
}

fn token_matches(tokens: &[TokenEntry], candidate: &str) -> bool {
    let candidate = candidate.trim();
    if candidate.is_empty() {
        return false;
    }
    for te in tokens {
        if te.token.len() == candidate.len()
            && te.token.as_bytes().ct_eq(candidate.as_bytes()).into()
        {
            return true;
        }
    }
    false
}

fn is_authorized(
    tokens: &[TokenEntry],
    headers: &HeaderMap,
    query_token: Option<&str>,
    path_token: Option<&str>,
) -> bool {
    if let Some(p) = path_token {
        if token_matches(tokens, p) {
            return true;
        }
    }
    if let Some(auth_val) = headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
    {
        if let Some(bearer) = auth_val
            .strip_prefix("Bearer ")
            .or_else(|| auth_val.strip_prefix("bearer "))
        {
            if token_matches(tokens, bearer) {
                return true;
            }
        }
    }
    if let Some(api_key) = headers.get("x-api-key").and_then(|v| v.to_str().ok()) {
        if token_matches(tokens, api_key) {
            return true;
        }
    }
    if let Some(q) = query_token {
        if token_matches(tokens, q) {
            return true;
        }
    }
    false
}

fn unauthorized() -> Response {
    (
        StatusCode::UNAUTHORIZED,
        Json(ErrorBody {
            error: "Unauthorized: valid MCP token required",
        }),
    )
        .into_response()
}

async fn health_handler() -> Json<Value> {
    Json(json!({
        "status": "ok",
        "service": "otzaria-mcp-server",
        "protocol": "mcp-2025-03-26"
    }))
}

async fn mcp_info_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<AuthQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    Json(json!({
        "name": "otzaria-mcp-server",
        "status": "ready",
        "transport": "streamable-http",
        "endpoint": "/mcp"
    }))
    .into_response()
}

async fn mcp_info_path_token_handler(
    State(state): State<AppState>,
    Path(path_token): Path<String>,
    headers: HeaderMap,
    Query(q): Query<AuthQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), Some(&path_token)) {
        return unauthorized();
    }
    Json(json!({
        "name": "otzaria-mcp-server",
        "status": "ready",
        "transport": "streamable-http"
    }))
    .into_response()
}

async fn mcp_http_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<AuthQuery>,
    Json(payload): Json<Value>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    match handle_jsonrpc(&state, payload).await {
        Some(resp) => Json(resp).into_response(),
        None => StatusCode::ACCEPTED.into_response(),
    }
}

async fn mcp_http_path_token_handler(
    State(state): State<AppState>,
    Path(path_token): Path<String>,
    headers: HeaderMap,
    Query(q): Query<AuthQuery>,
    Json(payload): Json<Value>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), Some(&path_token)) {
        return unauthorized();
    }
    match handle_jsonrpc(&state, payload).await {
        Some(resp) => Json(resp).into_response(),
        None => StatusCode::ACCEPTED.into_response(),
    }
}

async fn sse_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<AuthQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    open_sse_stream(state, "/messages".to_string()).into_response()
}

async fn sse_path_token_handler(
    State(state): State<AppState>,
    Path(path_token): Path<String>,
    headers: HeaderMap,
    Query(q): Query<AuthQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), Some(&path_token)) {
        return unauthorized();
    }
    open_sse_stream(state, format!("/messages/{}", path_token)).into_response()
}

fn open_sse_stream(
    state: AppState,
    msg_base: String,
) -> Sse<impl Stream<Item = Result<Event, Infallible>>> {
    let session_id = Uuid::new_v4().to_string();
    let guard = SseSessionGuard {
        sessions: state.sse_sessions.clone(),
        id: session_id.clone(),
    };
    let (tx, rx) = mpsc::channel::<Value>(64);

    if let Ok(mut map) = state.sse_sessions.lock() {
        map.insert(session_id.clone(), tx.clone());
    }

    let endpoint_url = format!("{msg_base}?sessionId={session_id}");
    tokio::spawn(async move {
        let _ = tx
            .send(json!({ "_event": "endpoint", "data": endpoint_url }))
            .await;
    });

    let stream = futures_util::StreamExt::map(ReceiverStream::new(rx), move |msg| {
        let _session_lifetime = &guard;
        if msg.get("_event").and_then(|v| v.as_str()) == Some("endpoint") {
            let data = msg.get("data").and_then(|v| v.as_str()).unwrap_or("");
            Ok(Event::default().event("endpoint").data(data.to_string()))
        } else {
            Ok(Event::default().event("message").data(msg.to_string()))
        }
    });

    Sse::new(stream).keep_alive(
        KeepAlive::new()
            .interval(Duration::from_secs(15))
            .text("ping"),
    )
}

async fn sse_message_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<SseMessageQuery>,
    Json(payload): Json<Value>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    dispatch_sse_message(state, q.session_id, payload).await
}

async fn sse_message_path_token_handler(
    State(state): State<AppState>,
    Path(path_token): Path<String>,
    headers: HeaderMap,
    Query(q): Query<SseMessageQuery>,
    Json(payload): Json<Value>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), Some(&path_token)) {
        return unauthorized();
    }
    dispatch_sse_message(state, q.session_id, payload).await
}

async fn dispatch_sse_message(state: AppState, session_id: String, payload: Value) -> Response {
    let sender = state
        .sse_sessions
        .lock()
        .ok()
        .and_then(|m| m.get(&session_id).cloned());
    let Some(tx) = sender else {
        return (StatusCode::NOT_FOUND, Json(json!({ "error": "Unknown sessionId" }))).into_response();
    };
    if let Some(resp) = handle_jsonrpc(&state, payload).await {
        if let Err(err) = tx.send(resp).await {
            warn!(error = %err, "Failed to push SSE reply");
            if let Ok(mut m) = state.sse_sessions.lock() {
                m.remove(&session_id);
            }
        }
    }
    StatusCode::ACCEPTED.into_response()
}

async fn handle_jsonrpc(state: &AppState, payload: Value) -> Option<Value> {
    let method = payload.get("method").and_then(|v| v.as_str()).unwrap_or("");
    let id = payload.get("id").cloned();

    // Notifications have no id and expect no response body
    if id.is_none() || method.starts_with("notifications/") {
        return None;
    }
    let id = id.unwrap();

    let result = match method {
        "initialize" => Ok(json!({
            "protocolVersion": "2025-03-26",
            "instructions": chat_guidance()["instructions"],
            "capabilities": {
                "tools": {}
            },
            "serverInfo": {
                "name": "otzaria-mcp-server",
                "version": "0.1.0"
            }
        })),
        "ping" => Ok(json!({})),
        "tools/list" => Ok(json!({ "tools": mcp_tools_schema() })),
        "tools/call" => {
            let params = payload.get("params").cloned().unwrap_or_else(|| json!({}));
            let tool_name = params.get("name").and_then(|v| v.as_str()).unwrap_or("");
            let args = params.get("arguments").cloned().unwrap_or_else(|| json!({}));
            call_mcp_tool(state, tool_name, &args)
        }
        _ => Err((-32601, format!("Method not found: {method}"))),
    };

    Some(match result {
        Ok(res) => json!({
            "jsonrpc": "2.0",
            "id": id,
            "result": res
        }),
        Err((code, message)) => json!({
            "jsonrpc": "2.0",
            "id": id,
            "error": {
                "code": code,
                "message": message
            }
        }),
    })
}

fn chat_guidance() -> Value {
    serde_json::from_str(include_str!("../installer/chat-guidance.json"))
        .expect("embedded chat guidance must be valid JSON")
}

fn mcp_tools_schema() -> Value {
    let mut tools = json!([
        {
            "name": "search_otzaria",
            "description": "Search the local Otzaria Jewish library using Tantivy index (Schema 10/11/12) with automatic hydration from seforim.db.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "query": { "type": "string", "description": "Hebrew or Aramaic search query" },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 50, "description": "Maximum number of hits to return" },
                    "book": { "type": "string", "description": "Optional book title filter" },
                    "category": { "type": "string", "description": "Optional category/topic filter" },
                    "bold_only": { "type": "boolean", "description": "If true and supported by Schema 12, search only bold/header text (textBold)" }
                },
                "required": ["query"]
            }
        },
        {
            "name": "list_books",
            "description": "List or filter books from seforim.db.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "filter": { "type": "string", "description": "Optional substring filter on book title" },
                    "category": { "type": "string", "description": "Optional category filter" },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 100 }
                }
            }
        },
        {
            "name": "get_book_toc",
            "description": "Fetch the table of contents / section headings of a book by ID or title.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "book": { "type": "string", "description": "Book ID or title" },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 200 }
                },
                "required": ["book"]
            }
        },
        {
            "name": "get_text",
            "description": "Read consecutive lines from a specific book in seforim.db (read-only).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "book": { "type": "string", "description": "Book ID or title" },
                    "start_line": { "type": "integer", "minimum": 0, "description": "Starting line index" },
                    "count": { "type": "integer", "minimum": 1, "maximum": 120, "description": "Number of lines to read" }
                },
                "required": ["book"]
            }
        },
        {
            "name": "get_library_status",
            "description": "Inspect Otzaria library paths, seforim.db table mapping, and Tantivy schema version.",
            "inputSchema": {
                "type": "object",
                "properties": {}
            }
        }
    ]);
    let guidance = chat_guidance();
    if let Some(items) = tools.as_array_mut() {
        for tool in items {
            if let Some(name) = tool.get("name").and_then(Value::as_str) {
                if let Some(description) = guidance["descriptions"].get(name) {
                    tool["description"] = description.clone();
                    tool["annotations"] = json!({ "readOnlyHint": true });
                }
            }
        }
    }
    tools
}

fn call_mcp_tool(state: &AppState, name: &str, args: &Value) -> Result<Value, (i32, String)> {
    let data = match name {
        "search_otzaria" => {
            let q = args
                .get("query")
                .and_then(|v| v.as_str())
                .ok_or((-32602, "Missing required argument: query".to_string()))?;
            let limit = args
                .get("limit")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .unwrap_or(state.default_limit);
            let book = args.get("book").and_then(|v| v.as_str());
            let category = args.get("category").and_then(|v| v.as_str());
            let bold_only = args
                .get("bold_only")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let hits = state
                .library
                .search(q, limit, book, category, bold_only)
                .map_err(|e| (-32000, e.to_string()))?;
            json!({ "query": q, "count": hits.len(), "results": hits })
        }
        "list_books" => {
            let filter = args.get("filter").and_then(|v| v.as_str());
            let category = args.get("category").and_then(|v| v.as_str());
            let limit = args
                .get("limit")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .unwrap_or(30);
            let books = state
                .library
                .list_books(filter, category, limit)
                .map_err(|e| (-32000, e.to_string()))?;
            json!({ "count": books.len(), "books": books })
        }
        "get_book_toc" => {
            let book = args
                .get("book")
                .and_then(|v| v.as_str())
                .ok_or((-32602, "Missing required argument: book".to_string()))?;
            let limit = args
                .get("limit")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .unwrap_or(80);
            let (meta, toc) = state
                .library
                .get_book_toc(book, limit)
                .map_err(|e| (-32000, e.to_string()))?;
            json!({ "book": meta, "count": toc.len(), "toc": toc })
        }
        "get_text" => {
            let book = args
                .get("book")
                .and_then(|v| v.as_str())
                .ok_or((-32602, "Missing required argument: book".to_string()))?;
            let start_line = args.get("start_line").and_then(|v| v.as_i64()).unwrap_or(0);
            let count = args
                .get("count")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .unwrap_or(25);
            let (meta, lines) = state
                .library
                .get_text(book, start_line, count)
                .map_err(|e| (-32000, e.to_string()))?;
            json!({ "book": meta, "start_line": start_line, "count": lines.len(), "lines": lines })
        }
        "get_library_status" => state.library.status(),
        _ => return Err((-32602, format!("Unknown tool: {name}"))),
    };

    Ok(json!({
        "content": [
            {
                "type": "text",
                "text": serde_json::to_string_pretty(&data).unwrap_or_default()
            }
        ],
        "structuredContent": data,
        "isError": false
    }))
}

async fn api_status_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<AuthQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    Json(state.library.status()).into_response()
}

async fn api_search_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<SearchApiQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    match state.library.search(
        &q.q,
        q.limit.unwrap_or(state.default_limit),
        q.book.as_deref(),
        q.category.as_deref(),
        q.bold_only.unwrap_or(false),
    ) {
        Ok(results) => Json(json!({ "query": q.q, "count": results.len(), "results": results })).into_response(),
        Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, Json(json!({ "error": e.to_string() }))).into_response(),
    }
}

async fn api_books_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<BooksApiQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    match state
        .library
        .list_books(q.filter.as_deref(), q.category.as_deref(), q.limit.unwrap_or(30))
    {
        Ok(books) => Json(json!({ "count": books.len(), "books": books })).into_response(),
        Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, Json(json!({ "error": e.to_string() }))).into_response(),
    }
}

async fn api_toc_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<TocApiQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    match state.library.get_book_toc(&q.book, q.limit.unwrap_or(80)) {
        Ok((meta, toc)) => Json(json!({ "book": meta, "count": toc.len(), "toc": toc })).into_response(),
        Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, Json(json!({ "error": e.to_string() }))).into_response(),
    }
}

async fn api_text_handler(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(q): Query<TextApiQuery>,
) -> Response {
    if !is_authorized(state.tokens.as_slice(), &headers, q.token.as_deref(), None) {
        return unauthorized();
    }
    match state
        .library
        .get_text(&q.book, q.start_line.unwrap_or(0), q.count.unwrap_or(25))
    {
        Ok((book, lines)) => Json(json!({ "book": book, "count": lines.len(), "lines": lines })).into_response(),
        Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, Json(json!({ "error": e.to_string() }))).into_response(),
    }
}

async fn openapi_handler(State(state): State<AppState>) -> Json<Value> {
    let server_url = state
        .public_url
        .clone()
        .unwrap_or_else(|| "https://YOUR-TUNNEL.trycloudflare.com".to_string());
    Json(json!({
        "openapi": "3.1.0",
        "info": {
            "title": "Otzaria Local Library API",
            "version": "0.1.0",
            "description": "Read-only search and retrieval API over local Otzaria seforim.db and Tantivy index."
        },
        "servers": [{ "url": server_url }],
        "components": {
            "securitySchemes": {
                "bearerAuth": { "type": "http", "scheme": "bearer" }
            }
        },
        "security": [{ "bearerAuth": [] }],
        "paths": {
            "/api/search": {
                "get": {
                    "operationId": "searchOtzaria",
                    "summary": "Search Otzaria library",
                    "parameters": [
                        { "name": "q", "in": "query", "required": true, "schema": { "type": "string" } },
                        { "name": "limit", "in": "query", "schema": { "type": "integer", "default": 12 } },
                        { "name": "book", "in": "query", "schema": { "type": "string" } },
                        { "name": "category", "in": "query", "schema": { "type": "string" } },
                        { "name": "bold_only", "in": "query", "schema": { "type": "boolean", "default": false } }
                    ],
                    "responses": { "200": { "description": "Search hits" } }
                }
            },
            "/api/books": {
                "get": {
                    "operationId": "listBooks",
                    "summary": "List books in seforim.db",
                    "parameters": [
                        { "name": "filter", "in": "query", "schema": { "type": "string" } },
                        { "name": "category", "in": "query", "schema": { "type": "string" } },
                        { "name": "limit", "in": "query", "schema": { "type": "integer", "default": 30 } }
                    ],
                    "responses": { "200": { "description": "Book catalog entries" } }
                }
            },
            "/api/toc": {
                "get": {
                    "operationId": "getBookToc",
                    "summary": "Get table of contents for a book",
                    "parameters": [
                        { "name": "book", "in": "query", "required": true, "schema": { "type": "string" } },
                        { "name": "limit", "in": "query", "schema": { "type": "integer", "default": 80 } }
                    ],
                    "responses": { "200": { "description": "TOC entries" } }
                }
            },
            "/api/text": {
                "get": {
                    "operationId": "getBookText",
                    "summary": "Read lines from a book",
                    "parameters": [
                        { "name": "book", "in": "query", "required": true, "schema": { "type": "string" } },
                        { "name": "start_line", "in": "query", "schema": { "type": "integer", "default": 0 } },
                        { "name": "count", "in": "query", "schema": { "type": "integer", "default": 25 } }
                    ],
                    "responses": { "200": { "description": "Book lines" } }
                }
            },
            "/api/status": {
                "get": {
                    "operationId": "getLibraryStatus",
                    "summary": "Inspect index and database status",
                    "responses": { "200": { "description": "Library diagnostics" } }
                }
            }
        }
    }))
}

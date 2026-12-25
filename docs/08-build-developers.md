# 8. בנייה מחדש למפתחים

## דרישות

- Rust toolchain (stable, x86_64-pc-windows-gnu) — at `C:\Users\משתמש\.rustup\toolchains\stable-x86_64-pc-windows-gnu` (~2.03 GB including rustup).
- MinGW toolchain — MSYS2 at `C:\msys64\mingw64\bin` (~1.29 GB). Install via winget: `winget install MSYS2.MSYS2`, then `pacman -S mingw-w64-x86_64-toolchain`.
- NetFree CA bundle: `certs\ca-bundle.pem`.
- Otzaria data: `C:\ProgramData\otzaria`.
- NetFree CA bundle: `certs\ca-bundle.pem`.
- Otzaria data: `C:\ProgramData\otzaria`.

## פקודות build

```powershell
# env (see scripts/build-gnu.ps1)
$env:PATH = "C:\msys64\mingw64\bin;C:\Users\משתמש\.rustup\toolchains\stable-x86_64-pc-windows-gnu\bin;$env:PATH"
$env:CC = "C:\msys64\mingw64\bin\gcc.exe"
$env:AR = "C:\msys64\mingw64\bin\ar.exe"
$env:CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER = "C:\msys64\mingw64\bin\gcc.exe"
$env:RUSTC = "C:\Users\משתמש\.rustup\toolchains\stable-x86_64-pc-windows-gnu\bin\rustc.exe"
$env:CARGO_HTTP_CAINFO = "C:\otzaria-mcp\certs\ca-bundle.pem"
$env:SSL_CERT_FILE = "C:\otzaria-mcp\certs\ca-bundle.pem"
$env:CARGO_HTTP_CHECK_REVOKE = "false"
cargo build --release
```

Or simply: `powershell -File scripts\build-gnu.ps1`

Output: `target\release\otzaria-mcp-server.exe` (~14MB stripped).

## מבנה קוד המקור

```
C:\otzaria-mcp\
├── Cargo.toml          # deps, profile (strip=true, lto=false)
├── src\
│   ├── main.rs         # axum server, routes, JSON-RPC, tools schema, handlers
│   └── library.rs      # OtzariaLibrary: paths, db, tantivy, search, books, toc, text
├── scripts\
│   ├── build-gnu.ps1   # build with MinGW
│   ├── start-all.ps1   # dev start (server + tunnel) using target\release binary
│   └── setup-certs.ps1 # generate certs bundle
├── certs\              # ca-bundle.pem, netfree-etrog-ca.pem
├── kit\                # shareable package
└── .env                # dev token/port
```

## תלויות (Cargo.toml)

anyhow, axum 0.7, dotenvy 0.15, futures-util, rusqlite 0.32 (bundled), serde/serde_json, subtle 2.6, tantivy 0.26 (zstd-compression), tokio 1.40 (full), tokio-stream, tower-http 0.5 (cors), tracing, uuid 1.10 (v4), walkdir 2.5, zstd 0.13.

## הוספת כלי חדש

1. Add to `mcp_tools_schema()` in main.rs (name, description, inputSchema).
2. Add arm in `call_mcp_tool` match.
3. Add library method in library.rs if needed.
4. Add REST endpoint + OpenAPI path if exposing to GPT Actions.
5. Rebuild + test.

## Ports/env

- `PORT` (default 8787)
- `MCP_AUTH_TOKEN` (≥16)
- `OTZARIA_PATH` (optional override)
- `PUBLIC_URL` (optional, for OpenAPI server URL)
- `DEFAULT_MAX_RESULTS` (1-50, default 12)
- `TUNNEL_PROTOCOL` (http2/auto)

## Dev start

`powershell -File scripts\start-all.ps1` (uses target\release binary, writes ACTIVE_URL.txt at project root).

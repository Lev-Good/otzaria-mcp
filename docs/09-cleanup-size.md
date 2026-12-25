# 9. ניקוי וגודל

## מה נמחק

- `Documents\Otzaria-MCP` (398MB) — גרסה ישנה (tiny_http, 3 tools).
- `C:\otzaria-mcp\target` (1017MB) — build artifacts.
- `C:\otzaria-mcp\toolchain` (950MB) — MinGW toolchain.
- Root intermediate: `ACTIVE_URL.txt`, `tunnel.log`.
- Temp: `/c/temp/listproc.ps1`, `/tmp/kit-run.log`.
- Freed ~2.4GB.

## מה נשאר

- Source: `src\` (main.rs, library.rs)
- `Cargo.toml`, `Cargo.lock`
- `scripts\` (build-gnu.ps1, start-all.ps1, setup-certs.ps1)
- `certs\` (ca-bundle.pem, netfree-etrog-ca.pem)
- `.env` (token + port) — do not delete
- `kit\` + `Otzaria-MCP-kit.zip`
- `cloudflared.exe`, `README-HE.md`
- `2-START.bat`, `3-FIX-CERTS.bat`
- `docs\` (this folder)

## גדלים

- Binary (stripped): ~14MB
- cloudflared.exe: ~54MB
- kit folder total: ~68MB
- ZIP (compressed): ~24MB
- Project total after cleanup: ~145MB
- Otzaria data (untouched): `C:\ProgramData\otzaria` ~12GB (index 3.7GB, books 5.4GB)

## הערה על ProgramData

- `C:\ProgramData\otzaria` **לא נגוע**. כל הנתונים (seforim.db + index) остаются на месте.
- השרת קורא read-only. אין копирование.
- גיבויים (`Documents\אוצריא - גיבויים`) left untouched.

## מה לא נמחק בכוונה

- `.env` (token) — needed.
- `kit\` + ZIP — packaged deliverable.
- `certs\` — needed for NetFree.
- Source + scripts — for rebuild.
- `Cargo.lock` — reproducible builds.

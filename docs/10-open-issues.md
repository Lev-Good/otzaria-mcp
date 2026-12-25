# 10. בעיות פתוחות והמשך מומלץ

## בעיות פתוחות

1. **Rebuild requires toolchain restore** — MinGW (MSYS2) + Rust needed; installed for this build (~?GB) and can be deleted after. See 08.
2. **No automated tests** — only manual end-to-end (initialize, tools/list, search, 401, multi-token).
3. **Quick tunnel URL changes every run** — permanent tunnel (otzaria.levtov.uk) intentionally deferred for now; keep using quick tunnel and re-paste URL.
4. **No rate limiting / audit log** — single shared server; multi-token supported (see tokens.txt) but no per-user rate limits.
5. **Token in URL path** may leak via logs/proxies — prefer `Authorization: Bearer` header (supported); path token kept for backward compat.
6. **Old kit path `%LOCALAPPDATA%\OtzariaMCP\token.txt`** — legacy; not used by current kit but may confuse.

## מה נסגר / יושם

- ChatGPT custom MCP does **not** require Business/Enterprise; worked on a regular account (earlier claim was wrong).
- GPT error "שירות הדרוש ליצירת האפליקציה אינו זמין באופן זמני" resolved itself.
- Index changes are detected (mtime of index files) and reloaded automatically (see 03).
- Auto-restart of server/cloudflared on crash (see 06).
- Multi-token support (tokens.txt + tokens.cmd) (see 05/06).

## המשך מומלץ (follow-ups)

- Add named Cloudflare tunnel + custom domain for stable URL (deferred by decision).
- Add basic tests (cargo test) for library search + auth + multi-token.
- Add rate limiting and request logging.
- Document rebuild steps with toolchain download links.
- Consider per-user rate limits if sharing beyond friends.
- Verify GPT Custom Actions availability and update 07 doc accordingly.
- Consider adding more tools (e.g., search by reference, full-text export) only if requested.

## סטטוס נוכחי

- Packaging complete and tested end-to-end (public URL, header auth, 401, search).
- Auto-restart and index reload implemented and observed.
- Multi-token implemented and tested.
- Cleanup complete; ~2.4GB freed (plus toolchain to be removed).
- Ready for user: run `kit\fix-certs.cmd` (admin, once) then `kit\start.cmd`.

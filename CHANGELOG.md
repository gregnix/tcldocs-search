# tcldocs::search — Changelog

## Unreleased

### Fixed

- **Tcl 9**: `package require Tcl 8.6` changed to `8.6-` in module
  and CLI.
- **Category**: read from the content table via a LEFT JOIN
  (`cat_table`, `cat_key`, `cat_ref`) instead of the FTS5 table,
  which has no category column. The `manindex` defaults now match
  the real tcltk-manindex schema (`fts.page_name`, `manpage.section`).
- **Errors**: a failing source no longer produces a fake `<error>`
  hit; `find` raises a Tcl error with `-errorcode {TCLDOCS SEARCH ...}`.
- `find` rejects an odd option list; removed a dead, fragile
  `lsort -index` call.
- **CLI**: module lookup no longer relies on `~` (not expanded in
  Tcl 9) and also checks `PREFIX/lib/tcltk/tm` used by `make install`.
- **Tests**: mini manindex DB mirrors the real schema; new tests for
  categories and error propagation; temp dir no longer hard-coded.

## 2026-05-15 — 0.1 initial release

### Added

- **Module** `lib/tm/tcldocs/search-0.1.tm` — cross-source FTS5
  search engine. Public API: `find`, `config`, `sources`, `autoConfig`,
  `closeAll`. Adapter pattern: each source has a DB path, an FTS5
  table name, a ref column, an optional category column and a
  snippet column — all overridable via `config`.
- **CLI** `bin/tcldocs-search` — text / Markdown / JSON output,
  `--source` filter, `--limit`, `--snippet` length, environment
  variable overrides (`TCLDOCS_GLOSSARY_DB`, `TCLDOCS_MANINDEX_DB`),
  `--list-sources` for inspection.
- **Auto-discovery** of `glossary.db` and `manindex.db` at standard
  paths (`~/lib/tcltk/tcltk-<name>/<name>.db`,
  `/usr/local/share/tcltk-<name>/<name>.db`, …).
- **Tests** `tests/test-search.tcl` — 10 tests with self-built mini
  DBs in a temp directory, headless, self-skipping on missing
  `tdbc::sqlite3` or FTS5.
- **Makefile** with `install` / `install-user` / `uninstall` / `test`
  targets.
- **README.md** with quick-start, configuration, expected schemas,
  CLI examples, integration patterns for mdhelp / man-viewer.

### Architecture

Adapter-based: every source is configured independently and queried
independently with its own FTS5 table. Results are merged in Tcl,
sorted globally by FTS5 rank (lower = better), and truncated to the
overall `-limit`. Per-source over-fetch (up to 50) keeps the merged
top-N reasonable when one source dominates.

User code can add new sources at runtime:

```tcl
tcldocs::search::config notes db        ~/notes.db
tcldocs::search::config notes fts_table notes_fts
tcldocs::search::config notes ref_col   title
```

### Default source configurations

- **glossary** — `terms_fts`, ref `term`, category `category`,
  snippet `en_definition`. Matches the `tcltk-glossary` schema.
- **manindex** — `pages_fts`, ref `name`, category `section`,
  snippet `summary`. Matches the `tcltk-manindex` schema.

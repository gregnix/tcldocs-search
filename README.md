# tcldocs::search

Cross-source FTS5 full-text search over the Tcl/Tk Docu-Stack databases.
Searches `tcltk-glossary` and `tcltk-manindex` (and any user-added
SQLite+FTS5 source) in one call, ranked by relevance, with snippet
extraction.

**Version:** 0.1

## What it is

A single Tcl module (`tcldocs::search 0.1`) plus a CLI wrapper
(`tcldocs-search`). The module provides four public procedures:

| Proc | Purpose |
|------|---------|
| `tcldocs::search::find` | Run a query, get hits as a list of dicts |
| `tcldocs::search::config` | Configure a source (DB path + FTS5 table) |
| `tcldocs::search::sources` | List configured sources and their DB paths |
| `tcldocs::search::autoConfig` | Discover DBs at standard paths |

## Quick start

```tcl
package require tcldocs::search

# Auto-discover glossary.db and manindex.db at standard paths
tcldocs::search::autoConfig

# Search both sources, top 10 hits
foreach h [tcldocs::search::find "foreach" -limit 10] {
    puts "[dict get $h source]: [dict get $h ref]"
    puts "  [dict get $h snippet]"
}
```

CLI equivalent:

```bash
tcldocs-search foreach
tcldocs-search foreach --source glossary
tcldocs-search "regular expression" --md
tcldocs-search "encoding" --json | jq
tcldocs-search --list-sources
```

## Result format

`tcldocs::search::find` returns a list of dicts, each with:

| Key | Value |
|-----|-------|
| `source` | `glossary`, `manindex`, or a user-registered name |
| `ref` | Term name (glossary) or page name (manindex) |
| `category` | Bilingual category (glossary) or section number (manindex), read from the content table (empty if unset) |
| `snippet` | Highlighted snippet from the FTS5 match, with `<b>...</b>` around hits |
| `rank` | FTS5 rank (lower = better match) |
| `id` | Numeric row id in the source DB |

## Configuration

### Auto-discovery paths (in order)

For each source NAME (`glossary`, `manindex`):

1. Environment variable `TCLDOCS_<NAME>_DB`
2. `~/lib/tcltk/tcltk-<NAME>/<NAME>.db`
3. `/usr/local/share/tcltk-<NAME>/<NAME>.db`
4. `/usr/share/tcltk-<NAME>/<NAME>.db`
5. `~/.tcltk-<NAME>.db`

First match wins.

### Explicit configuration

```tcl
tcldocs::search::config glossary db /path/to/glossary.db
tcldocs::search::config manindex db /path/to/manindex.db
```

### Adding a custom source

Any SQLite database with an FTS5 virtual table can be added:

```tcl
tcldocs::search::config notes db        ~/notes/notes.db
tcldocs::search::config notes fts_table notes_fts
tcldocs::search::config notes ref_col   title
tcldocs::search::config notes cat_col   tag       ;# or empty string for none
tcldocs::search::config notes snippet_col content
```

If the category is not stored in the FTS5 table but in a content
table, name that table and the join columns:

```tcl
tcldocs::search::config notes cat_table notes     ;# table holding cat_col
tcldocs::search::config notes cat_key   id        ;# column in cat_table
tcldocs::search::config notes cat_ref   rowid     ;# column in fts_table
```

This yields `LEFT JOIN notes AS c ON c.id = notes_fts.rowid`.

## Errors

`find` raises a Tcl error when a source fails (unknown source, missing
table, invalid FTS5 query, ...). The message names the source and the
`-errorcode` starts with `TCLDOCS SEARCH`. No error is hidden as a hit.

Then `tcldocs::search::find foo` searches glossary + manindex + notes.

## Expected schema

The library assumes each source DB has an FTS5 virtual table with at
minimum a `ref_col` column (term name / page name) plus content columns
the FTS5 index covers.

### Default for `glossary`

```sql
CREATE VIRTUAL TABLE terms_fts USING fts5(
    term, en_definition, de_definition, en_example, de_example,
    content='terms', content_rowid='id'
);
```

Category: `terms.category`, joined on `terms.id = terms_fts.rowid`.

If your `glossary.db` uses different table or column names, override
via `tcldocs::search::config glossary ...`.

### Default for `manindex`

As written by tcltk-manindex (`lib/indexer-1.0.tm`):

```sql
CREATE VIRTUAL TABLE fts USING fts5(
    page_name UNINDEXED, cmd_name UNINDEXED,
    content, content_type UNINDEXED
);
```

Category: `manpage.section`, joined on `manpage.name = fts.page_name`.

## CLI

```
tcldocs-search QUERY [OPTIONS]

Options:
  --json              JSON output
  --md                Markdown output
  --text              Plain text (default)
  --source NAME       Only search one source
  --limit N           Maximum hits (default 20)
  --snippet N         Words per snippet (default 12)
  --glossary-db PATH  Override glossary DB path
  --manindex-db PATH  Override manindex DB path
  --list-sources      Show configured sources and exit
  -h, --help          This help
```

### Text output (default)

```
$ tcldocs-search foreach
  1. [glossary] foreach [Kontrollstrukturen / Control Structures]
     Iterates over one or more lists.
  2. [manindex] foreach [n]
     Iterate over the elements of one or more lists
```

### Markdown output

```
$ tcldocs-search foreach --md
# Search results for `foreach`

## glossary
- **foreach** — _Kontrollstrukturen / Control Structures_
  Iterates over one or more **foreach** lists.

## manindex
- **foreach** — _n_
  Iterate over the elements of one or more lists
```

### JSON output

```
$ tcldocs-search foreach --json | jq
[
  {
    "source": "glossary",
    "ref": "foreach",
    "category": "Kontrollstrukturen / Control Structures",
    "snippet": "Iterates over one or more lists.",
    "rank": -1.2345,
    "id": 142
  },
  ...
]
```

## Installation

```bash
make install         # system-wide (sudo)
make install-user    # ~/lib/tcl/tm/tcldocs/ + ~/.local/bin/
make uninstall
make test
```

After install:

```bash
which tcldocs-search   # /usr/local/bin/tcldocs-search
tclsh -c 'package require tcldocs::search; puts ok'
```

## Tests

```bash
tclsh tests/test-search.tcl
```

14 tests, headless, no external dependencies beyond `tdbc::sqlite3`
and SQLite with FTS5 support (standard on most Linux distributions).
Builds two mini DBs in a temporary directory and exercises
the full API. Self-skipping (exit code 2) when dependencies are
missing.

## Architecture

```
                ┌──────────────────────────┐
                │  tcldocs::search 0.1     │
                │  (find / config / sources)│
                └────────┬─────────────────┘
                         │
            ┌────────────┴───────────────┐
            │                            │
     ┌──────▼──────┐              ┌──────▼──────┐
     │ glossary.db │              │ manindex.db │
     │  terms_fts  │              │     fts     │
     └─────────────┘              └─────────────┘
```

Each source is queried independently with its own FTS5 table. Hits
are merged and sorted globally by rank. No cross-source join — every
result carries a `source` field so consumers can route follow-up
actions (e.g. open in glossary GUI vs. man-viewer).

## Integration with the Tcl/Tk Docu-Stack

### From mdhelp / man-viewer

```tcl
package require tcldocs::search
tcldocs::search::autoConfig

# A "look up in stack" context-menu action:
proc lookupInStack {term} {
    set hits [tcldocs::search::find $term -limit 5]
    foreach h $hits {
        switch -- [dict get $h source] {
            glossary { tools::launchApp glossary --search [dict get $h ref] }
            manindex { tools::launchApp nroffide --search [dict get $h ref] }
        }
    }
}
```

### From the shell

```bash
# Find Tcl info on something
tcldocs-search "regular expression"

# Pipe to less
tcldocs-search foreach --md | less

# Programmatic
tcldocs-search encoding --json | jq -r '.[] | "\(.source)\t\(.ref)"'
```

## License

MIT — see `LICENSE`.

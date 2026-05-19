# tcldocs::search 0.1
#
# Cross-source FTS5 search over the Tcl/Tk Docu-Stack databases
# (glossary.db, manindex.db). Adapter-based: each source is configured
# with a DB path, an FTS5 table name and a snippet column. Sources can
# be queried individually or together.
#
# Public API (procedure-style, namespace ::tcldocs::search):
#
#   tcldocs::search::config $source $key $value
#   tcldocs::search::sources
#   tcldocs::search::find    $query ?-source NAME? ?-limit N? ?-snippet N?
#
# Result: list of dicts, each with keys:
#   source     -- "glossary" | "manindex" | ... (the source name)
#   ref        -- term name or page name (primary identifier)
#   category   -- optional category (glossary) or section (manindex)
#   snippet    -- highlighted snippet from the FTS5 match
#   rank       -- FTS5 rank (lower = better match in bm25 ordering)
#   id         -- numeric row id in the source DB
#
# Built-in source defaults:
#   glossary -> table terms_fts,  ref column "term",     category column "category"
#   manindex -> table pages_fts,  ref column "name",     category column "section"
#
# Both can be overridden via `tcldocs::search::config`.

package require Tcl 8.6
package require tdbc::sqlite3

namespace eval ::tcldocs::search {
    namespace export config sources find

    # Per-source configuration. Map of source-name -> dict.
    variable config
    array set config {}

    # Cached DB handles (lazy connect).
    variable handles
    array set handles {}

    # Default configurations
    variable defaults {
        glossary {
            db          ""
            fts_table   terms_fts
            ref_col     term
            cat_col     category
            snippet_col en_definition
        }
        manindex {
            db          ""
            fts_table   pages_fts
            ref_col     name
            cat_col     section
            snippet_col summary
        }
    }
}

# ---------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------
proc ::tcldocs::search::config {source args} {
    variable config
    variable defaults
    variable handles

    # Initialize from defaults on first touch
    if {![info exists config($source)]} {
        if {[dict exists $defaults $source]} {
            set config($source) [dict get $defaults $source]
        } else {
            set config($source) {db "" fts_table "" ref_col "" cat_col "" snippet_col ""}
        }
    }

    if {[llength $args] == 0} {
        return $config($source)
    }
    if {[llength $args] == 1} {
        return [dict get $config($source) [lindex $args 0]]
    }
    if {[llength $args] % 2 != 0} {
        return -code error "config: expected key/value pairs"
    }

    foreach {k v} $args {
        dict set config($source) $k $v
    }

    # If db path changed, drop cached handle
    if {[info exists handles($source)]} {
        catch { $handles($source) close }
        unset handles($source)
    }
    return $config($source)
}

# Convenience: discover sources from environment + standard paths
proc ::tcldocs::search::autoConfig {} {
    variable defaults
    set discovered {}

    foreach {src dflt} $defaults {
        set envVar [string toupper "TCLDOCS_${src}_DB"]
        set candidates [list]

        if {[info exists ::env($envVar)]} {
            lappend candidates $::env($envVar)
        }
        # Standard locations -- in priority order
        lappend candidates \
            [file join $::env(HOME) lib tcltk "tcltk-${src}" "${src}.db"] \
            "/usr/local/share/tcltk-${src}/${src}.db" \
            "/usr/share/tcltk-${src}/${src}.db" \
            [file join $::env(HOME) ".tcltk-${src}.db"]

        foreach c $candidates {
            if {[file exists $c]} {
                config $src db $c
                lappend discovered $src
                break
            }
        }
    }
    return $discovered
}

# ---------------------------------------------------------------
# Source listing
# ---------------------------------------------------------------
proc ::tcldocs::search::sources {} {
    variable config
    variable defaults

    set out {}
    foreach src [array names config] {
        lappend out $src [dict get $config($src) db]
    }
    foreach {src dflt} $defaults {
        if {![info exists config($src)]} {
            lappend out $src ""
        }
    }
    return $out
}

# ---------------------------------------------------------------
# Connection management
# ---------------------------------------------------------------
proc ::tcldocs::search::_handle {source} {
    variable config
    variable handles
    variable defaults

    if {[info exists handles($source)]} {
        return $handles($source)
    }
    if {![info exists config($source)]} {
        if {[dict exists $defaults $source]} {
            set config($source) [dict get $defaults $source]
        } else {
            return -code error "unknown source: $source"
        }
    }

    set dbFile [dict get $config($source) db]
    if {$dbFile eq ""} {
        return -code error "source '$source' has no db path configured. Use tcldocs::search::config $source db /path/to.db"
    }
    if {![file exists $dbFile]} {
        return -code error "source '$source' db not found: $dbFile"
    }

    set h "::tcldocs::search::db_$source"
    tdbc::sqlite3::connection create $h $dbFile
    set handles($source) $h
    return $h
}

# Close all cached handles (mainly for tests)
proc ::tcldocs::search::closeAll {} {
    variable handles
    foreach {src h} [array get handles] {
        catch { $h close }
        unset handles($src)
    }
}

# ---------------------------------------------------------------
# Single-source query
# ---------------------------------------------------------------
proc ::tcldocs::search::_querySource {source query limit snippetLen} {
    variable config

    set h         [_handle $source]
    set cfg       $config($source)
    set fts       [dict get $cfg fts_table]
    set refCol    [dict get $cfg ref_col]
    set catCol    [dict get $cfg cat_col]
    set snipCol   [dict get $cfg snippet_col]

    if {$fts eq "" || $refCol eq ""} {
        return -code error "source '$source' incomplete: need fts_table and ref_col"
    }

    # FTS5 snippet(table, col, hl1, hl2, ellipsis, ntokens)
    # We don't know the col index of snipCol without introspection, so we
    # use -1 (snippet over the whole match) which is portable.
    set sql "
        SELECT
            $refCol  AS ref,
            [expr {$catCol eq "" ? "''" : $catCol}] AS cat,
            snippet($fts, -1, '<b>', '</b>', ' \u2026 ', $snippetLen) AS snippet_text,
            rank,
            rowid AS row_id
        FROM $fts
        WHERE $fts MATCH :q
        ORDER BY rank
        LIMIT :limit
    "
    set q     $query
    set limit $limit

    set rows [$h allrows -as dicts -- $sql]
    set out  {}
    foreach r $rows {
        lappend out [dict create \
            source   $source \
            ref      [dict get $r ref] \
            category [dict get $r cat] \
            snippet  [dict get $r snippet_text] \
            rank     [dict get $r rank] \
            id       [dict get $r row_id]]
    }
    return $out
}

# ---------------------------------------------------------------
# Combined / filtered query
# ---------------------------------------------------------------
proc ::tcldocs::search::find {query args} {
    variable config
    variable defaults

    # Defaults
    set wantSource ""
    set limit      20
    set snippetLen 12

    foreach {k v} $args {
        switch -- $k {
            -source   { set wantSource $v }
            -limit    { set limit $v }
            -snippet  { set snippetLen $v }
            default   {
                return -code error "unknown option: $k (valid: -source -limit -snippet)"
            }
        }
    }

    if {[string trim $query] eq ""} {
        return {}
    }

    # Which sources to query?
    set toQuery {}
    if {$wantSource ne ""} {
        lappend toQuery $wantSource
    } else {
        foreach {src dflt} $defaults {
            if {![info exists config($src)]} {
                set config($src) $dflt
            }
            if {[dict get $config($src) db] ne "" && [file exists [dict get $config($src) db]]} {
                lappend toQuery $src
            }
        }
        # Plus any user-added sources
        foreach src [array names config] {
            if {$src ni $toQuery && [dict get $config($src) db] ne "" \
                    && [file exists [dict get $config($src) db]]} {
                lappend toQuery $src
            }
        }
    }

    if {[llength $toQuery] == 0} {
        return -code error "no configured sources; call tcldocs::search::autoConfig or config"
    }

    # Per-source limit -- give each source up to $limit, then sort+truncate
    set perSource $limit
    if {[llength $toQuery] > 1} {
        # Slight over-fetch so the merged top-$limit is reasonable
        set perSource [expr {min($limit * 2, 50)}]
    }

    set all {}
    foreach src $toQuery {
        if {[catch {_querySource $src $query $perSource $snippetLen} hits]} {
            # Silently skip failing sources (e.g. table missing); leave a marker
            lappend all [dict create source $src ref "<error>" category "" \
                snippet $hits rank 999999 id 0]
            continue
        }
        lappend all {*}$hits
    }

    # Sort: by rank ascending (FTS5 rank: lower = better)
    set sorted [lsort -real -index 9 $all]
    # Above index lookup is fragile -- use a list-of-dicts comparator instead:
    set sorted [lsort -command [list ::tcldocs::search::_compareHits] $all]

    # Truncate to global limit
    if {[llength $sorted] > $limit} {
        set sorted [lrange $sorted 0 [expr {$limit - 1}]]
    }
    return $sorted
}

proc ::tcldocs::search::_compareHits {a b} {
    set ra [dict get $a rank]
    set rb [dict get $b rank]
    if {$ra < $rb} { return -1 }
    if {$ra > $rb} { return 1 }
    return 0
}

# ---------------------------------------------------------------
# Package declaration
# ---------------------------------------------------------------
package provide tcldocs::search 0.1

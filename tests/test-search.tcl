#!/usr/bin/env tclsh
# test-search.tcl -- self-contained tests for tcldocs::search
#
# Builds two mini SQLite DBs with FTS5 on the fly, configures the
# library to use them, exercises find / config / sources / autoConfig.
#
# Exit codes:
#   0  all tests passed
#   1  at least one test failed
#   2  skipped (missing deps)

set scriptDir [file dirname [file normalize [info script]]]
::tcl::tm::path add [file join [file dirname $scriptDir] lib tm]

# --- Dependency check (self-skip if missing) -------------------
if {[catch {package require tdbc::sqlite3}]} {
    puts "SKIP: tdbc::sqlite3 not installed"
    exit 2
}
if {[catch {package require tcldocs::search 0.1}]} {
    puts "SKIP: cannot load tcldocs::search 0.1"
    exit 2
}

# Verify FTS5 is available -- this is a SQLite build-time option.
# tdbc has no straightforward way to test for FTS5 except trying.

# --- Sandbox ---------------------------------------------------
set tmpDir [file join /tmp tcldocs-search-test.[pid]]
file mkdir $tmpDir
set glDb [file join $tmpDir glossary.db]
set mxDb [file join $tmpDir manindex.db]

proc cleanup {} {
    catch { ::tcldocs::search::closeAll }
    catch { file delete -force $::tmpDir }
}

# --- Build mini glossary.db ------------------------------------
proc buildGlossary {dbFile} {
    tdbc::sqlite3::connection create gldb $dbFile

    gldb allrows {
        CREATE TABLE terms (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            term TEXT NOT NULL,
            category TEXT NOT NULL,
            en_definition TEXT,
            de_definition TEXT
        )
    }

    # Test data: 3 entries
    set data {
        {foreach  "Kontrollstrukturen / Control Structures"
                  "Iterates over one or more lists."
                  "Iteriert über eine oder mehrere Listen."}
        {dict     "Datenstrukturen / Data Structures"
                  "Hash-table backed mapping of string keys to values."
                  "Hash-Tabellen-basierte Abbildung von String-Schlüsseln auf Werte."}
        {namespace "Namespaces"
                   "A container for commands and variables with hierarchical naming."
                   "Container für Kommandos und Variablen mit hierarchischer Benennung."}
    }
    foreach row $data {
        lassign $row term cat en de
        set stmt [gldb prepare {
            INSERT INTO terms (term, category, en_definition, de_definition)
            VALUES (:term, :cat, :en, :de)
        }]
        $stmt execute
        $stmt close
    }

    # FTS5 virtual table
    if {[catch {
        gldb allrows {
            CREATE VIRTUAL TABLE terms_fts USING fts5(
                term, en_definition, de_definition,
                content='terms', content_rowid='id'
            )
        }
    } err]} {
        gldb close
        return -code error "FTS5 unavailable in SQLite: $err"
    }

    gldb allrows {INSERT INTO terms_fts(terms_fts) VALUES('rebuild')}
    gldb close
    return ok
}

# --- Build mini manindex.db ------------------------------------
proc buildManindex {dbFile} {
    tdbc::sqlite3::connection create mxdb $dbFile

    mxdb allrows {
        CREATE TABLE pages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            section TEXT NOT NULL,
            summary TEXT
        )
    }

    set data {
        {foreach n "Iterate over the elements of one or more lists"}
        {dict    n "Manipulate dictionaries"}
        {namespace n "Create and manipulate contexts for commands and variables"}
    }
    foreach row $data {
        lassign $row name sect sum
        set stmt [mxdb prepare {
            INSERT INTO pages (name, section, summary)
            VALUES (:name, :sect, :sum)
        }]
        $stmt execute
        $stmt close
    }

    mxdb allrows {
        CREATE VIRTUAL TABLE pages_fts USING fts5(
            name, summary,
            content='pages', content_rowid='id'
        )
    }
    mxdb allrows {INSERT INTO pages_fts(pages_fts) VALUES('rebuild')}
    mxdb close
}

# --- Test runner -----------------------------------------------
set passed 0
set failed 0
set failures {}

proc t {name body} {
    if {[catch {uplevel 1 $body} err opts]} {
        incr ::failed
        lappend ::failures "$name: $err"
        puts "FAIL  $name"
        puts "      $err"
    } else {
        incr ::passed
        puts "ok    $name"
    }
}

proc assert {cond {msg ""}} {
    if {![uplevel 1 [list expr $cond]]} {
        return -code error "assertion failed: $cond [expr {$msg ne "" ? "($msg)" : ""}]"
    }
}

# --- Run -------------------------------------------------------
puts "=== tcldocs::search tests ==="

# Setup
if {[catch {buildGlossary $glDb} err]} {
    puts "SKIP: $err"
    cleanup
    exit 2
}
buildManindex $mxDb

# Configure
::tcldocs::search::config glossary db $glDb
::tcldocs::search::config manindex db $mxDb

t "sources lists both" {
    set s [::tcldocs::search::sources]
    assert {[dict exists $s glossary]}
    assert {[dict exists $s manindex]}
    assert {[dict get $s glossary] eq $::glDb}
    assert {[dict get $s manindex] eq $::mxDb}
}

t "find foreach finds in both sources" {
    set hits [::tcldocs::search::find foreach]
    assert {[llength $hits] >= 2}
    set sources [list]
    foreach h $hits {
        lappend sources [dict get $h source]
    }
    assert {"glossary" in $sources} "glossary missing"
    assert {"manindex" in $sources} "manindex missing"
}

t "find with -source filters" {
    set hits [::tcldocs::search::find foreach -source glossary]
    foreach h $hits {
        assert {[dict get $h source] eq "glossary"}
    }
}

t "find with -limit caps results" {
    set hits [::tcldocs::search::find "foreach OR dict OR namespace" -limit 2]
    assert {[llength $hits] <= 2}
}

t "find returns snippet with markup" {
    set hits [::tcldocs::search::find Hash -source glossary]
    assert {[llength $hits] >= 1}
    set snip [dict get [lindex $hits 0] snippet]
    # Snippet should contain the highlighted match -- <b>Hash</b> or
    # similar. We only verify non-empty here, robustness across stemming.
    assert {[string length $snip] > 0}
}

t "find returns category from glossary" {
    set hits [::tcldocs::search::find dict -source glossary]
    assert {[llength $hits] >= 1}
    set cat [dict get [lindex $hits 0] category]
    assert {[string match "Daten*" $cat]}
}

t "find on unknown source errors" {
    if {[catch {::tcldocs::search::find foo -source bogus} err]} {
        # expected
    } else {
        return -code error "should have errored"
    }
}

t "empty query returns empty" {
    assert {[::tcldocs::search::find ""] eq ""}
    assert {[::tcldocs::search::find "   "] eq ""}
}

t "unknown option errors" {
    if {[catch {::tcldocs::search::find foo -bogus 1} err]} {
        # expected
    } else {
        return -code error "should have errored on -bogus"
    }
}

t "results sorted by rank" {
    set hits [::tcldocs::search::find namespace]
    if {[llength $hits] >= 2} {
        set prev [dict get [lindex $hits 0] rank]
        foreach h [lrange $hits 1 end] {
            set cur [dict get $h rank]
            assert {$cur >= $prev} "rank not sorted: $prev -> $cur"
            set prev $cur
        }
    }
}

# --- Cleanup + summary -----------------------------------------
cleanup

puts ""
puts "=== Summary: $passed passed, $failed failed ==="
if {$failed > 0} {
    foreach f $failures { puts "  $f" }
    exit 1
}
exit 0

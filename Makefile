# Makefile for tcldocs-search
#
# Targets:
#   install         system-wide (needs sudo)
#   install-user    into ~/lib/tcl9/tcl9/tcldocs/  (no sudo)
#   uninstall
#   test
#   help

PREFIX     ?= /usr/local
TM_DIR     ?= $(PREFIX)/lib/tcltk/tm
BIN_DIR    ?= $(PREFIX)/bin
USER_TM    ?= $(HOME)/lib/tcl/tm
USER_BIN   ?= $(HOME)/.local/bin

MODULE     := lib/tm/tcldocs/search-0.1.tm
CLI        := bin/tcldocs-search

.PHONY: help install install-user uninstall test

help:
	@echo "tcldocs-search -- Makefile targets:"
	@echo ""
	@echo "  make install         install to $(PREFIX) (needs sudo)"
	@echo "  make install-user    install to \$$HOME (no sudo)"
	@echo "  make uninstall       remove system install"
	@echo "  make test            run the test suite"
	@echo ""
	@echo "Override prefixes:"
	@echo "  make PREFIX=/opt install"
	@echo "  make USER_TM=~/lib/tm install-user"

install:
	install -d $(DESTDIR)$(TM_DIR)/tcldocs
	install -m 0644 $(MODULE) $(DESTDIR)$(TM_DIR)/tcldocs/search-0.1.tm
	install -d $(DESTDIR)$(BIN_DIR)
	install -m 0755 $(CLI) $(DESTDIR)$(BIN_DIR)/tcldocs-search
	@echo "Installed to $(DESTDIR)$(TM_DIR)/tcldocs/ and $(DESTDIR)$(BIN_DIR)/"

install-user:
	install -d $(USER_TM)/tcldocs
	install -m 0644 $(MODULE) $(USER_TM)/tcldocs/search-0.1.tm
	install -d $(USER_BIN)
	install -m 0755 $(CLI) $(USER_BIN)/tcldocs-search
	@echo ""
	@echo "Installed to $(USER_TM)/tcldocs/ and $(USER_BIN)/"
	@echo "Make sure these are in your paths:"
	@echo "  TCLLIBPATH: $(USER_TM)"
	@echo "  PATH:       $(USER_BIN)"

uninstall:
	rm -f $(DESTDIR)$(TM_DIR)/tcldocs/search-0.1.tm
	rm -f $(DESTDIR)$(BIN_DIR)/tcldocs-search
	@echo "Removed system install."

test:
	@tclsh tests/test-search.tcl

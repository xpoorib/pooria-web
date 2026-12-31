# POORIA Web build. `make` produces bin/pooria-web; `make wasm` the browser VM.
CC      ?= cc
PYTHON  ?= python3
CFLAGS  ?= -O2 -g
VERSION := $(shell cat VERSION)
B       := .build
L       := $(B)/pooria-language
F       := $(B)/pooria-framework
D       := $(B)/pooria-db
O       := $(B)/obj$(SUFFIX)
BIN     := bin/pooria-web$(SUFFIX)
STD     := -std=c11 -Wall -Wextra

# upstream translation units, compiled unmodified
LANG_SRC := common source lexer type parser sema codegen lower bc format verify value gc vm \
            natives compile disasm cmd_test fmt net binio cli repl fs sha256 json semver \
            manifest lockfile zip http registry resolver pkgman publish cmd_pkg
STARTER  := $(shell find templates/starter -type f 2>/dev/null)
OURS     := pw_native pw_http pw_crypto pw_sys pw_main
OBJS     := $(LANG_SRC:%=$(O)/%.o) $(OURS:%=$(O)/%.o) $(O)/stdlib_gen.o $(O)/cli_gen.o $(O)/pf_pooriadb.o
DB_OBJS  := $(addprefix $(O)/db_,btree.o db.o error.o executor.o index.o page.o query.o \
            recovery.o schema.o serializer.o sql_lexer.o sql_parser.o storage.o \
            transaction.o util.o wal.o)

.PHONY: all wasm test test-asan test-browser test-chrome package clean distclean fetch fmt-check
.SECONDARY:
all: $(BIN)

fetch $(B)/.fetched: tools/versions.env tools/fetch.sh
	bash tools/fetch.sh
	@touch $(B)/.fetched

# the standard library plus the framework modules, embedded together
# The pinned pooria-language embed.py registers only ".por" files, while
# pooria-web sources use ".pooria". Staging therefore renames every module
# to ".por" in $(O)/lib; the registered module name (the part before the
# suffix) is unchanged, so `use WebApp.` etc. work either way. This is the
# one place that translates between the two spellings.
$(O)/stdlib_gen.c: $(B)/.fetched $(wildcard framework/*.pooria) $(STARTER) tools/embed.py
	@mkdir -p $(O)/lib && rm -f $(O)/lib/*.por $(O)/lib/*.pooria
	@for f in framework/*.pooria; do b=$$(basename $$f .pooria); test ! -e $(L)/lib/$$b.por -a ! -e $(L)/lib/$$b.pooria || { echo "$$f shadows a standard module"; exit 1; }; done
	@for src in $(L)/lib/*.por $(L)/lib/*.pooria; do test -e $$src || continue; b=$$(basename $$src); b=$${b%.*}; cp $$src $(O)/lib/$$b.por; done
	@for f in framework/*.pooria; do cp $$f $(O)/lib/$$(basename $$f .pooria).por; done
	@# the SQL binding comes from pooria-framework; only its import form differs
	@if test -e $(F)/framework/PooriaDB.por; then sed 's/^use "PooriaDBNative"/use PooriaDBNative/' $(F)/framework/PooriaDB.por > $(O)/lib/PooriaDB.por; else sed 's/^use "PooriaDBNative"/use PooriaDBNative/' $(F)/framework/PooriaDB.pooria > $(O)/lib/PooriaDB.por; fi
	@if test -e $(F)/framework/PooriaDBNative.por; then cp $(F)/framework/PooriaDBNative.por $(O)/lib/; else cp $(F)/framework/PooriaDBNative.pooria $(O)/lib/PooriaDBNative.por; fi
	$(PYTHON) tools/embed.py tree templates/starter $(O)/lib/PwStarter.por
	$(PYTHON) $(L)/tools/embed.py $(O)/lib $@

$(O)/cli_gen.c: cli/Cli.pooria tools/embed.py
	@mkdir -p $(O)
	$(PYTHON) tools/embed.py cli $< $@

$(O)/stdlib_gen.o $(O)/cli_gen.o: $(O)/%.o: $(O)/%.c
	$(CC) $(STD) $(CFLAGS) -I$(L)/src -c $< -o $@

$(O)/natives.o: EXTRA = -Dnative_find=por_core_native_find
$(O)/cli.o: EXTRA = -Dmain=por_cli_main
# JSON.stringify goes through tmpfile(); keep that in memory
$(O)/json.o: EXTRA = -Dtmpfile=pw_tmpfile
$(LANG_SRC:%=$(O)/%.o): $(O)/%.o: $(B)/.fetched
	@mkdir -p $(O)
	$(CC) $(STD) $(CFLAGS) $(EXTRA) -I$(L)/src -c $(L)/src/$*.c -o $@

$(OURS:%=$(O)/%.o): $(O)/%.o: runtime/%.c runtime/pw_native.h VERSION $(B)/.fetched
	@mkdir -p $(O)
	$(CC) $(STD) $(CFLAGS) -DPW_VERSION='"$(VERSION)"' -Iruntime -I$(L)/src -c $< -o $@

$(O)/pf_pooriadb.o: $(B)/.fetched
	@mkdir -p $(O)
	$(CC) $(STD) $(CFLAGS) -I$(L)/src -I$(D)/src/database -c $(F)/runtime/pf_pooriadb.c -o $@

$(O)/db_%.o: $(B)/.fetched
	@mkdir -p $(O)
	$(CC) -std=gnu11 $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -I$(D)/src/database -c $(D)/src/database/$*.c -o $@

$(BIN): $(OBJS) $(DB_OBJS)
	@mkdir -p bin
	$(CC) $(CFLAGS) -o $@ $^ $(LDFLAGS) -lm -lpthread

wasm: browser/dist/pooria-web.wasm
browser/dist/pooria-web.wasm: $(O)/stdlib_gen.c browser/pw_browser.c browser/pooria-web.js tools/build-wasm.sh
	bash tools/build-wasm.sh

test: $(BIN)
	./$(BIN) test tests/unit
	$(PYTHON) tests/run.py

test-asan:
	$(MAKE) SUFFIX=-asan CFLAGS="-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer"
	ASAN_OPTIONS=detect_leaks=0 ./bin/pooria-web-asan test tests/unit
	ASAN_OPTIONS=detect_leaks=0 POORIA_WEB=$(CURDIR)/bin/pooria-web-asan $(PYTHON) tests/run.py

test-browser: $(BIN) wasm
	cd tests/browser && npm ci --no-audit --no-fund && node run.mjs

test-chrome: $(BIN) wasm
	cd tests/browser && npm ci --no-audit --no-fund && node chrome.mjs

# dist/pooria-web-VERSION-PLATFORM.tar.gz and its checksum
package: $(BIN) wasm
	bash tools/package.sh

clean:
	rm -rf $(B)/obj* bin/pooria-web* browser/dist

distclean: clean
	rm -rf $(B)

# This lets us use the dependency node modules with executable parts to them as
# if they were in $PATH like usual system programs.
export PATH := $(CURDIR)/node_modules/.bin:$(PATH)

# Prefix commands with `env` so GNU Make 3.81 (macOS) resolves them via the
# exported PATH instead of taking its fast-path with Make's pre-export PATH.
LSC = env lsc
TXM = env txm

SRC := $(shell find src -name "*.ls" -type f | sort)
LIB := $(SRC:src/%.ls=lib/%.js)

all: $(LIB)

ifneq ($(filter clean,$(MAKECMDGOALS)),)
$(LIB): clean
endif

lib/%.js: src/%.ls
	@mkdir -p lib/
	$(LSC) --output lib --bare --compile "$<"

clean:
	@rm -rf lib/

test: all
	@$(LSC) test.ls

test-browser: all
	@$(LSC) test-browser.ls

test-readme: all readme.markdown
	@$(TXM) readme.markdown

test-docs: all doc/how-macros-work.markdown doc/basics-reference.markdown
	@$(TXM) doc/how-macros-work.markdown
	@$(TXM) doc/basics-reference.markdown

test-all: all test test-readme test-docs test-browser

.PHONY: all clean test test-browser test-readme test-docs test-all

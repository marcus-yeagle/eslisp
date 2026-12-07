# AGENTS.md

Agent guide for working in the `eslisp` repository.

## 1. Project Overview & Upstream Status

- **What it is**: `eslisp` v`0.9.0` (ISC) — a minimal S-expression frontend and Lisp-like macro system for ES5 JavaScript / ESTree (`sexpr-plus` -> ESTree -> `escodegen`). Macros are ordinary compile-time JavaScript functions.
- **Implementation language**: LiveScript (9 `src/*.ls` modules), compiled with `lsc --output lib --bare --compile` into 9 gitignored `lib/*.js` files. Only `lib/` and `bin/` are published (`package.json` `"files"`).
- **Upstream status**: Fork of dormant `anko/eslisp` (based on upstream `master` at `7a3791e`, `2020-11-01`, one README commit past `v0.9.0` at `532629d`), modernized for current Node/npm/macOS/CI tooling and compiler/CLI/test reliability.

## 2. Repository Layout & Architecture

### File & Module Map

| Path | Role |
| --- | --- |
| `src/index.ls` | Public API entry (`lib/index.js`): `eslisp`, `.stateful`, `.withSourceMap`. |
| `src/parse.ls` | `sexpr-plus` adapter -> internal `{ type, value/values, location }`; converts 1-based columns to 0-based for source maps and throws on unknown node types. |
| `src/translate.ls` | Runs `options.transformMacros`, compiles top-level forms, filters `null`, wraps expressions via `es-statementify`, validates `Program` via `esvalid@1.1.0` 39-node whitelist. |
| `src/compile.ls` | Core `ast-to-estree` compiler (atoms, strings, empty list -> `null`, macro dispatch, fallback `CallExpression`) + `.toSelfProducer` for quoting. |
| `src/env.ls` | `env` scope class: linked-list `macro-table`, `find-macro`, `import-macro`, `derive`, and macro `this` helpers (`atom`, `string`, `list`, `compile`, `compileToQuote`, `compileMany`, `compileToJs`, `evaluate`). |
| `src/built-in-macros.ls` | Root macro table (`parent: null`) with all 75 core ES5, `macro`, `macroRequire`, `quote`, and `quasiquote` macros. |
| `src/import-macro.ls` | `import-compilerspace-macro` and `create-transform-macro` wrappers. |
| `src/es-statementify.ls` | Wraps expression ESTree nodes (`esutils.ast.isExpression`) in `ExpressionStatement`. |
| `src/cli.ls` | `eslc` CLI: file/stdin compilation, `-t` transforms, `-s`/`-S` source maps, `InvalidAstError` highlighting, TTY REPL (`esl.stateful`). |
| `bin/eslc` | Executable Node shim (`#!/usr/bin/env node`) requiring `../lib/cli`. |
| `test.ls` | Dual Node + browser `tape` test suite (1,730 lines). |
| `test-browser.ls` | Browserify (`anyify` + `livescript?compile`) + `ecstatic` + Puppeteer runner for `test.ls`. |
| `makefile` | Build/test targets (`all`, `clean`, `test`, `test-readme`, `test-docs`, `test-browser`, `test-all`); resolves `$(CURDIR)/node_modules/.bin` portably (including macOS GNU Make 3.81) and orders `clean` before `$(LIB)` under `-j`. |
| `.github/workflows/ci.yml` | GitHub Actions CI (replaces removed `.travis.yml`): Ubuntu (Node `20`/`22`/`24`) + macOS (Node `24`) build, unit, README, docs, and Linux browser tests. |
| `readme.markdown`, `doc/*.markdown` | Docs and reference; `readme.markdown` (14), `doc/how-macros-work.markdown` (6), and `doc/basics-reference.markdown` (27) contain 47 portable `txm` test blocks. |

### Compilation Pipeline & Interfaces

```text
source string
  -> src/parse.ls       (sexpr-plus -> internal AST, 0-based columns)
  -> src/translate.ls   (options.transformMacros in isolated envs)
  -> src/compile.ls     (+ src/env.ls + src/built-in-macros.ls -> ESTree)
  -> src/es-statementify.ls (top-level/block expressions -> ExpressionStatement)
  -> esvalid            (39-node ES5 whitelist check in src/translate.ls)
  -> escodegen.generate (JavaScript string + optional v3 source map)
```

- **Node API** (`esl = require('./')`):
  - `esl(input, options?)` -> JS string (fresh root `env` per call).
  - `esl.stateful(options?)` -> compiler fn `(input) -> JS` persisting macro definitions across calls.
  - `esl.withSourceMap(input, options?)` -> `{ code, map }` (v3 source map JSON string with `sourcesContent`).
  - `options`: `{ filename, transformMacros }` (LiveScript `transform-macros`).
- **CLI** (`./bin/eslc`):
  - `eslc [-h|--help] [-v|--version] [-t|--transform path] [-s|--source-map-outfile file] [-S|--embed-source-map] [FILE]`
  - Reads `FILE` if provided, pipes non-TTY stdin, or starts an interactive REPL on TTY stdin.

## 3. Build, Test & Verification Commands

### Install & Build

```bash
PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true npm install   # Installs deps + runs `prepare` (`make -j all`)
npm run prepare                                     # Rebuilds all 9 lib/*.js from src/*.ls
make clean && make all                              # Clean rebuild (also works: `make -j clean all`)
```

- All `make` targets (`make clean && make all`, `make -j clean all`, `make test`, `make test-readme`, `make test-docs`) and `npm` scripts work directly out of the box on modern Node (v20+/v26+), npm (v11+), and macOS GNU Make 3.81 / BSD `head`.
- Set `PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true` on `npm install` (as in `.github/workflows/ci.yml`; npm 11 also skips Puppeteer's Chromium download script by default) because `puppeteer@2.1.1`'s bundled 2020 Chromium is obsolete.

### Unit, README & Docs Tests

```bash
npm test              # or `make test`         -> 335/335 assertions
npm run test-readme   # or `make test-readme`  -> 14/14 assertions (readme.markdown)
npm run test-docs     # or `make test-docs`    -> 33/33 assertions (6 how-macros-work + 27 basics-reference)
```

- All three suites run natively with zero workarounds (`source-map@0.7.4` works under Node's global `fetch`, and `txm` blocks strip trailing newlines via portable `node -e`).

### Browser Tests (`npm run test-browser`)

- `puppeteer@2.1.1`'s bundled 2020 Chromium is missing/obsolete when skipped (`PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true` / npm 11). Point Puppeteer at a system Chrome/Chromium binary (`295/295` assertions; skips Node-only tests, runs source-map and browser `macroRequire` guard tests):
  ```bash
  # macOS
  PUPPETEER_EXECUTABLE_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" npm run test-browser
  # Linux
  PUPPETEER_EXECUTABLE_PATH="$(command -v google-chrome || command -v chromium)" npm run test-browser
  ```

### Quick CLI & API Smoke Checks

```bash
./bin/eslc --version
printf '(var x (+ 1 2))\n' | ./bin/eslc
node -e "const esl = require('./'); console.log(esl('(+ 1 2)')); console.log(esl.withSourceMap('x', { filename: 'a.esl' }).code);"
```

## 4. LiveScript & Codebase Conventions

- **Never edit `lib/*.js`**: `lib/` is gitignored build output. Edit `src/*.ls` and run `npm run prepare` (or `make all`) before testing or executing `./bin/eslc`.
- **LiveScript naming & syntax**:
  - Compiled with `--bare` (no IIFE wrapper). Hyphenated identifiers compile to camelCase (`with-source-map` -> `withSourceMap`, `compile-to-js` -> `compileToJs`, `transform-macros` -> `transformMacros`).
  - Quote keys/strings that require literal hyphens (`\unquote-splicing`, `\source-map-outfile`, `\embed-source-map`).
  - Uses `prelude-ls` helpers (`map`, `zip`, `concat-map`, `unique`), pipe (`|>`), cascade (`..`), backslash strings (`\Literal`), and `typeof!`.
- **Dual Node/browser tests (`test.ls`)**: Wrap tests touching `fs`, `child_process`, `tmp`, Node `macroRequire`, or CLI/REPL inside `if not running-in-browser` (`running-in-browser = window?document?`), with browser-only assertions in `else`. `test-async` (`test.ls:26-35`) awaits Promise-returning (`->>`) tests and still supports callback-style async tests.
- **Formatting expectations**: Tests assert exact `escodegen` output — 4-space indentation, single-quoted strings, and parenthesized object-literal statements (`({ ... });`).
- **Live doc examples**: Keep `<!-- !test in/out -->` blocks in `readme.markdown` and `doc/*.markdown` consistent with exact compiler output, and keep `<!-- !test program ... -->` pipelines portable across Linux and macOS.

## 5. Compiler & Macro Invariants

- **Non-hygienic dynamic scoping (`src/env.ls:13-20, 84-105`)**: `macro-table` is a parent-linked chain `{ contents, parent }`. Each list invocation derives a child scope (`env.derive!`). `import-macro` writes into `@macro-table.parent.contents[name]` (or `@import-target-macro-tables` parents) so definitions are visible to following sibling forms without escaping enclosing blocks. Masking with `(macro name)` stores `null`; `find-macro` stops and returns `null` on `null` and only walks `parent` on `undefined`.
- **Macro return contract (`src/compile.ls:144-169`)**:
  - `null` / `undefined` -> emits nothing.
  - S-expr AST object (`type` in `['atom', 'list', 'string']`) -> recursively expanded via `ast-to-estree`.
  - ESTree AST object (any other `type`) -> passed through verbatim (not re-expanded).
  - `Array` of objects -> multi-return; each element is expanded via `ast-to-estree` and flattened into statement lists (`concat-map`).
- **ES5 core & `esvalid@1.1.0` whitelist (`src/translate.ls:14-32`)**: Built-in macros emit ES5 only, and `es-statementify.ls` relies on ES5-era `esutils.ast.isExpression`. `errors-about-nodes-esvalid-understands` filters `esvalid@1.1.0` errors to a 39-node ES5 whitelist so user macros can emit post-ES5 nodes (note: ES6+ nodes nested inside ES5 parents can still fail validation; see upstream issue `#63`).
- **`macroRequire` resolution & environment guard (`src/built-in-macros.ls:409-477`)**: Resolves relative paths from `path.dirname(path.resolve(env.filename))` (falling back to `process.cwd()` when unnamed), propagates `{ filename: resolvedPath }` on recursive `.esl` compilation, anchors `newModule.paths` to `path.dirname(resolvedPath)`, and throws a clear error in non-Node/browser environments where `fs` or Node `Module` internals are unavailable.
- **`macro` evaluation & `require` (`src/built-in-macros.ls:482-510`, `src/env.ls:54-61`)**:
  - `macro` runs compiled JS via `eval "(...)"` under a `let require = require-substitute` binding built from a synthetic Node `Module` anchored to `env.filename` (or `process.cwd()` when unnamed), catching `TypeError` to fall back to plain `require` in browsers.
  - `this.evaluate` (`src/env.ls:54-61`) wraps `ObjectExpression` in parentheses before `eval` so `{ a: 1 }` is evaluated as an object literal rather than a labeled block.
- **CLI source maps & diagnostics (`src/cli.ls:100-106, 146-219`)**: `-s` writes source maps synchronously via `fs.writeFileSync` (exiting `5` without printing JS on error); `point-at-problem` highlights single- and multi-line `InvalidAstError` spans using line-relative 0-based columns (falling back gracefully when `loc` or columns are absent).

## 6. Known Sharp Edges & Remaining Tech Debt

- **Browser test runner (`puppeteer@2.1.1`)**: Bundled 2020 Chromium is obsolete/skipped under npm 11 or `PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=true`; `npm run test-browser` requires `PUPPETEER_EXECUTABLE_PATH` pointing to a system Chrome/Chromium binary.
- **ES5 core & `esvalid@1.1.0` validation**: Built-in macros and `es-statementify` target ES5, and post-ES5 ESTree nodes nested inside ES5 parents can still fail `esvalid@1.1.0` validation (upstream issue `#63`).
- **Non-hygienic macros**: Macros expand without automatic gensym/hygiene; macro authors must avoid identifier capture manually.
- **Legacy dependencies (`npm audit`)**: Older ~2020 `devDependencies` (e.g., `puppeteer@2.1.1`, `browserify@16`, `ecstatic@4`) and runtime deps carry known `npm audit` advisories.
- **Doc filename typo**: `doc/ditributing-modules.markdown` retains its upstream spelling.

## 7. Agent Working Rules & Checklist

- Keep changes scoped to the request; do not bundle unrelated refactors unless asked.
- Edit `src/*.ls` (never `lib/*.js`), then run `npm run prepare` (or `make all`) before testing or executing `./bin/eslc`.
- Guard Node-only test additions in `test.ls` with `if not running-in-browser`, use `test-async` with `->>` Promises (or explicit `@end!`) for async tests, and clean up temp files/dirs in `try/finally`.
- Update affected `<!-- !test ... -->` blocks in `readme.markdown` and `doc/*.markdown` when changing compiler output or syntax.
- Before finishing, verify `git status` is clean of unintended edits and check `node_modules/` for leftover `test-*` temp directories if a test process was abruptly killed.
- Match the repository's concise, capitalized imperative commit style (e.g., `Add ...`, `Fix ...`, `Readme: ...`).

# A script to run the test suite in headless Chromium
#
# Bundles `test.ls` with esbuild (compiling `.ls` files via LiveScript and
# stubbing Node-only built-ins), serves the bundle and `source-map`'s
# `mappings.wasm` from an ephemeral local HTTP server, and runs it in
# Chromium via `playwright-core`.

require! <[ fs http path esbuild livescript ]>
{ chromium } = require \playwright-core

node-builtin-stub-filter = /^(?:node:)?(?:fs|module|child_process|crypto|os|path|url|concat-stream)$/

livescript-and-stub-plugin =
  name: \livescript-and-node-stubs
  setup: (build) ->
    build.on-resolve { filter: node-builtin-stub-filter }, (args) ->
      path: args.path
      namespace: \node-stub

    build.on-load { filter: /.*/, namespace: \node-stub }, ->
      contents: 'module.exports = {};'
      loader: \js

    build.on-resolve { filter: /^\.\.?\// }, (args) ->
      return null unless args.resolve-dir
      full = path.resolve args.resolve-dir, args.path
      if full.ends-with \.ls
        return { path: full }
      if not fs.exists-sync full
      and not fs.exists-sync "#full.js"
      and not fs.exists-sync "#full.json"
      and fs.exists-sync "#full.ls"
        return { path: "#full.ls" }
      return null

    build.on-load { filter: /\.ls$/ }, (args) ->
      source = fs.read-file-sync args.path, \utf-8
      contents = livescript.compile source, { +bare, -header }
      contents: contents
      loader: \js
      resolve-dir: path.dirname args.path

find-chrome = ->
  env-path = process.env.CHROME_PATH or process.env.PUPPETEER_EXECUTABLE_PATH
  if env-path
    if fs.exists-sync env-path
      return env-path
    throw Error "Browser executable not found at #env-path \
                 (from CHROME_PATH / PUPPETEER_EXECUTABLE_PATH)"

  candidates =
    * '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
    * '/usr/bin/google-chrome'
    * '/usr/bin/google-chrome-stable'
    * '/usr/bin/chromium-browser'
    * '/usr/bin/chromium'

  for candidate in candidates
    if fs.exists-sync candidate
      return candidate

  throw Error "No Chrome or Chromium executable found. \
               Set CHROME_PATH (or PUPPETEER_EXECUTABLE_PATH) to a local \
               Chrome/Chromium binary. Checked: #{candidates.join ', '}"

bundle-tests = ->>
  result = await esbuild.build do
    entry-points: [ './test.ls' ]
    abs-working-dir: __dirname
    bundle: true
    write: false
    platform: \browser
    format: \iife
    plugins: [ livescript-and-stub-plugin ]
  result.output-files.0.text

run = ->>
  executable-path = find-chrome!
  js = await bundle-tests!
  wasm-path = path.join __dirname, \node_modules, \source-map, \lib, \mappings.wasm
  wasm-bytes = fs.read-file-sync wasm-path

  html = '''
    <!doctype html>
    <html>
      <head><meta charset="utf-8"/></head>
      <body><script src="/bundle.js"></script></body>
    </html>
  '''

  server = http.create-server (req, res) ->
    url-path = (req.url or '/').split '?' .0
    switch url-path
    | '/', '/index.html'
      res.write-head 200, { 'Content-Type': 'text/html; charset=utf-8' }
      res.end html
    | '/bundle.js'
      res.write-head 200, { 'Content-Type': 'application/javascript; charset=utf-8' }
      res.end js
    | '/mappings.wasm'
      res.write-head 200, { 'Content-Type': 'application/wasm' }
      res.end wasm-bytes
    | '/favicon.ico'
      res.write-head 204
      res.end!
    | otherwise
      res.write-head 404, { 'Content-Type': 'text/plain; charset=utf-8' }
      res.end 'Not found'

  browser = null
  exit-code = 0

  try
    await new Promise (resolve, reject) ->
      server.once \error, reject
      server.listen 0, \127.0.0.1, resolve

    { port } = server.address!
    browser := await chromium.launch do
      executable-path: executable-path
      args: <[ --no-sandbox ]>

    console.log "Browser version #{browser.version!}"
    console.log!

    page-errors = 0
    not-ok = 0

    page = await browser.new-page!
      ..on \console (msg) ->
        text = msg.text!
        console.log text
        if text.starts-with 'not ok'
          not-ok += 1
      ..on \pageerror (err) ->
        page-errors += 1
        console.error "pageerror:" err

    await page.goto "http://127.0.0.1:#port/index.html", { wait-until: \load }

    done-handle = await page.wait-for-function do
      -> window.__ES_TEST_DONE__ or false
      null
      { timeout: 30000 }
    done = await done-handle.json-value!

    if page-errors > 0
      console.error "Browser tests failed with #page-errors page error(s)"
      exit-code := 2
    else if not-ok > 0 or not done? or done.fail > 0 or done.total is 0
      console.error "Browser tests failed (notOk=#not-ok, done=#{JSON.stringify done})"
      exit-code := 1
  finally
    if browser?
      await browser.close!
    if server.listening
      server.close-all-connections?!
      await new Promise (resolve) -> server.close -> resolve!

  if exit-code isnt 0
    process.exit exit-code

run!.catch (err) ->
  console.error err
  process.exit 1

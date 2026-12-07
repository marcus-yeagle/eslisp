# Zero-dependency TAP 13 test harness for Node and browser.

sanitize-line = (s) ->
  (String s).replace /\r?\n/g, ' '

format-value = (val) ->
  if val is undefined then return \undefined
  if val is null then return \null
  switch typeof val
  | \string   => JSON.stringify val
  | \number   => String val
  | \boolean  => String val
  | \bigint   => "#{val}n"
  | \symbol   => val.to-string!
  | \function => "[Function#{if val.name then ": #{val.name}" else ''}]"
  | otherwise =>
    if val instanceof RegExp then return val.to-string!
    if val instanceof Date
      t = val.get-time!
      return "Date(#{if is-NaN t then 'Invalid Date' else val.to-ISO-string!})"
    if val instanceof Error
      first-line = val.stack?split '\n' .0
      return JSON.stringify (first-line or "#{val.name}: #{val.message}")
    try
      JSON.stringify val
    catch _
      String val

deep-equal = (a, b, seen = new Map) ->
  if a is b then return true
  if typeof a is \number and typeof b is \number and is-NaN a and is-NaN b
    return true
  if not a? or not b? or typeof a isnt \object or typeof b isnt \object
    return false

  if a instanceof Date or b instanceof Date
    if not (a instanceof Date and b instanceof Date) then return false
    ta = a.get-time!
    tb = b.get-time!
    return ta is tb or (is-NaN ta and is-NaN tb)

  if a instanceof RegExp or b instanceof RegExp
    if not (a instanceof RegExp and b instanceof RegExp) then return false
    return a.source is b.source and a.flags is b.flags

  seen-for-a = seen.get a
  if seen-for-a? and seen-for-a.has b then return true
  if not seen-for-a?
    seen-for-a = new Set
    seen.set a, seen-for-a
  seen-for-a.add b

  try
    if Array.is-array a or Array.is-array b
      if not (Array.is-array a and Array.is-array b) then return false
      if a.length isnt b.length then return false
      for i from 0 til a.length
        if not deep-equal a[i], b[i], seen then return false
      return true

    keys-a = Object.keys a
    keys-b = Object.keys b
    if keys-a.length isnt keys-b.length then return false
    for k in keys-a
      if not Object.prototype.has-own-property.call b, k then return false
      if not deep-equal a[k], b[k], seen then return false
    true
  finally
    seen-for-a.delete b

queue = []
started = false
finished = false
current-test-name = null
total = 0
passed = 0
failed = 0

is-node = typeof process isnt \undefined and process? and typeof process.exit is \function

emit-failure-yaml = (operator, has-expected, expected, has-actual, actual) ->
  console.log '  ---'
  console.log "    operator: #operator"
  if has-expected
    console.log "    expected: #{format-value expected}"
  if has-actual
    console.log "    actual:   #{format-value actual}"
  console.log '  ...'

record = (ok, msg, operator, has-expected = false, expected, has-actual = false, actual) ->
  total += 1
  label = sanitize-line (if msg? and msg isnt '' then msg else '(unnamed assert)')
  if ok
    passed += 1
    console.log "ok #total #label"
  else
    failed += 1
    console.log "not ok #total #label"
    emit-failure-yaml operator, has-expected, expected, has-actual, actual
  ok

run-one = (name, fn) ->
  new Promise (resolve) ->
    current-test-name := name
    for line in (String name).split /\r?\n/
      console.log "# #line"

    planned = undefined
    assert-count = 0
    called-end = false
    ended = false
    plan-error = false

    finish = ->
      if ended then return
      ended := true
      if planned? and not plan-error and assert-count isnt planned
        plan-error := true
        record false, 'plan != count', \plan, true, planned, true, assert-count
      current-test-name := null
      resolve!

    check-plan = ->
      if not planned? then return
      if assert-count is planned and not ended
        Promise.resolve!then finish
      else if assert-count > planned and not plan-error
        plan-error := true
        record false, 'plan != count', \plan, true, planned, true, assert-count

    assert = (ok, msg, operator, has-expected = false, expected, has-actual = false, actual) ->
      assert-count += 1
      record ok, msg, operator, has-expected, expected, has-actual, actual
      check-plan!

    t =
      equals: (actual, expected, msg = 'should be strictly equal') ->
        assert (actual is expected), msg, \equal, true, expected, true, actual

      deep-equals: (actual, expected, msg = 'should be equivalent') ->
        assert (deep-equal actual, expected), msg, \deepEqual, true, expected, true, actual

      ok: (val, msg = 'should be truthy') ->
        assert (Boolean val), msg, \ok, true, true, true, val

      not-ok: (val, msg = 'should be falsy') ->
        assert (not Boolean val), msg, \notOk, true, false, true, val

      throws: (fn-to-run, expected, msg) ->
        if typeof expected is \string and msg is undefined
          msg = expected
          expected = undefined
        msg ?= 'should throw'
        threw = false
        var thrown
        try
          fn-to-run!
        catch err
          threw := true
          thrown := err

        if not threw
          return assert false, msg, \throws, true, expected, true, undefined

        if not expected?
          return assert true, msg, \throws, false, undefined, false, undefined

        if expected instanceof RegExp
          matched = (expected.test String thrown) or
                    (typeof thrown?message is \string and expected.test thrown.message)
          return assert matched, msg, \throws, true, expected, true, thrown

        if typeof expected is \function
          if expected.prototype? and thrown instanceof expected
            return assert true, msg, \throws, true, expected, true, thrown
          is-error-ctor = expected is Error or
                          (expected.prototype? and expected.prototype instanceof Error)
          if is-error-ctor
            return assert false, msg, \throws, true, expected, true, thrown
          try
            matched = Boolean (expected thrown)
          catch pred-err
            return assert false, msg, \throws, true, expected, true, pred-err
          return assert matched, msg, \throws, true, expected, true, thrown

        assert false, msg, \throws, true, expected, true, thrown

      pass: (msg = '(unnamed assert)') ->
        assert true, msg, \pass, false, undefined, false, undefined

      fail: (msg = '(unnamed assert)') ->
        assert false, msg, \fail, false, undefined, false, undefined

      error: (err, msg) ->
        label = msg or (if err then String err else 'should be falsy')
        assert (not Boolean err), label, \error, true, undefined, true, err

      comment: (msg) ->
        for line in (String msg).split /\r?\n/
          console.log "# #{line.trim!replace /^#\s*/, ''}"

      plan: (n) ->
        planned := n
        if n is 0 and assert-count is 0 and not ended
          Promise.resolve!then finish

      end: (err) ->
        if err
          t.error err
        if called-end
          record false, '.end() already called', \end
          return
        called-end := true
        finish!

    try
      fn t
    catch err
      t.error err, (if err?message then err.message else String err)
      finish!

finish-suite = ->
  if finished then return
  finished := true
  console.log "1..#total"
  console.log "# tests #total"
  console.log "# pass #passed"
  console.log "# fail #failed"
  if failed is 0
    console.log "# ok"
  if failed > 0 and is-node
    process.exit-code = 1
  if typeof window isnt \undefined
    window.__ES_TEST_DONE__ = { total, pass: passed, fail: failed }

run-all = ->>
  console.log 'TAP version 13'
  while queue.length > 0
    { name, fn } = queue.shift!
    await run-one name, fn
  finish-suite!

if is-node and typeof process.on is \function
  process.on \beforeExit ->
    if started and not finished
      if current-test-name?
        record false, "test exited without ending: #current-test-name", \fail
      finish-suite!

test = (name, fn) ->
  queue.push { name, fn }
  if not started
    started := true
    Promise.resolve!then run-all

module.exports = test

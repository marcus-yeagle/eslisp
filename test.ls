#!/usr/bin/env lsc

running-in-browser = window?document?

consume-map = (map, action) ->>
  { SourceMapConsumer } = require \source-map
  if running-in-browser
    # This additional initialisation step is required in browsers.  The file
    # should just be whatever's in `node_modules/source-map/lib/mappings.wasm`.
    SourceMapConsumer.initialize { "lib/mappings.wasm": "mappings.wasm" }
  await SourceMapConsumer.with map, null, action
tape = require \./test-harness
esl = require \./lib/index.js

var spawn, spawn-sync, exec-sync, fs, path, crypto, os, concat
var mk-tmp-dir, rm-dir-sync, mk-tmp-file
if not running-in-browser
  { spawn, spawn-sync, exec-sync } = require \child_process
  require! <[ fs path crypto os ]>
  concat = require \concat-stream
  mk-tmp-dir = -> fs.mkdtemp-sync path.join os.tmpdir!, \eslisp-test-
  rm-dir-sync = (dir) -> fs.rm-sync dir, { +recursive, +force }
  mk-tmp-file = (ext = "") ->
    dir = mk-tmp-dir!
    name = path.join dir, "test#ext"
    { name, cleanup: -> rm-dir-sync dir }

# Some helper functions
test = (name, test-func) ->
  tape name, (t) ->
    test-func.call t  # Make `this` refer to tape's asserts
    t.end!            # Automatically end tests
test-async = (name, test-func) ->
  tape name, (t) ->
    result = test-func.call t
    if typeof result?then is \function
      result.then do
        -> t.end!
        (err) ->
          t.error (err or new Error "Async test rejected with falsy value: #err")
          t.end!
    # Don't end automatically for non-Promise async tests

##
## Basic frame
##

test "nothing" ->
  esl ""
    .. `@equals` ""

test "plain comment" ->
  esl "\n; nothing\n"
    ..`@equals` ""

test "first-line shebang" ->
  esl "#!something goes here\n(hello)\n"
    ..`@equals` "hello();"

##
## Literals
##

test "plain numeric literal" ->
  esl "3"
    ..`@equals` "3;"

test "plain negative numeric literal" ->
  esl "-3"
    ..`@equals` "-3;"

test "plain literal with trailing digits" ->
  esl "asd39"
    ..`@equals` "asd39;"

test "plain string literal" ->
  esl '"ok then"'
    ..`@equals` "'ok then';"

test "string literal escaping" ->
  esl '"\\"ok\\" then"'
    ..`@equals` "'\"ok\" then';"

test "string literal newline" ->
  esl '"ok\nthen"'
    ..`@equals` "'ok\\nthen';"

test "string literal newline escape" ->
  esl '"ok\\nthen"'
    ..`@equals` "'ok\\nthen';"

test "regex literal" ->
  esl '(regex ".*")'
    ..`@equals` "/.*/;"

test "regex literal with flags" ->
  esl '(regex ".*" "gm")'
    ..`@equals` "/.*/gm;"

test "regex literals are escaped" ->
  esl '(regex "/.\\"*")'
    ..`@equals` "/\\/.\"*/;"

test "regex literals can be derived from atoms too" ->
  esl '(regex abc.* g)'
    ..`@equals` "/abc.*/g;"

test "regex can be given atoms with escaped spaces and slashes" ->
  esl '(regex abc\\ */ g)'
    ..`@equals` "/abc *\\//g;"

test "array" ->
  esl "(array 1 2 3)"
    ..`@equals` "[\n    1,\n    2,\n    3\n];"

test "empty array" ->
  esl "(array)"
    ..`@equals` "[];"

test "object" ->
  esl "(object a 1 b 2)"
    ..`@equals` "({\n    a: 1,\n    b: 2\n});"

test "object with string keys" ->
  esl '(object "a" 1 "b" 2)'
    ..`@equals` "({\n    'a': 1,\n    'b': 2\n});"

test "object with expressions as values" ->
  esl '(object "a" (+ 1 2) "b" (f x))'
    ..`@equals` "({\n    'a': 1 + 2,\n    'b': f(x)\n});"
# dynamic *keys* would be ES6


##
## Operators
##

test "binary operators work" ->
  # Except for update operators, check that the JavaScript operators that eslisp
  # uses the same characters for, as in:
  #
  #   (<operator> a b c)
  #
  # compiles to
  #
  #   a <opearator> b <opearator> c;
  #
  <[ + - * / % << >> >>> < <= > >= in instanceof == != === !== & ^ | || =
    += -= *= /= %= <<= >>= >>>= &= ^= |= ]> .for-each (o) ~>
    @equals do
      esl "(#o a b c)"
      "a #o b #o c;"
      "operator #o works"
  # The one special case is the sequence expression operator ",": because ","
  # in eslisp is reserved for a different thing, we call that "seq".
  @equals do
    esl "(seq a b c)"
    "a, b, c;"
    "operator seq works"

test "logical operators work" ->
  <[ && || ]> .for-each (o) ~>
    @equals do
      esl "(#o a b)"
      "a #o b;"
      "logical operator #o works with 2 args"
    @equals do
      esl "(#o a b c)"
      "a #o b #o c;"
      "logical operator #o works with 3 args"

test "unary operators work" ->
  # Operators that have NO space between them an the operand
  <[ !  ~ + - ]> .for-each (o) ~>
    @equals do
      esl "(#o a)"
      "#{o}a;"
      "unary operator #o works"

  # Operators that have a space between them an the operand
  <[ typeof void delete ]> .for-each (o) ~>
    @equals do
      esl "(#o a)"
      "#{o} a;"
      "unary operator #o works"

test "ternary operator" ->
  esl '(?: "x" 0 1)'
    ..`@equals` "'x' ? 0 : 1;"

test "update operators work" ->
  eq = (input, output) ~> @equals (esl input), output
  @comment \prefix
  "(++ x)" `eq` "++x;"
  "(-- x)" `eq` "--x;"
  "(++_ x)" `eq` "++x;"
  "(--_ x)" `eq` "--x;"
  @comment \postfix
  "(_++ x)" `eq` "x++;"
  "(_-- x)" `eq` "x--;"

# The JavaScript operators we don't yet support are:
#
#   yield yield* ** **=

test "manual plus nesting" ->
  esl "(+ 1 (+ 2 3))"
    ..`@equals` "1 + (2 + 3);"

test "unary multiplication is invalid" ->
  (-> esl "(* 2)")
    ..`@throws` Error

test "unary division is invalid" ->
  (-> esl "(/ 2)")
    ..`@throws` Error

test "built-in macro error messages name the right macro" ->
  (-> esl "(--)")
    ..`@throws` /`--`/
  (-> esl "(-- a b)")
    ..`@throws` /`--`/
  (-> esl "(get)")
    ..`@throws` /get called with no arguments/
  (-> esl "(throw)")
    ..`@throws` /`throw`/
  (-> esl "(throw a b)")
    ..`@throws` /`throw`/


##
## Functions
##

test "function expression" ->
  esl "(lambda (x) (return (+ x 1)))"
    ..`@equals` "(function (x) {\n    return x + 1;\n});"

test "function expression with name" ->
  esl "(lambda f (x) (return (+ x 1)))"
    ..`@equals` "(function f(x) {\n    return x + 1;\n});"

test "function declaration" ->
  esl "(function f (x) (return (+ x 1)))"
    ..`@equals` "function f(x) {\n    return x + 1;\n}"

test "function declaration without name throws error" ->
  (-> esl "(function (x) (return (+ x 1)))")
    ..`@throws` Error

test "function with no arguments" ->
  esl "(lambda () (return 1))"
    ..`@equals` "(function () {\n    return 1;\n});"

##
## Statements and expressions
##

test "variable declaration statement" ->
  esl "(var f)"
    ..`@equals` "var f;"

test "variable declaration and assignment" ->
  esl "(var f (lambda (x) (return (+ x 1))))"
    ..`@equals` "var f = function (x) {\n    return x + 1;\n};"

test "empty statement" ->
  esl "()"
    ..`@equals` "null;"

test "break statement" ->
  esl "(while true (break))"
    ..`@equals` "while (true) {\n    break;\n}"

test "continue statement" ->
  esl "(while true (continue))"
    ..`@equals` "while (true) {\n    continue;\n}"

test "break to label" ->
  esl "(label x (while true (break x)))"
    ..`@equals` "x:\n    while (true) {\n        break x;\n    }"

test "continue to label" ->
  esl "(label x (while true (continue x)))"
    ..`@equals` "x:\n    while (true) {\n        continue x;\n    }"

test "stand-alone label" ->
  esl "(label x)"
    ..`@equals` "x:;"

test "labeled statement" ->
  esl "(label foo (while (-- n)))"
    ..`@equals` "foo:\n    while (--n) {\n    }"

test "labeled expression" ->
  esl "(label label (* x 4))"
    ..`@equals` "label:\n    x * 4;"

test "return statement" ->
  esl "(lambda () (return \"hello there\"))"
    ..`@equals` "(function () {\n    return 'hello there';\n});"

test "empty return statement" ->
  esl "(lambda () (return))"
    ..`@equals` "(function () {\n    return;\n});"

test "return with too many args throws" ->
  (-> esl "(lambda () (return 1 2))")
    ..`@throws` Error

test "member expression" ->
  esl "(. console log)"
    ..`@equals` "console.log;"

test "explicit block statement" ->
  esl "(block a b)"
    ..`@equals` "{\n    a;\n    b;\n}"

test "function call" ->
  esl "(f x y z)"
    ..`@equals` "f(x, y, z);"
test "empty function call" ->
  esl "(f)"
    ..`@equals` "f();"

test "member, then call with arguments" ->
  esl '((. console log) "hi")'
    ..`@equals` "console.log('hi');"

test "func with member and call in it" ->
  esl "(lambda (x) ((. console log) x))"
    ..`@equals` "(function (x) {\n    console.log(x);\n});"

test "switch statement" ->
  esl '''
      (switch (y)
              ((== x 5) ((. console log) "hi") (break))
              (default  (yes)))
      '''
    ..`@equals` """
                switch (y()) {
                case x == 5:
                    console.log('hi');
                    break;
                default:
                    yes();
                }
                """

test "if-statement with blocks" ->
  esl '(if (+ 1 0) (block ((. console log) "yes") (x)) (block 0))'
    ..`@equals` """
      if (1 + 0) {
          console.log(\'yes\');
          x();
      } else {
          0;
      }
      """

test "if-statement with expressions" ->
  esl '(if (+ 1 0) (x) 0)'
    ..`@equals` """
      if (1 + 0)
          x();
      else
          0;
      """

test "if-statement without alternate" ->
  esl '(if (+ 1 0) (block ((. console log) "yes") (x)))'
    ..`@equals` """
      if (1 + 0) {
          console.log(\'yes\');
          x();
      }
      """

test "new statement" ->
  esl '(new Error "hi") (new x)'
    ..`@equals` "new Error('hi');\nnew x();"

test "debugger statement" ->
  esl '(debugger)'
    ..`@equals` "debugger;"

test "throw statement" ->
  esl '(throw e)'
    ..`@equals` "throw e;"

test "try-catch (with `catch` and `finally`)" ->
  esl '''
      (try (yep)
           (nope)
           (catch err
                  (a err)
                  (b err))
           (finally (x)
                    (y)))
      '''
    ..`@equals` """
      try {
          yep();
          nope();
      } catch (err) {
          a(err);
          b(err);
      } finally {
          x();
          y();
      }
      """

test "try-catch (with plain atom in body)" ->
  esl '''
      (try foo
           (catch e
                  bar)
           (finally baz))
      '''
    ..`@equals` """
      try {
          foo;
      } catch (e) {
          bar;
      } finally {
          baz;
      }
      """

test "try-catch (with empty body, `catch` and `finally`)" ->
  esl '''
      (try (catch err)
           (finally))
      '''
    ..`@equals` """
      try {
      } catch (err) {
      } finally {
      }
      """

test "try-catch (with `catch` and `finally` as explicit blocks)" ->
  esl '''
      (try (yep)
           (nope)
           (catch err (block (a err) (b err)))
           (finally (block (x) (y))))
      '''
    ..`@equals` """
      try {
          yep();
          nope();
      } catch (err) {
          a(err);
          b(err);
      } finally {
          x();
          y();
      }
      """

test "try-catch (with `catch` and `finally` in opposite order)" ->
  esl '''
      (try (yep)
           (nope)
           (finally (x) (y))
           (catch err (a err) (b err)))
      '''
    ..`@equals` """
      try {
          yep();
          nope();
      } catch (err) {
          a(err);
          b(err);
      } finally {
          x();
          y();
      }
      """

test "try-catch (`catch`; no `finally`)" ->
  esl '''
      (try (yep)
           (nope)
           (catch err (a err) (b err)))
      '''
    ..`@equals` """
      try {
          yep();
          nope();
      } catch (err) {
          a(err);
          b(err);
      }
      """

test "try-catch (`finally`; no `catch`)" ->
  esl '''
      (try (yep)
           (nope)
           (finally (x) (y)))
      '''
    ..`@equals` """
      try {
          yep();
          nope();
      } finally {
          x();
          y();
      }
      """

test "property access (dotting) chains identifiers" ->
  esl "(. a b c)"
    ..`@equals` "a.b.c;"

test "property access (dotting) chains literals" ->
  esl "(. a 1 2)"
    ..`@equals` "a[1][2];"

test "property access (dotting) can be nested" ->
  esl "(. a (. a (. b name)))"
    ..`@equals` "a[a[b.name]];"

test "property access (dotting) chains mixed literals and identifiers" ->
  esl "(. a b 2 a)"
    ..`@equals` "a.b[2].a;"

test "property access (dotting) treats strings as literals, not identifiers" ->
  esl "(. a \"hi\")"
    ..`@equals` "a['hi'];"

test "computed member expression (\"square brackets\")" ->
  esl "(get a b 5)"
    ..`@equals` "a[b][5];"

##
## Loop constructs
##

test "while loop with explicit body" ->
  esl '(while (-- n) (block
                      ((. console log) "ok")
                      ((. console log) "still ok")))'
    ..`@equals` "while (--n) {\n    console.log('ok');\n    console.log('still ok');\n}"

test "while loop with explicit body that contains a block" ->
  esl '(while (-- n) (block
                      (block a)))'
    ..`@equals` "while (--n) {\n    {\n        a;\n    }\n}"

test "while loop with implicit body" ->
  esl '(while (-- n) ((. console log) "ok")
                     ((. console log) "still ok"))'
    ..`@equals` "while (--n) {\n    console.log('ok');\n    console.log('still ok');\n}"

test "do/while loop with implicit body" ->
  esl '(dowhile (-- n) ((. console log) "ok")
                     ((. console log) "still ok"))'
    ..`@equals` "do {\n    console.log('ok');\n    console.log('still ok');\n} while (--n);"

test "do/while loop with explicit body" ->
  esl '(dowhile (-- n) (block
                        ((. console log) "ok")
                        ((. console log) "still ok")))'
    ..`@equals` "do {\n    console.log('ok');\n    console.log('still ok');\n} while (--n);"

test "for loop with implicit body" ->
  esl '(for (var x 1) (< x 10) (++ x) ((. console log) "ok")
                                    ((. console log) "still ok"))'
    ..`@equals` "for (var x = 1; x < 10; ++x) {\n    console.log('ok');\n    console.log('still ok');\n}"

test "for loop with explicit body" ->
  esl '(for (var x 1) (< x 10) (++ x) (block ((. console log) "ok")
                                           ((. console log) "still ok")))'
    ..`@equals` "for (var x = 1; x < 10; ++x) {\n    console.log('ok');\n    console.log('still ok');\n}"

test "for loop with no body" ->
  esl '(for (var x 1) (< x 10) (++ x))'
    ..`@equals` "for (var x = 1; x < 10; ++x) {\n}"

test "for loop with null update" ->
  esl '(for (var x 1) (< x 10) () ((. console log) "ok")
                                ((. console log) "still ok"))'
    ..`@equals` "for (var x = 1; x < 10;) {\n    console.log('ok');\n    console.log('still ok');\n}"

test "for loop with null init, update and test" ->
  esl '(for () () () ((. console log) "ok")
                     ((. console log) "still ok"))'
    ..`@equals` "for (;;) {\n    console.log('ok');\n    console.log('still ok');\n}"

test "for-in loop with implicit body" ->
  esl '(forin (var x) xs ((. console log) x))'
    ..`@equals` "for (var x in xs) {\n    console.log(x);\n}"

test "for-in loop with explicit body" ->
  esl '(forin (var x) xs (block ((. console log) x)))'
    ..`@equals` "for (var x in xs) {\n    console.log(x);\n}"

test "multiple statements in program" ->
  esl '((. console log) "hello") ((. console log) "world")'
    ..`@equals` "console.log('hello');\nconsole.log('world');"

test "function with implicit block body" ->
  esl '(lambda (x) ((. console log) "hello") \
                   ((. console log) "world"))'
    ..`@equals` "(function (x) {\n    console.log(\'hello\');\n    console.log(\'world\');\n});"

test "function with explicit block body" ->
  esl '(lambda (x) (block
                      ((. console log) "hello") \
                      ((. console log) "world")))'
    ..`@equals` "(function (x) {\n    console.log(\'hello\');\n    console.log(\'world\');\n});"

##
## Macros and quoting
##

test "quoting a list produces array" ->
  esl "'(1 2 3)"
    eval ..
      ..type `@equals` "list"
      ..values
        ..length `@equals` 3
        ..0
          ..type `@equals` "atom"
          ..value `@equals` "1"
        ..1
          ..type `@equals` "atom"
          ..value `@equals` "2"
        ..2
          ..type `@equals` "atom"
          ..value `@equals` "3"

test "quoting strings produces string AST object" ->
  esl "'\"hi\""
    eval ..
      ..type `@equals` "string"
      ..value `@equals` "hi"


test "quoting atoms produces an object representing it" ->
  esl "'fun"
    eval ..
      ..type `@equals` "atom"
      ..value `@equals` "fun"

test "simple quoting macro" ->
  esl "(macro random (lambda () (return '((. Math random)))))
       (+ (random) (random))"
    ..`@equals` "Math.random() + Math.random();"

test "macro constructor given object imports properties as macros" ->
  esl '''
      (macro (object a (lambda () (return '"hi a"))
                     b (lambda () (return '"hi b"))))
      (a) (b)
      '''
   ..`@equals` "'hi a';\n'hi b';"

test "simple unquoting macro" ->
  esl "(macro call (lambda (x) (return `(,x))))
       (call three)"
    ..`@equals` "three();"

test "empty-list-returning macro" ->
  esl "(macro shouldbenull (lambda () (return '())))
       (shouldbenull)"
    ..`@equals` "null;"

test "empty-list-returning macro (using quasiquote)" ->
  esl "(macro shouldbenull (lambda () (return `())))
       (shouldbenull)"
    ..`@equals` "null;"

test "nothing-returning macro" ->
  esl "(macro nothing (lambda () (return undefined)))
       (nothing)"
    ..`@equals` ""

test "macros mask others defined before with the same name" ->
  esl "(macro m (lambda () (return ())))
       (macro m (lambda () (return '((. console log) \"hi\"))))
       (m)"
    ..`@equals` "console.log('hi');"

test "macros can be masked in the current scope by assigning null" ->
  esl "(macro array)
       (array 1 2)"
    ..`@equals` "array(1, 2);"

test "macros can be defined inside function bodies" ->
  esl "(var f (lambda (x)
         (macro x (lambda () (return '5)))
         (return (x))))"
    ..`@equals` "var f = function (x) {\n    return 5;\n};"

test "macros go out of scope at the end of the nesting level" ->
  esl "(var f (lambda (x)
         (macro x (lambda () (return '5)))
         (return (x))))
       (x)"
    ..`@equals` "var f = function (x) {\n    return 5;\n};\nx();"

test "macro constructor given 2 atoms aliases the second to the first" ->
  esl "(macro list array)
       (list a 1 b 2)"
    ..`@equals` "[\n    a,\n    1,\n    b,\n    2\n];"

test "dead simple quasiquote" ->
  esl "(macro q (lambda () (return `(+ 2 3))))
       (q)"
    ..`@equals` "2 + 3;"

test "quasiquote is like quote if no unquotes contained" ->
  esl "(macro rand (lambda ()
                  (return `(* 5
                      ((. Math random))))))
       (rand)"
    ..`@equals` "5 * Math.random();"

test "macros can quasiquote to unquote arguments into output" ->
  esl "(macro rand (lambda (upper)
                  (return `(* ,upper
                      ((. Math random))))))
       (rand 5)"
    ..`@equals` "5 * Math.random();"

test "macro env can create atoms out of strings or numbers" ->
  esl """
      (macro m (lambda () (return ((. this atom) 42))))
      (m)"""
    ..`@equals` "42;"

test "macro env can create sexpr AST nodes equivalently to quoting" ->
  with-quote =
    esl """
        (macro m (lambda () (return '(a \"b\"))))
        (m)"""
  with-construct =
    esl """
        (macro m (lambda ()
                  (return ((. this list)
                           ((. this atom) "a")
                           ((. this string) "b")))))
        (m)"""
  with-quote `@equals` with-construct

test "macros can evaluate number arguments to JS and convert them back again" ->
  esl """
       (macro incrementedTimesTwo (lambda (x)
                    (var y (+ 1 ((. this evaluate) x)))
                    (var xAsSexpr ((. this atom) ((. y toString))))
                    (return `(* ,xAsSexpr 2))))
       (incrementedTimesTwo 5)
       """
    ..`@equals` "6 * 2;"

test "macros can evaluate object arguments" ->
  # This macro uses this.evaluate to compile and evaluate a list that expands
  # to an object, then stringifies it.
  esl """
       (macro objectAsString (lambda (input)
                    (= obj ((. this evaluate) input))
                    (return ((. this string) ((. JSON stringify) obj)))))
       (objectAsString (object a 1))
       """
    ..`@equals` "'{\"a\":1}';"

test "macros can evaluate statements" ->
  # This macro uses this.evaluate to compile and run an if-statement.  A
  # statement does not evaluate to a value, so we check for undefined.
  esl """
       (macro evalThis (lambda (input)
                    (= obj ((. this evaluate) input))
                    (if (=== obj undefined)
                        (return ((. this atom) "yep"))
                        (return ((. this atom) "nope")))))
       (evalThis (if 1 (block) (block)))
       """
    ..`@equals` "yep;"

test "macros can unquote arrays into quasiquoted lists (non-splicing)" ->
  esl "(macro what (lambda (x)
                  (return `(,x))))
       (what (+ 2 3))"
    ..`@equals` "(2 + 3)();"

test "macros can splice arrays into quasiquoted lists" ->
  esl "(macro sumOf (lambda (xs) (return `(+ ,@xs))))
       (sumOf (1 2 3))"
    ..`@equals` "1 + 2 + 3;"

test "macros can splice in empty arrays" ->
  esl "(macro sumOf (lambda (xs) (return `(+ 1 2 ,@xs))))
       (sumOf ())"
    ..`@equals` "1 + 2;"

test "quasiquote can contain nested lists" ->
  esl '''
      (macro mean
       (lambda ()
        ; Convert arguments into array
        (var args
             ((. this list apply) null ((. Array prototype slice call) arguments 0)))
        (var total ((. this atom) ((. (. args values length) toString))))
        (return `(/ (+ ,@args) ,total))))
       (mean 1 2 3)
      '''
    ..`@equals` "(1 + 2 + 3) / 3;"

test "macro producing an object literal" ->
  esl "(macro obj (lambda () (return '(object a 1))))
       (obj)"
    ..`@equals` "({ a: 1 });"

test "macro producing a function" ->
  esl "(macro increase (lambda (n)
                      (return `(lambda (x) (return (+ x ,n))))))
       (increase 3)"
    ..`@equals` "(function (x) {\n    return x + 3;\n});"

test "macro deliberately breaking hygiene for function argument anaphora" ->
  esl "(macro : (lambda (body)
       (return `(lambda (it) ,body))))
        (: (return (. it x)))"
    ..`@equals` "(function (it) {\n    return it.x;\n});"

test "macro given nothing produces no output" ->
  esl "(macro null)"
   ..`@equals` ""
  esl "(macro undefined)"
   ..`@equals` ""

test "when returned from an IIFE, macros can share state" ->
  esl """
      (macro
       ((lambda () (var x 0)
        (return (object
                 plusPrev  (lambda (n)
                                   (+= x ((. this evaluate) n))
                                   (return ((. this atom) ((. x toString)))))
                 timesPrev (lambda (n)
                                   (*= x ((. this evaluate) n))
                                   (return ((. this atom) ((. x toString))))))))))
      (plusPrev 2) (timesPrev 9)
       """
   ..`@equals` "2;\n18;"

test "error thrown by macro is caught with a descriptive message" ->

  tests =
    # The macro throws an Error
    * code : """
             (macro x (lambda () (throw (Error "aaah"))))
             (x)
             """
      desired-error : "Error evaluating macro `x` (called at line 2, column 0): aaah"

    # The macro has a logical error, and a ReferenceError is thrown
    * code : """
             (macro x (lambda () (m)))
             (x)
             """
      desired-error : "Error evaluating macro `x` (called at line 2, column 0): m is not defined"


      # The macro returns a call to itself, recurs infinitely, overflows the
      # stack, and a RangeError is thrown.
      #
      # Q:  Why are we testing for 2 possible errors?
      #
      # A:  Because JavaScript implementations are really flaky about catching
      # stack overflow errors.  When the stack overflows and a RangeError is
      # thrown, one of 2 outcomes is possible:
      #
      # 1. The error is delivered to the try-catch that we wrap around macro
      #    calls.  The catch adds helpful extra information to the error before
      #    rethrowing it.
      #
      #    So we get the augmented error message here.
      #
      # 2. The implementation arbitrarily decides that the stack is too full to
      #    be doing any more function calls, and ignores the try-catch because
      #    it feels like it.
      #
      #    So we get the generic error message here.
      #
      #    (Or maybe the implementation also throws past this try-catch in the
      #    tests, and the tests crash.  We, uh, just hope that doesn't happen?
      #    It hasn't happened for me for some reason.  Yet.)
    * code: """
            (macro test
             (lambda (x) (return '(test))))
            (test)
            """
      desired-error: [
        * "Error evaluating macro `test` (called at unknown location; likely returned from a macro): Maximum call stack size exceeded"
        * "Maximum call stack size exceeded"
      ]

  tests.for-each (it, i) ~>
    caught = false
    try
      esl it.code
    catch e
      caught := true
      if (typeof! it.desired-error) is \Array
        if it.desired-error .some (is e.message)
          @pass "Error message matches one of the options"
        else
          fail-message = "Error message doesn't match any of the options:\n"
          fail-message += "The message was: '#{e.message}'.\nCorrect options were:"
          for x in it.desired-error
            fail-message += "\n - #{x}"
          @fail fail-message
      else
        @equals e.message, it.desired-error, "Error message matches"
    finally
      if caught then @pass "Threw an error"
      else @fail "Code #i did not throw an error (expected it to)"

test "macro constructor called with no arguments is an error" ->
  (-> esl "(macro)")
    ..`@throws` Error

test "macro constructor loading from IIFE can load nothing" ->
  esl """
      (macro ((lambda ())))
       """
   ..`@equals` ""

test "macro can return multiple statements by returning an array" ->
  esl "(macro declareTwo (lambda () (return (array '(var x 0) '(var y 1)))))
       (declareTwo)"
   ..`@equals` "var x = 0;\nvar y = 1;"

test "macro can check argument type and get its value" ->
  esl '''
      (macro stringy (lambda (x)
       (if (== (. x type) "atom")
        (return ((. this string) (+ "atom:" (. x value))))
        (block
         (if (== (. x type) "string")
          (return x)
          (return "An unexpected development!"))))))
      (stringy a)
      (stringy "b")
      '''
    ..`@equals` "'atom:a';\n'b';"

test "macro returning atom with empty or null name fails" ->
  self = this
  <[ "" null undefined ]>.for-each ->
    self.throws do
      -> esl """
          (macro mac (lambda () (return ((. this atom) #it))))
          (mac)
          """
      Error

if not running-in-browser
  test "require in macros is relative to the eslisp file" ->

    root-dir = mk-tmp-dir!
    try
      # Create simple module in the root to import as a macro
      module-basename = "#{crypto.random-UUID!}.js"
      module-path = path.join root-dir, module-basename
      fs.write-file-sync module-path, '''
        module.exports = function() {
          return this.string("BOOM SHAKALAKA")
        }
        '''

      # Create an eslisp file in the root that requires the root directory module
      # as a macro
      main-basename = "#{crypto.random-UUID!}.js"
      main-path = path.join root-dir, main-basename
      fs.write-file-sync main-path, """
        (macro (object x (require "./#module-basename")))
        (x)
        """
      # Create a subdirectory
      subdir-basename = "subdir"
      subdir-path = path.join root-dir, subdir-basename
      fs.mkdir-sync subdir-path

      # Create an eslisp file in the sub-directory that requires the module in the
      # root directory (its parent directory) as a macro
      main2-basename = "#{crypto.random-UUID!}.js"
      main2-path = path.join subdir-path, main2-basename
      fs.write-file-sync main2-path, """
        (macro (object x (require "../#module-basename")))
        (x)
        """

      eslc-path = path.join process.cwd!, "bin/eslc"
      # Call the eslisp compiler with current working directory set to the root
      # directory, with both eslisp files in turn, and expect neither to error.
      exec-sync "#eslc-path #main-basename", cwd : root-dir
        ..to-string! `@equals` "'BOOM SHAKALAKA';\n"
      exec-sync "#eslc-path #main2-path", cwd : root-dir
        ..to-string! `@equals` "'BOOM SHAKALAKA';\n"
      # This second one will only succeed if `require` within macros works
      # relative to the eslisp file being compiled.
    finally
      rm-dir-sync root-dir
      @not-ok (fs.exists-sync root-dir), "Temporary directory removed"

  test "macros can be required from node_modules relative to root directory" ->

    # Create dummy temporary package

    module-name = "test-#{crypto.random-UUID!}"
    dir = "./node_modules/#module-name"
    try
      fs.mkdir-sync dir
      fs.write-file-sync "#dir/index.js", "module.exports = function() { }"
      fs.write-file-sync "#dir/package.json", """
      {
        "name": "#module-name",
        "version": "0.1.0",
        "description": "test-generated module; safe to delete",
        "main": "index.js",
        "dependencies": {
        }
      }
      """

      # Attempt to require it and use it as a macro

      esl """
        (macro (object x (require "#module-name")))
        (x)
        """
        ..`@equals` ""
    finally
      rm-dir-sync dir

  test "macros required from separate modules can access complation env" ->

    # To set up, create a temporary file with the appropriate macro contents
    { name, cleanup } = mk-tmp-file!
    try
      fs.write-file-sync name, """
        module.exports = function() {
          // Return two statements: a string and a generated symbol
          return [
            this.atom("ok"),
            this.atom("ok2")
          ];
        };
        """

      code = esl """
        (macro (object x (require "#name")))
        (x)
        """

      code.split "\n"
        ..length `@equals` 2
        ..0 `@equals` "ok;"
        ..1 `@equals` "ok2;"
    finally
      cleanup!

test "macro function can be returned from IIFE" ->
  # IIFE = immediately-invoked function expression
  #
  # Note how the outer function is wrapped in another set of parens to
  # immediately call it.  It returns another function, and *that* becomes the
  # macro.
  esl '''
    (macro say-hi ((lambda ()
      (return (lambda () (return '"hi"))))))
    (say-hi)
    '''
    ..`@equals` "'hi';"

test "IIFE given to macro can itself contain other macros" ->
  esl '''
    (macro say-hi ((lambda ()
      (macro x (lambda() (return ''"hi")))
      (return (lambda () (return (x)))))))
    (say-hi)
    '''
    ..`@equals` "'hi';"

test "macro-generating macro" -> # yes srsly
  esl '''
    (macro define-with-name (lambda (x)
      (return `(macro ,x (lambda () (return `(var hello 5)))))))
    (define-with-name what)
    (what)
    '''
    ..`@equals` "var hello = 5;"

test "macro generating macro and macro call" -> # yes srsly squared
  esl '''
    (macro define-and-call (lambda (x)
      (return (array `(macro what (lambda () (return `(hello))))
                     `(what)))))
    (define-and-call)
    '''
    ..`@equals` "hello();"

test "macros capture from outer env" ->
  esl '''
    (macro f (lambda () (return '"hello")))
    (macro g (lambda () (return '(f))))
    (g)
    '''
    ..`@equals` "'hello';"

test "macros allow redefinition of captured macros" ->
  # Later redefinitions in a macro's scope do take effect.
  esl '''
    (macro say (lambda () (return '(no))))
    (macro m   (lambda () (return '(say))))
    (macro say (lambda () (return '(yes))))
    (m)
    '''
    ..`@equals` "yes();"

test "macro can return code that calls itself" ->
  esl '''
  (macro test
   (lambda (x)
    (if x (return x)
          (return '(test fromSelfCall)))))

  (test)
  '''
    ..`@equals` "fromSelfCall;"

test "invalid AST returned by macro throws error" ->
  @throws do
    ->
      # `console.log` is invalid as a variable name, but if used as if it were
      # one, without checking if the AST makes sense, this will compile to
      # valid JavaScript code of `console.log('hi');`!
      esl '''
        (macro hack (lambda () (return '(console.log "hi"))))
        (hack)
        '''
    Error

test "macro multi-returning with bad values throws descriptive error" ->
  try
    esl '''
      (macro breaking (lambda () (return (array null))))
      (breaking)
      '''
  catch e
    e.message `@equals` "Unexpected `Null` value received in multi-return"
    return

  @fail!

test "macro return intermediates may be invalid if fixed by later macro" ->
  # `...` is an invalid variable name, but since it's corrected by a later
  # macro before evaluation, that's fine.
  esl '''
    (macro callDots (lambda () (return '(...))))
    (macro replaceDots (lambda () (return 'x)))
    (replaceDots (callDots))
    '''
      ..`@equals` "x;"

test "macro can return estree object" ->
  esl '''
    (macro identifier (lambda ()
      (return (object "type" "Identifier"
                      "name" "x"))))
    (identifier)
    '''
      ..`@equals` "x;"

test "macro can multi-return estree objects" ->
  esl '''
    (macro identifiers (lambda ()
      (return (array
               (object "type" "Identifier"
                       "name" "x")
               (object "type" "Identifier"
                       "name" "y")))))
    (identifiers)
    '''
      ..`@equals` "x;\ny;"

test "macro can multi-return a combination of estree and sexprs" ->
  esl '''
    (macro identifiers (lambda ()
      (return (array
               (object "type" "Identifier"
                       "name" "x")
               'x))))
    (identifiers)
    '''
      ..`@equals` "x;\nx;"

test "macro can compile and return parameter as estree" ->
  esl '''
    (macro that (lambda (x)
      (return ((. this compile) x))))
    (that 3)
    (that "hi")
    (that (c))
    (that (object a b))
    '''
      ..`@equals` "3;\n'hi';\nc();\n({ a: b });"

test "macro can handle new-ish JS features like ClassDeclaration" ->
  esl '''
    (macro test
     (lambda ()
      (return (object
        "type" "ClassDeclaration"
        "id" (object "type" "Identifier" "name" "A")
        "superClass" null
        "body" (object
          "type" "ClassBody"
          "body" (array))))))
    (test)
    '''
      ..`@equals` "class A {\n}"

if not running-in-browser
  test "macroRequire can load a macro from .esl file" ->
    { name, cleanup } = mk-tmp-file \.esl
    try
      fs.write-file-sync name, '''
      (= (. module exports) (lambda (x) (return `(hiFromOtherFile ,x))))
      '''
      esl """
        (macroRequire test "#name")
        (test asd)
        """
          ..`@equals` "hiFromOtherFile(asd);"
    finally
      cleanup!

  test "macroRequire can load macros from .esl file (as object)" ->
    { name, cleanup } = mk-tmp-file \.esl
    try
      fs.write-file-sync name, '''
      (= (. module exports)
         (object a (lambda (x) (return 'a))
                 b (lambda (x) (return 'b))))
      '''
      esl """
        (macroRequire "#name")
        (a)
        (b)
        """
          ..`@equals` "a;\nb;"
    finally
      cleanup!

  test "macroRequire can load a macro from .js file outputting estree" ->
    { name, cleanup } = mk-tmp-file \.js
    try
      fs.write-file-sync name, '''
      module.exports = function () {
        return { type: "Identifier", name: "hiFromOtherFile" }
      }
      '''
      esl """
        (macroRequire test "#name")
        (test asd)
        """
          ..`@equals` "hiFromOtherFile;"
    finally
      cleanup!

  test "macroRequire 1-arg object import does not clobber undefined or pollute macroTable" ->
    { name, cleanup } = mk-tmp-file \.esl
    try
      fs.write-file-sync name, '''
      (= (. module exports)
         (object a (lambda () (return '"fromA"))))
      '''
      esl """
        (macro undefined (lambda () (return '"kept")))
        (macroRequire #{JSON.stringify name})
        (a)
        (undefined)
        """
        ..`@equals` "'fromA';\n'kept';"

      esl """
        (macroRequire #{JSON.stringify name})
        (macro checkKeys (lambda ()
          (var tbl (. this macroTable parent contents))
          (var hasOwn (. Object prototype hasOwnProperty))
          (return (array
            ((. this atom) ((. hasOwn call) tbl "a"))
            ((. this atom) ((. hasOwn call) tbl "undefined"))))))
        (checkKeys)
        """
        ..`@equals` "true;\nfalse;"
    finally
      cleanup!

  test "macroRequire resolves paths relative to env.filename, cwd fallback, and absolute paths" ->
    root-dir = mk-tmp-dir!
    try
      sub-dir = path.join root-dir, "sub"
      fs.mkdir-sync sub-dir

      parent-mod = path.join root-dir, "parent-mod.esl"
      local-mod  = path.join sub-dir, "local-mod.esl"
      abs-mod    = path.join root-dir, "abs-mod.js"
      entry-file = path.join sub-dir, "entry.esl"

      fs.write-file-sync parent-mod, '''
      (= (. module exports) (lambda () (return '"fromParent")))
      '''
      fs.write-file-sync local-mod, '''
      (= (. module exports) (lambda () (return '"fromLocal")))
      '''
      fs.write-file-sync abs-mod, '''
      module.exports = function () { return this.string("fromAbs"); };
      '''

      rel-code = '''
      (macroRequire local "./local-mod.esl")
      (macroRequire par "../parent-mod.esl")
      (local)
      (par)
      '''

      # Absolute options.filename
      esl rel-code, filename : entry-file
        ..`@equals` "'fromLocal';\n'fromParent';"

      # Relative options.filename
      esl rel-code, filename : (path.relative process.cwd!, entry-file)
        ..`@equals` "'fromLocal';\n'fromParent';"

      # Unnamed compilation falls back to process.cwd()
      rel-from-cwd = path.relative process.cwd!, parent-mod
      esl """
        (macroRequire par #{JSON.stringify rel-from-cwd})
        (par)
        """
        ..`@equals` "'fromParent';"

      # Absolute require path still works when options.filename is in another directory
      esl """
        (macroRequire abs #{JSON.stringify abs-mod})
        (abs)
        """, filename : entry-file
        ..`@equals` "'fromAbs';"
    finally
      rm-dir-sync root-dir

  test "macroRequire propagates filename to nested .esl macros and sets module.paths" ->
    root-dir = mk-tmp-dir!
    try
      sub-dir = path.join root-dir, "sub"
      fs.mkdir-sync sub-dir

      fs.write-file-sync (path.join sub-dir, "inner.esl"), '''
      (= (. module exports) (lambda () (return '"fromInner")))
      '''
      fs.write-file-sync (path.join sub-dir, "helper.js"), '''
      module.exports = function () { return this.string("fromHelper"); };
      '''
      fs.write-file-sync (path.join sub-dir, "outer.esl"), '''
      (macroRequire inner "./inner.esl")
      (macro helper (require "./helper.js"))
      (= (. module exports) (lambda ()
        (return (array ((. this string) (inner)) ((. this string) (helper))))))
      '''
      fs.write-file-sync (path.join sub-dir, "paths.js"), '''
      module.exports = function () { return this.string(module.paths[0]); };
      '''

      entry-file = path.join root-dir, "entry.esl"

      esl '''
        (macroRequire outer "./sub/outer.esl")
        (outer)
        ''', filename : entry-file
        ..`@equals` "'fromInner';\n'fromHelper';"

      paths-out = esl '''
        (macroRequire getPath "./sub/paths.js")
        (getPath)
        ''', filename : entry-file
      (eval paths-out) `@equals` (path.join (path.resolve sub-dir), "node_modules")
    finally
      rm-dir-sync root-dir
else
  test "macroRequire throws clear error in browser environment" ->
    (-> esl '(macroRequire "./x.esl")')
      ..`@throws` /macroRequire is not supported in this environment/

test "multiple invocations of the compiler are separate" ->
  esl "(macro what (lambda () (return 'hi)))"
  esl "(what)"
    .. `@equals` "what();" # instead of "hi;"

test "transform-macro can replace contents" ->
  wrapper = ->
    @list do
      @atom \*
      @atom \3
      @atom \4
  esl "(+ 1 2)" transform-macros : [ wrapper ]
    .. `@equals` "3 * 4;"

test "transform-macro can return null" ->
  wrapper = -> null
  esl "(+ 1 2)" transform-macros : [ wrapper ]
    .. `@equals` ""

test "transform-macro can return empty array" ->
  wrapper = -> []
  esl "(+ 1 2)" transform-macros : [ wrapper ]
    .. `@equals` ""

test "transform-macro can receive arguments" ->
  wrapper = (...args) ->
    @list.apply null [ @atom "hi" ].concat args
  esl "(+ 1 2) (+ 3 4)" transform-macros : [ wrapper ]
    .. `@equals` "hi(1 + 2, 3 + 4);"

test "transform-macro can multi-return" ->
  wrapper = (...args) ->
    [ (@atom \hi), (@atom "yo") ]
  esl "" transform-macros : [ wrapper ]
    .. `@equals` "hi;\nyo;"

test "multiple transform-macros can be used" ->
  wrapper-passthrough = (...args) -> args
  esl "(+ 1 2)" transform-macros : [ wrapper-passthrough, wrapper-passthrough ]
    .. `@equals` "1 + 2;"

test "multiple transform-macros are applied in order" ->
  wrap1 = (...args) -> @list.apply null [ @atom \one ].concat args
  wrap2 = (...args) -> @list.apply null [ @atom \two ].concat args
  wrap3 = (...args) -> @list.apply null [ @atom \three ].concat args
  esl "zero" transform-macros : [ wrap1, wrap2, wrap3 ]
    .. `@equals` "three(two(one(zero)));"

##
## Source maps
##

test-async "identifier source map" ->>
  { code, map } = esl.with-source-map "x" filename : "test.esl"

  code `@equals` "x;"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 1
      ..column `@equals` 0
      ..name `@equals` \x

test-async "identifier source map (with leading spaces)" ->>
  { code, map } = esl.with-source-map "   x" filename : "test.esl"

  code `@equals` "x;"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 1
      ..column `@equals` 3
      ..name `@equals` \x


test-async "boolean literal source map" ->>

  { code, map } = esl.with-source-map "true" filename : "test.esl"

  code `@equals` "true;"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 1
      ..column `@equals` 0
      @not-ok ..name

test-async "number literal source map" ->>

  { code, map } = esl.with-source-map "42" filename : "test.esl"

  code `@equals` "42;"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 1
      ..column `@equals` 0
      @not-ok ..name

test-async "string literal source map" ->>

  { code, map } = esl.with-source-map '"hello"' filename : "test.esl"

  code `@equals` "'hello';"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 1
      ..column `@equals` 0
      @not-ok ..name

test-async "call expression source map" ->>

  { code, map } = esl.with-source-map '(f a b)' filename : "test.esl"

  code `@equals` "f(a, b);"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1
    ..names `@deep-equals` <[ f a b ]>

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 1
      ..column `@equals` 1
      ..name `@equals` \f
    ..original-position-for line : 1 column : 2
      ..line `@equals` 1
      ..column `@equals` 3
      ..name `@equals` \a
    ..original-position-for line : 1 column : 5
      ..line `@equals` 1
      ..column `@equals` 5
      ..name `@equals` \b

test-async "macro return source map" ->>

  { code, map } = esl.with-source-map '(+ a b)' filename : "test.esl"

  code `@equals` "a + b;"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1
    ..names `@deep-equals` <[ a b ]>

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 1
      ..column `@equals` 3
      ..name `@equals` \a
    ..original-position-for line : 1 column : 2
      ..line `@equals` 1
      ..column `@equals` 1
      @not-ok ..name
    ..original-position-for line : 1 column : 4
      ..line `@equals` 1
      ..column `@equals` 5
      ..name `@equals` \b

test-async "macro return source map (across multiple lines)" ->>

  { code, map } = esl.with-source-map '(+\na\nb)' filename : "test.esl"

  code `@equals` "a + b;"

  map := JSON.parse map
    ..version `@equals` 3
    ..sources.length `@equals` 1
    ..sources-content.length `@equals` 1
    ..names `@deep-equals` <[ a b ]>

  await consume-map map, ~> it
    ..original-position-for line : 1 column : 0
      ..line `@equals` 2
      ..column `@equals` 0
      ..name `@equals` \a
    ..original-position-for line : 1 column : 2
      ..line `@equals` 1
      ..column `@equals` 1
      @not-ok ..name
    ..original-position-for line : 1 column : 4
      ..line `@equals` 3
      ..column `@equals` 0
      ..name `@equals` \b

##
## ES6+ macros
##

compile-estree = (...nodes) ->
  esl "", transform-macros : [ -> nodes ]

id = (name) -> { type: \Identifier, name }
lit = (value) -> { type: \Literal, value }

test "ES6+ ArrowFunctionExpression (top-level, nested, block body, async)" ->
  arrow-macro = '''
    (macro arrow (lambda (params body)
      (var paramNodes ((. (. params values) map) (lambda (p) (return ((. this compile) p))) this))
      (var bodyNode ((. this compile) body))
      (return (object
        "type" "ArrowFunctionExpression"
        "params" paramNodes
        "body" bodyNode
        "expression" (!== (. bodyNode type) "BlockStatement")))))
    '''

  # Top-level expression body (statementified)
  esl "#arrow-macro\n(arrow (x) (+ x 1))"
    ..`@equals` "x => x + 1;"

  # Inside var, assignment, call, and return
  esl """
    #arrow-macro
    (var f (arrow (a b) (+ a b)))
    (= g (arrow (x) x))
    (map (arrow (x) (+ x 1)))
    (function make () (return (arrow () 42)))
    """
    ..`@equals` "var f = (a, b) => a + b;\ng = x => x;\nmap(x => x + 1);\nfunction make() {\n    return () => 42;\n}"

  # Block body with return (verifies inFunc context for arrows)
  esl "#arrow-macro\n(arrow (x) (block (return x)))"
    ..`@equals` "x => {\n    return x;\n};"

  # Async arrow with await in block body
  async-arrow =
    type: \ArrowFunctionExpression
    async: true
    params: [ id \x ]
    body:
      type: \BlockStatement
      body: [
        type: \ReturnStatement
        argument:
          type: \AwaitExpression
          argument: id \x
      ]
    expression: false
  (compile-estree async-arrow) `@equals` "async x => {\n    return await x;\n};"

test "ES6+ let/const and destructuring in declarations, assignments, params, and catch" ->
  const-obj =
    type: \VariableDeclaration
    kind: \const
    declarations: [
      type: \VariableDeclarator
      id:
        type: \ObjectPattern
        properties: [
          * type: \Property
            key: id \a
            value: id \a
            kind: \init
            shorthand: true
            computed: false
            method: false
          * type: \Property
            key: id \b
            value: { type: \AssignmentPattern, left: id(\b), right: lit(2) }
            kind: \init
            shorthand: true
            computed: false
            method: false
          * type: \RestElement
            argument: id \rest
        ]
      init: id \obj
    ]

  let-arr =
    type: \VariableDeclaration
    kind: \let
    declarations: [
      type: \VariableDeclarator
      id:
        type: \ArrayPattern
        elements: [ id(\first), null, { type: \RestElement, argument: id \tail } ]
      init: id \arr
    ]

  (compile-estree const-obj, let-arr)
    ..`@equals` "const {a, b = 2, ...rest} = obj;\nlet [first, , ...tail] = arr;"

  destr-assign-arr =
    type: \AssignmentExpression
    operator: \=
    left: { type: \ArrayPattern, elements: [ id(\x), id(\y) ] }
    right: id \pair

  destr-assign-obj =
    type: \AssignmentExpression
    operator: \=
    left:
      type: \ObjectPattern
      properties: [
        * type: \Property, key: id(\a), value: id(\a), kind: \init, shorthand: true, computed: false, method: false
        * type: \Property, key: id(\b), value: id(\b), kind: \init, shorthand: true, computed: false, method: false
      ]
    right: id \obj

  (compile-estree destr-assign-arr, destr-assign-obj)
    ..`@equals` "[x, y] = pair;\n({a, b} = obj);"

  fn-params =
    type: \FunctionDeclaration
    id: id \fn
    params: [
      * type: \ObjectPattern
        properties: [
          type: \Property, key: id(\x), value: id(\x), kind: \init, shorthand: true, computed: false, method: false
        ]
      * type: \AssignmentPattern
        left: id \y
        right: lit 10
      * type: \RestElement
        argument: id \zs
    ]
    body: { type: \BlockStatement, body: [] }

  (compile-estree fn-params)
    ..`@equals` "function fn({x}, y = 10, ...zs) {\n}"

  catch-destr =
    type: \TryStatement
    block: { type: \BlockStatement, body: [] }
    handler:
      type: \CatchClause
      param:
        type: \ObjectPattern
        properties: [
          type: \Property, key: id(\message), value: id(\message), kind: \init, shorthand: true, computed: false, method: false
        ]
      body: { type: \BlockStatement, body: [] }
    finalizer: null

  catch-opt =
    type: \TryStatement
    block: { type: \BlockStatement, body: [] }
    handler:
      type: \CatchClause
      param: null
      body: { type: \BlockStatement, body: [] }
    finalizer: null

  (compile-estree catch-destr, catch-opt)
    ..`@equals` "try {\n} catch ({message}) {\n}\ntry {\n} catch {\n}"

test "ES6+ SpreadElement and enhanced ObjectExpression properties" ->
  arr-spread =
    type: \ArrayExpression
    elements: [ lit(1), { type: \SpreadElement, argument: id \xs } ]

  call-spread =
    type: \CallExpression
    callee: id \f
    'arguments': [ { type: \SpreadElement, argument: id \args } ]

  new-spread =
    type: \NewExpression
    callee: id \C
    'arguments': [ { type: \SpreadElement, argument: id \args } ]

  obj-enhanced =
    type: \ObjectExpression
    properties: [
      * type: \Property
        key: id \a
        value: id \a
        kind: \init
        shorthand: true
        computed: false
        method: false
      * type: \Property
        key: id \k
        value: lit 1
        kind: \init
        shorthand: false
        computed: true
        method: false
      * type: \Property
        key: id \m
        value:
          type: \FunctionExpression
          id: null
          params: []
          body:
            type: \BlockStatement
            body: [ { type: \ReturnStatement, argument: lit 2 } ]
        kind: \init
        shorthand: false
        computed: false
        method: true
      * type: \SpreadElement
        argument: id \other
    ]

  (compile-estree arr-spread, call-spread, new-spread, obj-enhanced)
    ..`@equals` "[\n    1,\n    ...xs\n];\nf(...args);\nnew C(...args);\n({\n    a,\n    [k]: 1,\n    m() {\n        return 2;\n    },\n    ...other\n});"

test "ES6+ TemplateLiteral and TaggedTemplateExpression (top-level and nested)" ->
  tpl =
    type: \TemplateLiteral
    quasis: [
      * type: \TemplateElement, value: { raw: 'hi ', cooked: 'hi ' }, tail: false
      * type: \TemplateElement, value: { raw: '!', cooked: '!' }, tail: true
    ]
    expressions: [ id \name ]

  tagged =
    type: \TaggedTemplateExpression
    tag: id \tag
    quasi:
      type: \TemplateLiteral
      quasis: [
        * type: \TemplateElement, value: { raw: 'a=', cooked: 'a=' }, tail: false
        * type: \TemplateElement, value: { raw: '', cooked: '' }, tail: true
      ]
      expressions: [ id \a ]

  (compile-estree tpl, tagged)
    ..`@equals` "`hi ${ name }!`;\ntag`a=${ a }`;"

  esl '''
    (macro tpl (lambda (expr)
      (return (object
        "type" "TemplateLiteral"
        "quasis" (array
          (object "type" "TemplateElement" "value" (object "raw" "x=" "cooked" "x=") "tail" false)
          (object "type" "TemplateElement" "value" (object "raw" "" "cooked" "") "tail" true))
        "expressions" (array ((. this compile) expr))))))
    (macro html (lambda ()
      (return (object
        "type" "TaggedTemplateExpression"
        "tag" (object "type" "Identifier" "name" "html")
        "quasi" (object
          "type" "TemplateLiteral"
          "quasis" (array (object "type" "TemplateElement" "value" (object "raw" "<p>" "cooked" "<p>") "tail" true))
          "expressions" (array))))))
    (var s (tpl x))
    (var t (html))
    '''
    ..`@equals` "var s = `x=${ x }`;\nvar t = html`<p>`;"

test "ES6+ ClassDeclaration and ClassExpression with MethodDefinition and Super" ->
  dog-class =
    type: \ClassDeclaration
    id: id \Dog
    super-class: id \Animal
    body:
      type: \ClassBody
      body: [
        * type: \MethodDefinition
          key: id \constructor
          value:
            type: \FunctionExpression
            id: null
            params: [ id \n ]
            body:
              type: \BlockStatement
              body: [
                type: \ExpressionStatement
                expression:
                  type: \CallExpression
                  callee: { type: \Super }
                  'arguments': [ id \n ]
              ]
          kind: \constructor
          computed: false
          'static': false
        * type: \MethodDefinition
          key: id \speak
          value:
            type: \FunctionExpression
            id: null
            params: []
            body:
              type: \BlockStatement
              body: [
                type: \ReturnStatement
                argument:
                  type: \CallExpression
                  callee:
                    type: \MemberExpression
                    object: { type: \Super }
                    property: id \speak
                    computed: false
                  'arguments': []
              ]
          kind: \method
          computed: false
          'static': false
        * type: \MethodDefinition
          key: id \id
          value:
            type: \FunctionExpression
            id: null
            params: []
            body:
              type: \BlockStatement
              body: [ { type: \ReturnStatement, argument: lit 1 } ]
          kind: \method
          computed: false
          'static': true
      ]

  anon-class-expr =
    type: \ClassExpression
    id: null
    super-class: null
    body: { type: \ClassBody, body: [] }

  (compile-estree dog-class, anon-class-expr)
    ..`@equals` "class Dog extends Animal {\n    constructor(n) {\n        super(n);\n    }\n    speak() {\n        return super.speak();\n    }\n    static id() {\n        return 1;\n    }\n}\n(class {\n});"

  # ClassDeclaration in block and ClassExpression in var
  esl '''
    (macro clsDecl (lambda (name)
      (return (object
        "type" "ClassDeclaration"
        "id" ((. this compile) name)
        "superClass" null
        "body" (object "type" "ClassBody" "body" (array))))))
    (macro clsExpr (lambda ()
      (return (object
        "type" "ClassExpression"
        "id" null
        "superClass" null
        "body" (object "type" "ClassBody" "body" (array))))))
    (block (clsDecl B))
    (var C (clsExpr))
    '''
    ..`@equals` "{\n    class B {\n    }\n}\nvar C = class {\n};"

test "ES6+ ForOfStatement (for-of, for-await-of, break/continue, blocks and if)" ->
  for-of =
    type: \ForOfStatement
    'await': false
    left:
      type: \VariableDeclaration
      kind: \const
      declarations: [ { type: \VariableDeclarator, id: id(\x), init: null } ]
    right: id \xs
    body: { type: \BlockStatement, body: [ { type: \BreakStatement, label: null } ] }

  for-await-of =
    type: \ForOfStatement
    'await': true
    left:
      type: \VariableDeclaration
      kind: \const
      declarations: [ { type: \VariableDeclarator, id: id(\y), init: null } ]
    right: id \ys
    body: { type: \BlockStatement, body: [ { type: \ContinueStatement, label: null } ] }

  (compile-estree for-of, for-await-of)
    ..`@equals` "for (const x of xs) {\n    break;\n}\nfor await (const y of ys) {\n    continue;\n}"

  esl '''
    (macro forOf (lambda (kind name iter body)
      (return (object
        "type" "ForOfStatement"
        "await" false
        "left" (object
          "type" "VariableDeclaration"
          "kind" (. kind value)
          "declarations" (array (object "type" "VariableDeclarator" "id" ((. this compile) name) "init" null)))
        "right" ((. this compile) iter)
        "body" ((. this compile) body)))))
    (block (forOf let x xs (block (f x))))
    (if ok (forOf const x xs (block)))
    '''
    ..`@equals` "{\n    for (let x of xs) {\n        f(x);\n    }\n}\nif (ok)\n    for (const x of xs) {\n    }"

test "ES6+ async/AwaitExpression and generator/YieldExpression (top-level and blocks)" ->
  top-await =
    type: \AwaitExpression
    argument: id \p

  async-fn =
    type: \FunctionDeclaration
    id: id \run
    async: true
    generator: false
    params: []
    body:
      type: \BlockStatement
      body: [
        type: \ReturnStatement
        argument: { type: \AwaitExpression, argument: id \p }
      ]

  top-yield-empty =
    type: \YieldExpression
    argument: null
    delegate: false

  top-yield-val =
    type: \YieldExpression
    argument: lit 1
    delegate: false

  gen-fn =
    type: \FunctionDeclaration
    id: id \gen
    generator: true
    async: false
    params: []
    body:
      type: \BlockStatement
      body: [
        * type: \ExpressionStatement
          expression: { type: \YieldExpression, argument: lit(1), delegate: false }
        * type: \ExpressionStatement
          expression: { type: \YieldExpression, argument: id(\more), delegate: true }
      ]

  (compile-estree top-await, async-fn, top-yield-empty, top-yield-val, gen-fn)
    ..`@equals` "await p;\nasync function run() {\n    return await p;\n}\nyield;\nyield 1;\nfunction* gen() {\n    yield 1;\n    yield* more;\n}"

test "ES6+ module declarations and dynamic ImportExpression" ->
  imp-def-named =
    type: \ImportDeclaration
    specifiers: [
      * type: \ImportDefaultSpecifier, local: id \def
      * type: \ImportSpecifier, imported: id(\a), local: id(\b)
    ]
    source: lit './mod'

  imp-ns =
    type: \ImportDeclaration
    specifiers: [ { type: \ImportNamespaceSpecifier, local: id \ns } ]
    source: lit './ns'

  imp-side =
    type: \ImportDeclaration
    specifiers: []
    source: lit './side'

  exp-decl =
    type: \ExportNamedDeclaration
    declaration:
      type: \VariableDeclaration
      kind: \const
      declarations: [ { type: \VariableDeclarator, id: id(\x), init: lit(1) } ]
    specifiers: []
    source: null

  exp-spec =
    type: \ExportNamedDeclaration
    declaration: null
    specifiers: [ { type: \ExportSpecifier, local: id(\x), exported: id(\y) } ]
    source: null

  exp-reexport =
    type: \ExportNamedDeclaration
    declaration: null
    specifiers: [ { type: \ExportSpecifier, local: id(\default), exported: id(\foo) } ]
    source: lit './src'

  exp-def-expr =
    type: \ExportDefaultDeclaration
    declaration: lit 42

  exp-def-fn =
    type: \ExportDefaultDeclaration
    declaration:
      type: \FunctionDeclaration
      id: null
      params: []
      body: { type: \BlockStatement, body: [] }

  exp-def-cls =
    type: \ExportDefaultDeclaration
    declaration:
      type: \ClassDeclaration
      id: null
      super-class: null
      body: { type: \ClassBody, body: [] }

  exp-all =
    type: \ExportAllDeclaration
    source: lit './all'

  dyn-imp =
    type: \ImportExpression
    source: lit './dyn'

  (compile-estree imp-def-named, imp-ns, imp-side, exp-decl, exp-spec, exp-reexport, exp-def-expr, exp-def-fn, exp-def-cls, exp-all, dyn-imp)
    ..`@equals` "import def, { a as b } from './mod';\nimport * as ns from './ns';\nimport './side';\nexport const x = 1;\nexport {\n    x as y\n};\nexport {\n    default as foo\n} from './src';\nexport default 42;\nexport default function () {\n}\nexport default class {\n}\nexport * from './all';\nimport('./dyn');"

  esl '''
    (macro dynImport (lambda (src)
      (return (object "type" "ImportExpression" "source" ((. this compile) src)))))
    (var m (dynImport "./mod"))
    '''
    ..`@equals` "var m = import('./mod');"

test "ES2016-ES2021 operators, ChainExpression, MetaProperty, and BigInt" ->
  exp-op = { type: \BinaryExpression, operator: '**', left: lit(2), right: lit(3) }
  nullish-op = { type: \LogicalExpression, operator: '??', left: id(\a), right: id(\b) }
  assign-exp = { type: \AssignmentExpression, operator: '**=', left: id(\a), right: lit(2) }
  assign-and = { type: \AssignmentExpression, operator: '&&=', left: id(\a), right: id(\b) }
  assign-or  = { type: \AssignmentExpression, operator: '||=', left: id(\a), right: id(\b) }
  assign-nc  = { type: \AssignmentExpression, operator: '??=', left: id(\a), right: id(\b) }
  new-target = { type: \MetaProperty, meta: id(\new), property: id(\target) }
  imp-meta   = { type: \MetaProperty, meta: id(\import), property: id(\meta) }

  (compile-estree exp-op, nullish-op, assign-exp, assign-and, assign-or, assign-nc, new-target, imp-meta)
    ..`@equals` "2 ** 3;\na ?? b;\na **= 2;\na &&= b;\na ||= b;\na ??= b;\nnew.target;\nimport.meta;"

  chain-top =
    type: \ChainExpression
    expression:
      type: \MemberExpression
      object: id \a
      property: id \b
      computed: false
      optional: true

  bigint-top =
    type: \Literal
    value: BigInt '42'
    bigint: '42'

  (compile-estree chain-top, bigint-top)
    ..`@equals` "a?.b;\n42n;"

  # Nested inside var via inline macros
  esl '''
    (macro ?? (lambda (l r)
      (return (object "type" "LogicalExpression" "operator" "??" "left" ((. this compile) l) "right" ((. this compile) r)))))
    (macro optChain (lambda ()
      (return (object
        "type" "ChainExpression"
        "expression" (object
          "type" "CallExpression"
          "callee" (object
            "type" "MemberExpression"
            "object" (object
              "type" "MemberExpression"
              "object" (object "type" "Identifier" "name" "a")
              "property" (object "type" "Identifier" "name" "b")
              "computed" false
              "optional" true)
            "property" (object "type" "Identifier" "name" "c")
            "computed" true
            "optional" true)
          "arguments" (array (object "type" "Identifier" "name" "d"))
          "optional" true)))))
    (macro big (lambda (n)
      (var s (. n value))
      (return (object "type" "Literal" "value" (BigInt s) "bigint" s))))
    (var x (?? a b))
    (var y (optChain))
    (var n (big 100))
    '''
    ..`@equals` "var x = a ?? b;\nvar y = a?.b?.[c]?.(d);\nvar n = 100n;"

test "this.evaluate works on FunctionExpression and ClassExpression" ->
  esl '''
    (macro evalFn (lambda (fnAst)
      (var fn ((. this evaluate) fnAst))
      (return ((. this atom) (fn 21)))))
    (evalFn (lambda (x) (return (* x 2))))
    '''
    ..`@equals` "42;"

  esl '''
    (macro makeCls (lambda ()
      (return (object
        "type" "ClassExpression"
        "id" null
        "superClass" null
        "body" (object
          "type" "ClassBody"
          "body" (array
            (object
              "type" "MethodDefinition"
              "key" (object "type" "Identifier" "name" "val")
              "value" (object
                "type" "FunctionExpression"
                "id" null
                "params" (array)
                "body" (object
                  "type" "BlockStatement"
                  "body" (array (object
                    "type" "ReturnStatement"
                    "argument" (object "type" "Literal" "value" 99)))))
              "kind" "method"
              "computed" false
              "static" false)))))))
    (macro evalCls (lambda (clsAst)
      (var C ((. this evaluate) clsAst))
      (return ((. this atom) ((. (new C) val))))))
    (evalCls (makeCls))
    '''
    ..`@equals` "99;"

test "esl.InvalidAstError is exported and matches instanceof" ->
  @equals (typeof esl.InvalidAstError), \function, "InvalidAstError is exported"
  caught = null
  try
    esl "(function (x) (return x))"
  catch err
    caught := err
  @ok (caught instanceof esl.InvalidAstError), "thrown error is instanceof esl.InvalidAstError"
  @ok (caught instanceof Error), "thrown error is instanceof Error"
  @equals caught.name, \InvalidAstError, "error name is InvalidAstError"
  @equals caught.node?type, \FunctionDeclaration, "error attaches offending AST node"

test "ES6+ validator rejects invalid Identifiers and malformed macro AST objects" ->
  # Invalid Identifier inside ArrowFunctionExpression (param and body)
  @throws do
    -> compile-estree { type: \ArrowFunctionExpression, params: [ id 'a.b' ], body: lit(1), expression: true }
    esl.InvalidAstError
    "rejects invalid Identifier in ArrowFunctionExpression param"

  @throws do
    -> compile-estree { type: \ArrowFunctionExpression, params: [ id 'x' ], body: id('a.b'), expression: true }
    esl.InvalidAstError
    "rejects invalid Identifier in ArrowFunctionExpression body"

  # Invalid Identifier inside ClassDeclaration (id and method body)
  @throws do
    -> compile-estree { type: \ClassDeclaration, id: id('a.b'), super-class: null, body: { type: \ClassBody, body: [] } }
    esl.InvalidAstError
    "rejects invalid Identifier in ClassDeclaration id"

  @throws do
    -> compile-estree do
      type: \ClassDeclaration
      id: id \A
      super-class: null
      body:
        type: \ClassBody
        body: [
          type: \MethodDefinition
          key: id \m
          value:
            type: \FunctionExpression
            id: null
            params: []
            body: { type: \BlockStatement, body: [ { type: \ExpressionStatement, expression: id 'a.b' } ] }
          kind: \method
          computed: false
          'static': false
        ]
    esl.InvalidAstError
    "rejects invalid Identifier inside ClassDeclaration method body"

  # Invalid Identifier in ObjectExpression non-computed Property.key
  @throws do
    -> esl "(object a.b 1)"
    esl.InvalidAstError
    "rejects invalid Identifier in ObjectExpression Property.key"

  # Macro returning object missing `type`
  @throws do
    -> esl '''
      (macro bad (lambda () (return (object "foo" 1))))
      (bad)
      '''
    esl.InvalidAstError
    "rejects macro returning { foo: 1 } without type"

  # Macro returning object with unrecognized `type`
  @throws do
    -> esl '''
      (macro bogus (lambda () (return (object "type" "Bogus"))))
      (bogus)
      '''
    esl.InvalidAstError
    "rejects macro returning { type: 'Bogus' }"

if not running-in-browser
  test-async "macros can be defined when eslisp is used from the Node REPL" ->
    @plan 2
    # Spawn a new Node.js REPL process
    spawn "node"
      # Feed it some input:
      ..stdin
        # Require the eslisp module in it
        ..write "eslisp = require('.')\n"
        # Create a stateful eslisp compiler instance
        ..write "x = eslisp.stateful()\n"
        # Define a macro in it
        ..write "x('(macro x (lambda () (return \\'42)))')\n"
        # Call that macro, and log the resulting JavaScript code
        ..write "console.log(x('(x)'))\n"
        ..end!
      ..stdout.pipe concat (.to-string! `@equals` '42;\n')
      ..stderr.pipe concat (.to-string! `@equals` '')
      ..on \close ~> @end!

  test-async "macros can be required from eslisp in Node REPL relative to REPL cwd" ->

    dir-name = mk-tmp-dir!

    # Create dummy temporary file
    module-basename = "#{crypto.random-UUID!}.js"
    module-path = path.join dir-name, module-basename
    fs.write-file-sync module-path, '''
      module.exports = function() {
        return this.atom(42)
      }
      '''

    @plan 4

    spawn "node" cwd : dir-name
      # Feed it some input:
      ..stdin
        # Require the eslisp module in it
        ..write "eslisp = require('#{process.cwd!}')\n"
        # Create a stateful eslisp compiler instance
        ..write "x = eslisp.stateful()\n"
        # Define a macro in it
        ..write "x('(macro x (require \"./#module-basename\"))')\n"
        # Call that macro, and log the resulting JavaScript code
        ..write "console.log(x('(x)'))\n"
        ..end!
      ..stdout.pipe concat (.to-string! `@equals` '42;\n')
      ..stderr.pipe concat (.to-string! `@equals` '')
      ..on \close ~>
        @pass "Node.js process exited"
        e <~ fs.rm dir-name, { +recursive, +force }
        @equals e, null, "Temporary directory removed"

  eslc-path = path.join process.cwd!, "bin/eslc"
  color-env = Object.assign {}, process.env, { FORCE_COLOR : "1" }
  delete color-env.NO_COLOR
  highlight = (s) -> "\x1b[30m\x1b[43m#s\x1b[49m\x1b[39m"
  strip-ansi = (s) -> s.replace /\x1b\[[0-9;]*m/g, ""

  test "CLI highlights InvalidAstError accurately on line > 1" ->
    r = spawn-sync process.exec-path, [ eslc-path ],
      input    : "(+ 1 2)\n  (console.log \"hi\")\n"
      encoding : \utf8
      env      : color-env
    @ok ((strip-ansi r.stderr).index-of "At line 2, column 3:") >= 0,
      "reports line 2, column 3"
    @ok (r.stderr.index-of "  (#{highlight 'console.log'} \"hi\")") >= 0,
      "highlights exact identifier on line 2"

  test "CLI highlights multi-line InvalidAstError without pulling trailing line" ->
    r = spawn-sync process.exec-path, [ eslc-path ],
      input    : "(+ 1 2)\n  ((var x 1)\n   2)\n(ok)\n"
      encoding : \utf8
      env      : color-env
    @ok ((strip-ansi r.stderr).index-of "At line 2, column 2:") >= 0,
      "reports line 2, column 2"
    @ok (r.stderr.index-of "  #{highlight '((var x 1)'}\n#{highlight '   2)'}") >= 0,
      "highlights exact multi-line span across lines 2-3"
    @equals (r.stderr.index-of "(ok)"), -1,
      "does not pull in following line"

  test "CLI handles InvalidAstError without loc cleanly" ->
    r = spawn-sync process.exec-path, [ eslc-path ],
      input    : "(function 123 (x) (return x))\n"
      encoding : \utf8
      env      : color-env
    plain = strip-ansi r.stderr
    @ok (plain.index-of "[Error]") >= 0, "prints [Error]"
    @ok (plain.index-of "[ unknown location ]") >= 0, "prints [ unknown location ]"
    @equals (plain.index-of "Internal error"), -1, "does not crash with Internal error"

  test "CLI highlights invalid ES6+ macro output cleanly" ->
    input = '(macro arrow (lambda (p b) (return (object "type" "ArrowFunctionExpression" "params" (array ((. this compile) p)) "body" ((. this compile) b) "expression" true))))\n  (arrow a.b 1)\n'
    r = spawn-sync process.exec-path, [ eslc-path ],
      input    : input
      encoding : \utf8
      env      : color-env
    plain = strip-ansi r.stderr
    @equals r.stdout, "", "prints no JS to stdout on invalid ES6+ AST"
    @ok (plain.index-of "[Error]") >= 0, "prints [Error]"
    @ok (plain.index-of "At line 2, column 9:") >= 0, "reports line 2, column 9"
    @ok (r.stderr.index-of "  (arrow #{highlight 'a.b'} 1)") >= 0,
      "highlights invalid identifier inside ES6+ arrow macro"
    @equals (plain.index-of "Internal error"), -1, "does not crash with Internal error"

  test "CLI -s writes source map synchronously and exits 5 on write error" ->
    root-dir = mk-tmp-dir!
    try
      input-path = path.join root-dir, "in.esl"
      map-path   = path.join root-dir, "out.map"
      bad-path   = path.join root-dir, "missing-dir", "out.map"
      fs.write-file-sync input-path, "(+ a b)\n"

      ok-res = spawn-sync process.exec-path, [ eslc-path, "-s", map-path, input-path ],
        encoding : \utf8
      @equals ok-res.status, 0, "exits 0 on valid map path"
      @equals ok-res.stdout, "a + b;\n", "prints compiled JS to stdout"
      @ok (fs.exists-sync map-path), "map file exists immediately after exit"
      parsed-map = JSON.parse (fs.read-file-sync map-path, \utf8)
      @equals parsed-map.version, 3, "writes v3 source map"
      @equals parsed-map.sources.length, 1, "includes source entry"
      @equals parsed-map.sources-content.length, 1, "includes sourcesContent"

      err-res = spawn-sync process.exec-path, [ eslc-path, "-s", bad-path, input-path ],
        encoding : \utf8
      @equals err-res.status, 5, "exits 5 on map write error"
      @equals err-res.stdout, "", "emits no JS to stdout on write failure"
      @ok (err-res.stderr.index-of "Error writing to source map output file #bad-path") >= 0,
        "prints map write error to stderr"
    finally
      rm-dir-sync root-dir

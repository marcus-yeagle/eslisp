# ES5 through ES2022 ESTree AST validator and node classification predicates.
# Replaces `esvalid@1.1.0` with zero new runtime dependencies (uses `esutils`).

esutils = require \esutils

class InvalidAstError extends Error
  name : \InvalidAstError

  (@node, @message) ->
    @name = \InvalidAstError
    Error.capture-stack-trace? this, InvalidAstError

to-str = Object.prototype.to-string
get-class = (obj) -> (to-str.call obj).slice 8, -1

merge-state = (state, patch) ->
  Object.assign {}, state, patch

# --- Node category predicates (all null-safe) ---

EXPRESSION_TYPES = <[
  ArrayExpression AssignmentExpression ArrowFunctionExpression AwaitExpression
  BinaryExpression CallExpression ChainExpression ClassExpression
  ConditionalExpression FunctionExpression Identifier ImportExpression Literal
  LogicalExpression MemberExpression MetaProperty NewExpression ObjectExpression
  SequenceExpression TaggedTemplateExpression TemplateLiteral ThisExpression
  UnaryExpression UpdateExpression YieldExpression
]>

DECLARATION_TYPES = <[
  ClassDeclaration FunctionDeclaration VariableDeclaration
]>

STATEMENT_TYPES = <[
  BlockStatement BreakStatement ClassDeclaration ContinueStatement
  DebuggerStatement DoWhileStatement EmptyStatement ExpressionStatement
  ForInStatement ForOfStatement ForStatement FunctionDeclaration IfStatement
  LabeledStatement ReturnStatement SwitchStatement ThrowStatement TryStatement
  VariableDeclaration WhileStatement WithStatement
]>

MODULE_DECLARATION_TYPES = <[
  ExportAllDeclaration ExportDefaultDeclaration ExportNamedDeclaration
  ImportDeclaration
]>

PATTERN_TYPES = <[
  ArrayPattern AssignmentPattern Identifier ObjectPattern RestElement
]>

is-node-type-in = (types, node) ->
  node? and typeof node is \object and typeof node.type is \string and node.type in types

is-expression         = (node) -> is-node-type-in EXPRESSION_TYPES, node
is-declaration        = (node) -> is-node-type-in DECLARATION_TYPES, node
is-statement          = (node) -> is-node-type-in STATEMENT_TYPES, node
is-module-declaration = (node) -> is-node-type-in MODULE_DECLARATION_TYPES, node
is-pattern            = (node) -> is-node-type-in PATTERN_TYPES, node

# --- Operator and keyword tables ---

ASSIGNMENT_OPERATORS = <[
  = += -= *= /= %= <<= >>= >>>= |= ^= &= **= &&= ||= ??=
]>

BINARY_OPERATORS = <[
  == != === !== < <= > >= << >> >>> + - * / % | ^ & in instanceof **
]>

LOGICAL_OPERATORS = <[ || && ?? ]>
UNARY_OPERATORS   = <[ - + ! ~ typeof void delete ]>
UPDATE_OPERATORS  = <[ ++ -- ]>

VARIABLE_DECLARATION_KINDS = <[ var let const ]>
OBJECT_PROPERTY_KINDS      = <[ init get set ]>
METHOD_DEFINITION_KINDS    = <[ constructor method get set ]>

# --- Helpers ---

is-valid-identifier-name = (name) ->
  typeof name is \string and esutils.keyword.is-identifier-name-ES6 name

is-reserved-identifier = (name, state) ->
  esutils.keyword.is-reserved-word-ES5(name, state.strict) or
    (state.in-generator and name is \yield) or
    (state.in-async and name is \await)

is-non-rest-binding-target = (node, state) ->
  return false unless node? and typeof node is \object
  node.type in <[ Identifier ObjectPattern ArrayPattern ]> or
    (state.in-assign-pattern and node.type is \MemberExpression)

is-pattern-element = (node, state) ->
  return false unless node? and typeof node is \object
  is-non-rest-binding-target(node, state) or node.type is \AssignmentPattern

is-property-literal-key = (node) ->
  get-class(node.value) in <[ Number String BigInt ]> or typeof node.bigint is \string

has-use-strict = (stmts) ->
  return false unless Array.is-array stmts
  for stmt in stmts
    if stmt? and stmt.type is \ExpressionStatement and
       stmt.expression? and stmt.expression.type is \Literal and
       typeof stmt.expression.value is \string
      return true if stmt.expression.value is "use strict"
    else
      break
  false

trailing-statement = (node) ->
  return null unless node? and typeof node is \object
  switch node.type
  | \IfStatement =>
    if node.alternate? then node.alternate else node.consequent
  | \LabeledStatement, \ForStatement, \ForInStatement, \ForOfStatement, \WhileStatement, \WithStatement =>
    node.body
  | otherwise => null

is-problematic-if-statement = (node) ->
  return false unless node? and node.type is \IfStatement and node.alternate?
  current = node.consequent
  while current? and typeof current is \object
    if current.type is \IfStatement and not current.alternate?
      return true
    current = trailing-statement current
  false

validate-loc = (node, errs) ->
  return unless node.loc?
  if typeof node.loc isnt \object
    errs.push new InvalidAstError node, "`loc` must be an object or null"
    return
  if node.loc.source? and typeof node.loc.source isnt \string
    errs.push new InvalidAstError node, "`loc.source` must be a string or null"
  if not node.loc.start?
    errs.push new InvalidAstError node, "`loc.start` must be non-null if `loc` is non-null"
  else
    { line, column } = node.loc.start
    if typeof line isnt \number or line % 1 isnt 0 or line < 1
      errs.push new InvalidAstError node, "`loc.start.line` must be a positive integer"
    if typeof column isnt \number or column % 1 isnt 0 or column < 0
      errs.push new InvalidAstError node, "`loc.start.column` must be a non-negative integer"
  if not node.loc.end?
    errs.push new InvalidAstError node, "`loc.end` must be non-null if `loc` is non-null"
  else
    { line, column } = node.loc.end
    if typeof line isnt \number or line % 1 isnt 0 or line < 1
      errs.push new InvalidAstError node, "`loc.end.line` must be a positive integer"
    if typeof column isnt \number or column % 1 isnt 0 or column < 0
      errs.push new InvalidAstError node, "`loc.end.column` must be a non-negative integer"

validate-private-identifier = (node, errs) ->
  validate-loc node, errs
  if not node.name?
    errs.push new InvalidAstError node, "PrivateIdentifier `name` member must be non-null"
  else if not is-valid-identifier-name node.name
    errs.push new InvalidAstError node, "PrivateIdentifier `name` member must be a valid IdentifierName"

validate-module-export-name = (parent, name-node, prop-name, errs) ->
  if not name-node?
    errs.push new InvalidAstError parent, "#{parent.type} `#{prop-name}` member must be an Identifier or string Literal node"
  else if name-node.type is \Identifier
    validate-loc name-node, errs
    if not is-valid-identifier-name name-node.name
      errs.push new InvalidAstError name-node, "#{parent.type} `#{prop-name}` member must have a valid IdentifierName `name` member"
  else if name-node.type is \Literal and typeof name-node.value is \string
    validate-loc name-node, errs
  else
    errs.push new InvalidAstError name-node, "#{parent.type} `#{prop-name}` member must be an Identifier or string Literal node"

validate-spread-element = (node, state, errs) ->
  validate-loc node, errs
  if not is-expression node.argument
    errs.push new InvalidAstError node, "SpreadElement `argument` member must be an expression node"
  if node.argument?
    errs.push ...validate-node node.argument, state

validate-rest-element = (node, state, errs) ->
  validate-loc node, errs
  if not is-non-rest-binding-target node.argument, state
    errs.push new InvalidAstError node, "RestElement `argument` member must be a pattern node"
  if node.argument?
    errs.push ...validate-node node.argument, state

validate-function-params = (node, param-state, errs) ->
  if not Array.is-array node.params
    errs.push new InvalidAstError node, "#{node.type} `params` member must be an array"
    return
  for param, i in node.params
    if not param?
      errs.push new InvalidAstError node, "#{node.type} `params` member must not contain null values"
    else if param.type is \RestElement
      if i isnt node.params.length - 1
        errs.push new InvalidAstError param, "RestElement must be the last parameter"
      validate-rest-element param, param-state, errs
    else
      if not is-pattern-element param, param-state
        errs.push new InvalidAstError param, "#{node.type} params must be pattern nodes"
      errs.push ...validate-node param, param-state
  return

validate-class-member-key = (node, member-state, errs) ->
  if node.computed
    if not is-expression node.key
      errs.push new InvalidAstError node, "computed #{node.type} `key` member must be an expression node"
    if node.key?
      errs.push ...validate-node node.key, member-state
  else
    if not node.key?
      errs.push new InvalidAstError node, "#{node.type} `key` member must be an Identifier, PrivateIdentifier, or Literal node"
    else
      switch node.key.type
      | \Identifier =>
        validate-loc node.key, errs
        if not is-valid-identifier-name node.key.name
          errs.push new InvalidAstError node.key, "#{node.type} `key` members of type Identifier must be an IdentifierName"
      | \PrivateIdentifier =>
        validate-private-identifier node.key, errs
      | \Literal =>
        if not is-property-literal-key node.key
          errs.push new InvalidAstError node.key, "#{node.type} `key` members of type Literal must have a number, string, or bigint `value` member"
        else
          errs.push ...validate-node node.key, member-state
      | otherwise =>
        errs.push new InvalidAstError node.key, "#{node.type} `key` member must be an Identifier, PrivateIdentifier, or Literal node"

# --- Main recursive AST validator ---

validate-node = (node, state, allow-anonymous-decl=false) ->
  errs = []

  if not node? or typeof node isnt \object
    errs.push new InvalidAstError node, "AST node must be a non-null object"
    return errs

  validate-loc node, errs

  recurse = (child) -> validate-node child, state

  switch node.type

  | \ArrayExpression =>
    if not Array.is-array node.elements
      errs.push new InvalidAstError node, "ArrayExpression `elements` member must be an array"
    else
      for element in node.elements
        continue unless element?
        if element.type is \SpreadElement
          validate-spread-element element, state, errs
        else if not is-expression element
          errs.push new InvalidAstError element, "non-null ArrayExpression elements must be expression or SpreadElement nodes"
        else
          errs.push ...recurse element

  | \ArrayPattern =>
    if not Array.is-array node.elements
      errs.push new InvalidAstError node, "ArrayPattern `elements` member must be an array"
    else
      for element, i in node.elements
        continue unless element?
        if element.type is \RestElement
          if i isnt node.elements.length - 1
            errs.push new InvalidAstError element, "RestElement must be the last element of ArrayPattern"
          validate-rest-element element, state, errs
        else
          if not is-pattern-element element, state
            errs.push new InvalidAstError element, "non-null ArrayPattern elements must be pattern nodes"
          errs.push ...recurse element

  | \ArrowFunctionExpression =>
    if node.id?
      errs.push new InvalidAstError node, "ArrowFunctionExpression `id` member must be null"
    if node.generator
      errs.push new InvalidAstError node, "ArrowFunctionExpression cannot be a generator"
    if node.async? and typeof node.async isnt \boolean
      errs.push new InvalidAstError node, "ArrowFunctionExpression `async` member must be a boolean"
    if node.expression? and typeof node.expression isnt \boolean
      errs.push new InvalidAstError node, "ArrowFunctionExpression `expression` member must be a boolean"
    param-state = merge-state state,
      in-generator      : false
      in-async          : Boolean node.async
      in-assign-pattern : false
    validate-function-params node, param-state, errs
    if not node.body? or (node.body.type isnt \BlockStatement and not is-expression node.body)
      errs.push new InvalidAstError node, "ArrowFunctionExpression `body` member must be a BlockStatement or expression node"
    if node.body?
      strict = state.strict or (node.body.type is \BlockStatement and has-use-strict node.body.body)
      body-state = merge-state state,
        in-func           : true
        in-iter           : false
        in-switch         : false
        labels            : []
        strict            : strict
        in-generator      : false
        in-async          : Boolean node.async
        in-assign-pattern : false
      errs.push ...validate-node node.body, body-state

  | \AssignmentExpression =>
    if node.operator not in ASSIGNMENT_OPERATORS
      errs.push new InvalidAstError node, "AssignmentExpression `operator` member must be one of #{JSON.stringify ASSIGNMENT_OPERATORS}"
    left-is-destructuring = node.operator is \= and node.left? and node.left.type in <[ ObjectPattern ArrayPattern ]>
    if not is-expression node.left and not left-is-destructuring
      errs.push new InvalidAstError node, "AssignmentExpression `left` member must be an expression or pattern node"
    if not is-expression node.right
      errs.push new InvalidAstError node, "AssignmentExpression `right` member must be an expression node"
    if node.left?
      left-state = if left-is-destructuring then merge-state state, { in-assign-pattern : true } else state
      errs.push ...validate-node node.left, left-state
    if node.right?
      errs.push ...recurse node.right

  | \AssignmentPattern =>
    if not is-non-rest-binding-target node.left, state
      errs.push new InvalidAstError node, "AssignmentPattern `left` member must be a pattern node"
    if not is-expression node.right
      errs.push new InvalidAstError node, "AssignmentPattern `right` member must be an expression node"
    if node.left?
      errs.push ...recurse node.left
    if node.right?
      errs.push ...validate-node node.right, (merge-state state, { in-assign-pattern : false })

  | \AwaitExpression =>
    if not is-expression node.argument
      errs.push new InvalidAstError node, "AwaitExpression `argument` member must be an expression node"
    if node.argument?
      errs.push ...recurse node.argument

  | \BinaryExpression =>
    if node.operator not in BINARY_OPERATORS
      errs.push new InvalidAstError node, "BinaryExpression `operator` member must be one of #{JSON.stringify BINARY_OPERATORS}"
    left-is-private-in = node.operator is \in and node.left? and node.left.type is \PrivateIdentifier
    if not is-expression node.left and not left-is-private-in
      errs.push new InvalidAstError node, "BinaryExpression `left` member must be an expression node"
    if not is-expression node.right
      errs.push new InvalidAstError node, "BinaryExpression `right` member must be an expression node"
    if node.left?
      if left-is-private-in
        validate-private-identifier node.left, errs
      else
        errs.push ...recurse node.left
    if node.right?
      errs.push ...recurse node.right

  | \BlockStatement =>
    if not Array.is-array node.body
      errs.push new InvalidAstError node, "BlockStatement `body` member must be an array"
    else
      for stmt in node.body
        if not is-statement stmt
          errs.push new InvalidAstError (stmt ? node), "BlockStatement `body` member must only contain statement nodes"
        if stmt?
          errs.push ...recurse stmt

  | \BreakStatement =>
    if node.label?
      if node.label.type isnt \Identifier
        errs.push new InvalidAstError node.label, "BreakStatement `label` member must be an Identifier node"
      else if node.label.name not in state.labels
        errs.push new InvalidAstError node.label, "labelled BreakStatement must have a matching LabeledStatement ancestor"
      errs.push ...recurse node.label
    else if not state.in-iter and not state.in-switch
      errs.push new InvalidAstError node, "BreakStatement must have an IterationStatement or SwitchStatement as an ancestor"

  | \CallExpression =>
    callee-is-super = node.callee? and node.callee.type is \Super
    if not is-expression node.callee and not callee-is-super
      errs.push new InvalidAstError node, "CallExpression `callee` member must be an expression node"
    if node.optional? and typeof node.optional isnt \boolean
      errs.push new InvalidAstError node, "CallExpression `optional` member must be a boolean"
    if node.optional and callee-is-super
      errs.push new InvalidAstError node, "optional CallExpression `callee` must not be Super"
    if not Array.is-array node.arguments
      errs.push new InvalidAstError node, "CallExpression `arguments` member must be an array"
    else
      for arg in node.arguments
        if not arg?
          errs.push new InvalidAstError node, "CallExpression `arguments` member must not contain null values"
        else if arg.type is \SpreadElement
          validate-spread-element arg, state, errs
        else
          if not is-expression arg
            errs.push new InvalidAstError arg, "CallExpression `arguments` member must only contain expression or SpreadElement nodes"
          errs.push ...recurse arg
    if node.callee?
      if callee-is-super
        validate-loc node.callee, errs
      else
        errs.push ...recurse node.callee

  | \CatchClause =>
    param-state = merge-state state, { in-assign-pattern : false }
    if node.param?
      if not is-non-rest-binding-target node.param, param-state
        errs.push new InvalidAstError node, "CatchClause `param` member must be a pattern node or null"
      errs.push ...validate-node node.param, param-state
    if not node.body? or node.body.type isnt \BlockStatement
      errs.push new InvalidAstError node, "CatchClause `body` member must be a BlockStatement node"
    if node.body?
      errs.push ...recurse node.body

  | \ChainExpression =>
    if not node.expression? or node.expression.type not in <[ CallExpression MemberExpression ]>
      errs.push new InvalidAstError node, "ChainExpression `expression` member must be a CallExpression or MemberExpression node"
    if node.expression?
      errs.push ...recurse node.expression

  | \ClassBody =>
    class-state = merge-state state, { strict : true }
    if not Array.is-array node.body
      errs.push new InvalidAstError node, "ClassBody `body` member must be an array"
    else
      for member in node.body
        if not member? or member.type not in <[ MethodDefinition PropertyDefinition StaticBlock ]>
          errs.push new InvalidAstError (member ? node), "ClassBody `body` member must only contain MethodDefinition, PropertyDefinition, or StaticBlock nodes"
        if member?
          errs.push ...validate-node member, class-state

  | \ClassDeclaration =>
    class-state = merge-state state, { strict : true }
    if not node.id?
      if not allow-anonymous-decl
        errs.push new InvalidAstError node, "ClassDeclaration `id` member must be an Identifier node"
    else if node.id.type isnt \Identifier
      errs.push new InvalidAstError node, "ClassDeclaration `id` member must be an Identifier node"
    if node.super-class? and not is-expression node.super-class
      errs.push new InvalidAstError node, "ClassDeclaration `superClass` member must be an expression node or null"
    if not node.body? or node.body.type isnt \ClassBody
      errs.push new InvalidAstError node, "ClassDeclaration `body` member must be a ClassBody node"
    if node.id?
      errs.push ...validate-node node.id, class-state
    if node.super-class?
      errs.push ...validate-node node.super-class, class-state
    if node.body?
      errs.push ...validate-node node.body, class-state

  | \ClassExpression =>
    class-state = merge-state state, { strict : true }
    if node.id? and node.id.type isnt \Identifier
      errs.push new InvalidAstError node, "ClassExpression `id` member must be an Identifier node or null"
    if node.super-class? and not is-expression node.super-class
      errs.push new InvalidAstError node, "ClassExpression `superClass` member must be an expression node or null"
    if not node.body? or node.body.type isnt \ClassBody
      errs.push new InvalidAstError node, "ClassExpression `body` member must be a ClassBody node"
    if node.id?
      errs.push ...validate-node node.id, class-state
    if node.super-class?
      errs.push ...validate-node node.super-class, class-state
    if node.body?
      errs.push ...validate-node node.body, class-state

  | \ConditionalExpression =>
    if not is-expression node.test
      errs.push new InvalidAstError node, "ConditionalExpression `test` member must be an expression node"
    if not is-expression node.alternate
      errs.push new InvalidAstError node, "ConditionalExpression `alternate` member must be an expression node"
    if not is-expression node.consequent
      errs.push new InvalidAstError node, "ConditionalExpression `consequent` member must be an expression node"
    if node.test?       then errs.push ...recurse node.test
    if node.alternate?  then errs.push ...recurse node.alternate
    if node.consequent? then errs.push ...recurse node.consequent

  | \ContinueStatement =>
    if not state.in-iter
      errs.push new InvalidAstError node, "ContinueStatement must have an IterationStatement as an ancestor"
    if node.label?
      if node.label.type isnt \Identifier
        errs.push new InvalidAstError node.label, "ContinueStatement `label` member must be an Identifier node"
      else if node.label.name not in state.labels
        errs.push new InvalidAstError node.label, "labelled ContinueStatement must have a matching LabeledStatement ancestor"
      errs.push ...recurse node.label

  | \DebuggerStatement => null

  | \DoWhileStatement =>
    if not is-statement node.body
      errs.push new InvalidAstError node, "DoWhileStatement `body` member must be a statement node"
    if not is-expression node.test
      errs.push new InvalidAstError node, "DoWhileStatement `test` member must be an expression node"
    if node.body?
      errs.push ...validate-node node.body, (merge-state state, { in-iter : true })
    if node.test?
      errs.push ...recurse node.test

  | \EmptyStatement => null

  | \ExportAllDeclaration =>
    if not node.source? or node.source.type isnt \Literal or typeof node.source.value isnt \string
      errs.push new InvalidAstError node, "ExportAllDeclaration `source` member must be a string Literal node"
    if node.exported?
      validate-module-export-name node, node.exported, \exported, errs
    if node.source?
      errs.push ...recurse node.source

  | \ExportDefaultDeclaration =>
    if not node.declaration?
      errs.push new InvalidAstError node, "ExportDefaultDeclaration `declaration` member must be non-null"
    else
      decl-type = node.declaration.type
      if decl-type in <[ FunctionDeclaration ClassDeclaration ]>
        errs.push ...validate-node node.declaration, state, true
      else if is-expression node.declaration
        errs.push ...recurse node.declaration
      else
        errs.push new InvalidAstError node, "ExportDefaultDeclaration `declaration` member must be a FunctionDeclaration, ClassDeclaration, or expression node"
        errs.push ...recurse node.declaration

  | \ExportNamedDeclaration =>
    has-decl = node.declaration?
    has-specs = node.specifiers?
    if has-decl
      if not is-declaration node.declaration
        errs.push new InvalidAstError node, "ExportNamedDeclaration `declaration` member must be a declaration node or null"
      if node.source?
        errs.push new InvalidAstError node, "ExportNamedDeclaration with `declaration` must not have `source`"
      errs.push ...recurse node.declaration
    if has-specs
      if not Array.is-array node.specifiers
        errs.push new InvalidAstError node, "ExportNamedDeclaration `specifiers` member must be an array"
      else
        if has-decl and node.specifiers.length > 0
          errs.push new InvalidAstError node, "ExportNamedDeclaration must not have both `declaration` and non-empty `specifiers`"
        is-reexport = node.source?
        for spec in node.specifiers
          if not spec? or spec.type isnt \ExportSpecifier
            errs.push new InvalidAstError (spec ? node), "ExportNamedDeclaration `specifiers` must only contain ExportSpecifier nodes"
          else
            validate-loc spec, errs
            if is-reexport
              validate-module-export-name spec, spec.local, \local, errs
            else
              if not spec.local? or spec.local.type isnt \Identifier
                errs.push new InvalidAstError (spec.local ? spec), "ExportSpecifier `local` member must be an Identifier node"
              if spec.local?
                errs.push ...recurse spec.local
            validate-module-export-name spec, spec.exported, \exported, errs
    else if not has-decl
      errs.push new InvalidAstError node, "ExportNamedDeclaration must have a `declaration` or `specifiers` array"
    if node.source?
      if node.source.type isnt \Literal or typeof node.source.value isnt \string
        errs.push new InvalidAstError node, "ExportNamedDeclaration `source` member must be a string Literal node or null"
      errs.push ...recurse node.source

  | \ExportSpecifier =>
    if not node.local? or node.local.type isnt \Identifier
      errs.push new InvalidAstError (node.local ? node), "ExportSpecifier `local` member must be an Identifier node"
    if node.local?
      errs.push ...recurse node.local
    validate-module-export-name node, node.exported, \exported, errs

  | \ExpressionStatement =>
    if not is-expression node.expression
      errs.push new InvalidAstError node, "ExpressionStatement `expression` member must be an expression node"
    if node.expression?
      errs.push ...recurse node.expression

  | \ForInStatement =>
    left-is-destructuring = node.left? and node.left.type in <[ ObjectPattern ArrayPattern ]>
    if not node.left? or (not is-expression node.left and node.left.type isnt \VariableDeclaration and not left-is-destructuring)
      errs.push new InvalidAstError node, "ForInStatement `left` member must be an expression, pattern, or VariableDeclaration node"
    if not is-expression node.right
      errs.push new InvalidAstError node, "ForInStatement `right` member must be an expression node"
    if not is-statement node.body
      errs.push new InvalidAstError node, "ForInStatement `body` member must be a statement node"
    if node.left?
      left-state = if left-is-destructuring then merge-state state, { in-assign-pattern : true } else state
      errs.push ...validate-node node.left, left-state
    if node.right?
      errs.push ...recurse node.right
    if node.body?
      errs.push ...validate-node node.body, (merge-state state, { in-iter : true })

  | \ForOfStatement =>
    left-is-destructuring = node.left? and node.left.type in <[ ObjectPattern ArrayPattern ]>
    if not node.left? or (not is-expression node.left and node.left.type isnt \VariableDeclaration and not left-is-destructuring)
      errs.push new InvalidAstError node, "ForOfStatement `left` member must be an expression, pattern, or VariableDeclaration node"
    if not is-expression node.right
      errs.push new InvalidAstError node, "ForOfStatement `right` member must be an expression node"
    if not is-statement node.body
      errs.push new InvalidAstError node, "ForOfStatement `body` member must be a statement node"
    if node.await? and typeof node.await isnt \boolean
      errs.push new InvalidAstError node, "ForOfStatement `await` member must be a boolean"
    if node.left?
      left-state = if left-is-destructuring then merge-state state, { in-assign-pattern : true } else state
      errs.push ...validate-node node.left, left-state
    if node.right?
      errs.push ...recurse node.right
    if node.body?
      errs.push ...validate-node node.body, (merge-state state, { in-iter : true })

  | \ForStatement =>
    if node.init? and not is-expression node.init and node.init.type isnt \VariableDeclaration
      errs.push new InvalidAstError node, "ForStatement `init` member must be an expression or VariableDeclaration node or null"
    if node.test? and not is-expression node.test
      errs.push new InvalidAstError node.test, "ForStatement `test` member must be an expression node or null"
    if node.update? and not is-expression node.update
      errs.push new InvalidAstError node, "ForStatement `update` member must be an expression node or null"
    if not is-statement node.body
      errs.push new InvalidAstError node, "ForStatement `body` member must be a statement node"
    if node.init?   then errs.push ...recurse node.init
    if node.test?   then errs.push ...recurse node.test
    if node.update? then errs.push ...recurse node.update
    if node.body?
      errs.push ...validate-node node.body, (merge-state state, { in-iter : true })

  | \FunctionDeclaration =>
    if not node.id?
      if not allow-anonymous-decl
        errs.push new InvalidAstError node, "FunctionDeclaration `id` member must be an Identifier node"
    else if node.id.type isnt \Identifier
      errs.push new InvalidAstError node, "FunctionDeclaration `id` member must be an Identifier node"
    if node.generator? and typeof node.generator isnt \boolean
      errs.push new InvalidAstError node, "FunctionDeclaration `generator` member must be a boolean"
    if node.async? and typeof node.async isnt \boolean
      errs.push new InvalidAstError node, "FunctionDeclaration `async` member must be a boolean"
    param-state = merge-state state,
      in-generator      : Boolean node.generator
      in-async          : Boolean node.async
      in-assign-pattern : false
    validate-function-params node, param-state, errs
    if not node.body? or node.body.type isnt \BlockStatement
      errs.push new InvalidAstError node, "FunctionDeclaration `body` member must be a BlockStatement node"
    if node.id?
      errs.push ...recurse node.id
    if node.body?
      strict = state.strict or (node.body.type is \BlockStatement and has-use-strict node.body.body)
      fn-state = merge-state state,
        in-func           : true
        in-iter           : false
        in-switch         : false
        labels            : []
        strict            : strict
        in-generator      : Boolean node.generator
        in-async          : Boolean node.async
        in-assign-pattern : false
      errs.push ...validate-node node.body, fn-state

  | \FunctionExpression =>
    if node.id? and node.id.type isnt \Identifier
      errs.push new InvalidAstError node, "FunctionExpression `id` member must be an Identifier node or null"
    if node.generator? and typeof node.generator isnt \boolean
      errs.push new InvalidAstError node, "FunctionExpression `generator` member must be a boolean"
    if node.async? and typeof node.async isnt \boolean
      errs.push new InvalidAstError node, "FunctionExpression `async` member must be a boolean"
    param-state = merge-state state,
      in-generator      : Boolean node.generator
      in-async          : Boolean node.async
      in-assign-pattern : false
    validate-function-params node, param-state, errs
    if not node.body? or node.body.type isnt \BlockStatement
      errs.push new InvalidAstError node, "FunctionExpression `body` member must be a BlockStatement node"
    if node.id?
      errs.push ...recurse node.id
    if node.body?
      strict = state.strict or (node.body.type is \BlockStatement and has-use-strict node.body.body)
      fn-state = merge-state state,
        in-func           : true
        in-iter           : false
        in-switch         : false
        labels            : []
        strict            : strict
        in-generator      : Boolean node.generator
        in-async          : Boolean node.async
        in-assign-pattern : false
      errs.push ...validate-node node.body, fn-state

  | \Identifier =>
    if not node.name?
      errs.push new InvalidAstError node, "Identifier `name` member must be non-null"
    else if not is-valid-identifier-name node.name
      errs.push new InvalidAstError node, "Identifier `name` member must be a valid IdentifierName"
    else if is-reserved-identifier node.name, state
      errs.push new InvalidAstError node, "Identifier `name` member must not be a ReservedWord"

  | \IfStatement =>
    if not is-expression node.test
      errs.push new InvalidAstError node, "IfStatement `test` member must be an expression node"
    if not is-statement node.consequent
      errs.push new InvalidAstError node, "IfStatement `consequent` member must be a statement node"
    if node.alternate? and not is-statement node.alternate
      errs.push new InvalidAstError node, "IfStatement `alternate` member must be a statement node or null"
    if node.alternate? and node.consequent? and is-problematic-if-statement node
      errs.push new InvalidAstError node, "IfStatement with null `alternate` must not be the `consequent` of an IfStatement with a non-null `alternate`"
    if node.test?       then errs.push ...recurse node.test
    if node.consequent? then errs.push ...recurse node.consequent
    if node.alternate?  then errs.push ...recurse node.alternate

  | \ImportDeclaration =>
    if not node.source? or node.source.type isnt \Literal or typeof node.source.value isnt \string
      errs.push new InvalidAstError node, "ImportDeclaration `source` member must be a string Literal node"
    if not Array.is-array node.specifiers
      errs.push new InvalidAstError node, "ImportDeclaration `specifiers` member must be an array"
    else
      for spec in node.specifiers
        if not spec? or spec.type not in <[ ImportSpecifier ImportDefaultSpecifier ImportNamespaceSpecifier ]>
          errs.push new InvalidAstError (spec ? node), "ImportDeclaration `specifiers` must only contain ImportSpecifier, ImportDefaultSpecifier, or ImportNamespaceSpecifier nodes"
        if spec?
          errs.push ...recurse spec
    if node.source?
      errs.push ...recurse node.source

  | \ImportDefaultSpecifier =>
    if not node.local? or node.local.type isnt \Identifier
      errs.push new InvalidAstError (node.local ? node), "ImportDefaultSpecifier `local` member must be an Identifier node"
    if node.local?
      errs.push ...recurse node.local

  | \ImportExpression =>
    if not is-expression node.source
      errs.push new InvalidAstError node, "ImportExpression `source` member must be an expression node"
    if node.source?
      errs.push ...recurse node.source

  | \ImportNamespaceSpecifier =>
    if not node.local? or node.local.type isnt \Identifier
      errs.push new InvalidAstError (node.local ? node), "ImportNamespaceSpecifier `local` member must be an Identifier node"
    if node.local?
      errs.push ...recurse node.local

  | \ImportSpecifier =>
    validate-module-export-name node, node.imported, \imported, errs
    if not node.local? or node.local.type isnt \Identifier
      errs.push new InvalidAstError (node.local ? node), "ImportSpecifier `local` member must be an Identifier node"
    if node.local?
      errs.push ...recurse node.local

  | \LabeledStatement =>
    if not node.label?
      errs.push new InvalidAstError node, "LabeledStatement `label` member must be an Identifier node"
    else
      if node.label.type isnt \Identifier
        errs.push new InvalidAstError node, "LabeledStatement `label` member must be an Identifier node"
      else if node.label.name in state.labels
        errs.push new InvalidAstError node, "LabeledStatement must not be nested within a LabeledStatement with the same label"
      errs.push ...recurse node.label
    if not is-statement node.body
      errs.push new InvalidAstError node, "LabeledStatement `body` member must be a statement node"
    if node.body?
      if node.label? and node.label.type is \Identifier
        errs.push ...validate-node node.body, (merge-state state, { labels : state.labels.concat [node.label.name] })
      else
        errs.push ...recurse node.body

  | \Literal =>
    if node.bigint? and typeof node.bigint isnt \string
      errs.push new InvalidAstError node, "Literal `bigint` member must be a string"
    switch get-class node.value
    | \Boolean, \Null, \RegExp, \String => null
    | \Number =>
      if node.value isnt node.value
        errs.push new InvalidAstError node, "numeric Literal nodes must not be NaN"
      else
        if node.value < 0 or (node.value is 0 and 1 / node.value < 0)
          errs.push new InvalidAstError node, "numeric Literal nodes must be non-negative"
        if not is-finite node.value
          errs.push new InvalidAstError node, "numeric Literal nodes must be finite"
    | \BigInt =>
      if node.value < 0
        errs.push new InvalidAstError node, "BigInt Literal nodes must be non-negative"
    | otherwise =>
      errs.push new InvalidAstError node, "Literal nodes must have a boolean, null, regexp, string, number, or bigint as the `value` member"

  | \LogicalExpression =>
    if node.operator not in LOGICAL_OPERATORS
      errs.push new InvalidAstError node, "LogicalExpression `operator` member must be one of #{JSON.stringify LOGICAL_OPERATORS}"
    if not is-expression node.left
      errs.push new InvalidAstError node, "LogicalExpression `left` member must be an expression node"
    if not is-expression node.right
      errs.push new InvalidAstError node, "LogicalExpression `right` member must be an expression node"
    if node.left?  then errs.push ...recurse node.left
    if node.right? then errs.push ...recurse node.right

  | \MemberExpression =>
    obj-is-super = node.object? and node.object.type is \Super
    if not is-expression node.object and not obj-is-super
      errs.push new InvalidAstError node, "MemberExpression `object` member must be an expression or Super node"
    if node.optional? and typeof node.optional isnt \boolean
      errs.push new InvalidAstError node, "MemberExpression `optional` member must be a boolean"
    if node.optional and obj-is-super
      errs.push new InvalidAstError node, "optional MemberExpression `object` must not be Super"
    if node.computed
      if not is-expression node.property
        errs.push new InvalidAstError node, "computed MemberExpression `property` member must be an expression node"
      if node.property?
        errs.push ...recurse node.property
    else if not node.property?
      errs.push new InvalidAstError node, "static MemberExpression `property` member must be an Identifier or PrivateIdentifier node"
    else if node.property.type is \Identifier
      validate-loc node.property, errs
      if not is-valid-identifier-name node.property.name
        errs.push new InvalidAstError node.property, "static MemberExpression `property` member must have a valid IdentifierName `name` member"
    else if node.property.type is \PrivateIdentifier
      validate-private-identifier node.property, errs
    else
      errs.push new InvalidAstError node, "static MemberExpression `property` member must be an Identifier or PrivateIdentifier node"
    if node.object?
      if obj-is-super
        validate-loc node.object, errs
      else
        errs.push ...recurse node.object

  | \MetaProperty =>
    if not node.meta? or node.meta.type isnt \Identifier
      errs.push new InvalidAstError (node.meta ? node), "MetaProperty `meta` member must be an Identifier node"
    else
      validate-loc node.meta, errs
      if not is-valid-identifier-name node.meta.name
        errs.push new InvalidAstError node.meta, "MetaProperty `meta` member must have a valid IdentifierName `name` member"
    if not node.property? or node.property.type isnt \Identifier
      errs.push new InvalidAstError (node.property ? node), "MetaProperty `property` member must be an Identifier node"
    else
      validate-loc node.property, errs
      if not is-valid-identifier-name node.property.name
        errs.push new InvalidAstError node.property, "MetaProperty `property` member must have a valid IdentifierName `name` member"

  | \MethodDefinition =>
    member-state = merge-state state, { strict : true }
    kind = if node.kind is undefined then \method else node.kind
    if kind not in METHOD_DEFINITION_KINDS
      errs.push new InvalidAstError node, "MethodDefinition `kind` member must be one of #{JSON.stringify METHOD_DEFINITION_KINDS}"
    if node.static? and typeof node.static isnt \boolean
      errs.push new InvalidAstError node, "MethodDefinition `static` member must be a boolean"
    if node.computed? and typeof node.computed isnt \boolean
      errs.push new InvalidAstError node, "MethodDefinition `computed` member must be a boolean"
    validate-class-member-key node, member-state, errs
    if not node.value? or node.value.type isnt \FunctionExpression
      errs.push new InvalidAstError node, "MethodDefinition `value` member must be a FunctionExpression node"
    else
      if kind is \get and (not Array.is-array node.value.params or node.value.params.length isnt 0)
        errs.push new InvalidAstError node.value, "MethodDefinition getter `value` must have zero parameters"
      if kind is \set and (not Array.is-array node.value.params or node.value.params.length isnt 1 or node.value.params.0?type is \RestElement)
        errs.push new InvalidAstError node.value, "MethodDefinition setter `value` must have exactly one non-rest parameter"
    if node.value?
      errs.push ...validate-node node.value, member-state

  | \NewExpression =>
    if not is-expression node.callee
      errs.push new InvalidAstError node, "NewExpression `callee` member must be an expression node"
    if not Array.is-array node.arguments
      errs.push new InvalidAstError node, "NewExpression `arguments` member must be an array"
    else
      for arg in node.arguments
        if not arg?
          errs.push new InvalidAstError node, "NewExpression `arguments` member must not contain null values"
        else if arg.type is \SpreadElement
          validate-spread-element arg, state, errs
        else
          if not is-expression arg
            errs.push new InvalidAstError arg, "NewExpression `arguments` member must only contain expression or SpreadElement nodes"
          errs.push ...recurse arg
    if node.callee?
      errs.push ...recurse node.callee

  | \ObjectExpression =>
    if not Array.is-array node.properties
      errs.push new InvalidAstError node, "ObjectExpression `properties` member must be an array"
    else
      for prop in node.properties
        if not prop?
          errs.push new InvalidAstError node, "ObjectExpression `properties` must not contain null values"
        else if prop.type is \SpreadElement
          validate-spread-element prop, state, errs
        else if prop.type isnt \Property
          errs.push new InvalidAstError prop, "ObjectExpression `properties` must only contain Property or SpreadElement nodes"
        else
          validate-loc prop, errs
          kind = if prop.kind is undefined then \init else prop.kind
          if not is-expression prop.value
            errs.push new InvalidAstError prop, "ObjectExpression property `value` member must be an expression node"
          if prop.value?
            errs.push ...recurse prop.value
          switch kind
          | \init => null
          | \get =>
            if prop.value?
              if prop.value.type isnt \FunctionExpression
                errs.push new InvalidAstError prop.value, "ObjectExpression getter property `value` member must be a FunctionExpression node"
              else if not Array.is-array prop.value.params or prop.value.params.length isnt 0
                errs.push new InvalidAstError prop.value, "ObjectExpression getter property `value` member must have zero parameters"
          | \set =>
            if prop.value?
              if prop.value.type isnt \FunctionExpression
                errs.push new InvalidAstError prop.value, "ObjectExpression setter property `value` member must be a FunctionExpression node"
              else if not Array.is-array prop.value.params or prop.value.params.length isnt 1 or prop.value.params.0?type is \RestElement
                errs.push new InvalidAstError prop.value, "ObjectExpression setter property `value` member must have exactly one non-rest parameter"
          | otherwise =>
            errs.push new InvalidAstError prop, "ObjectExpression property `kind` member must be one of #{JSON.stringify OBJECT_PROPERTY_KINDS}"
          if prop.computed? and typeof prop.computed isnt \boolean
            errs.push new InvalidAstError prop, "ObjectExpression property `computed` member must be a boolean"
          if prop.shorthand? and typeof prop.shorthand isnt \boolean
            errs.push new InvalidAstError prop, "ObjectExpression property `shorthand` member must be a boolean"
          if prop.method? and typeof prop.method isnt \boolean
            errs.push new InvalidAstError prop, "ObjectExpression property `method` member must be a boolean"
          if prop.method
            if kind isnt \init
              errs.push new InvalidAstError prop, "ObjectExpression method property `kind` must be \"init\""
            if prop.value? and prop.value.type isnt \FunctionExpression
              errs.push new InvalidAstError prop.value, "ObjectExpression method property `value` must be a FunctionExpression node"
          if prop.shorthand
            if prop.computed
              errs.push new InvalidAstError prop, "ObjectExpression shorthand property must not be computed"
            if kind isnt \init or prop.method
              errs.push new InvalidAstError prop, "ObjectExpression shorthand property must be an init data property"
          if prop.computed
            if not is-expression prop.key
              errs.push new InvalidAstError prop, "computed ObjectExpression property `key` member must be an expression node"
            if prop.key?
              errs.push ...recurse prop.key
          else if not prop.key?
            errs.push new InvalidAstError prop, "ObjectExpression property `key` member must be an Identifier or Literal node"
          else
            switch prop.key.type
            | \Identifier =>
              if prop.shorthand
                errs.push ...recurse prop.key
              else
                validate-loc prop.key, errs
                if not is-valid-identifier-name prop.key.name
                  errs.push new InvalidAstError prop.key, "ObjectExpression property `key` members of type Identifier must be an IdentifierName"
            | \Literal =>
              if prop.shorthand
                errs.push new InvalidAstError prop.key, "ObjectExpression shorthand property `key` must be an Identifier node"
              else if not is-property-literal-key prop.key
                errs.push new InvalidAstError prop.key, "ObjectExpression property `key` members of type Literal must have a number, string, or bigint `value` member"
              else
                errs.push ...recurse prop.key
            | otherwise =>
              errs.push new InvalidAstError prop.key, "ObjectExpression property `key` member must be an Identifier or Literal node"

  | \ObjectPattern =>
    if not Array.is-array node.properties
      errs.push new InvalidAstError node, "ObjectPattern `properties` member must be an array"
    else
      expr-state = merge-state state, { in-assign-pattern : false }
      for prop, i in node.properties
        if not prop?
          errs.push new InvalidAstError node, "ObjectPattern `properties` must not contain null values"
        else if prop.type is \RestElement
          if i isnt node.properties.length - 1
            errs.push new InvalidAstError prop, "RestElement must be the last property of ObjectPattern"
          validate-rest-element prop, state, errs
        else if prop.type isnt \Property
          errs.push new InvalidAstError prop, "ObjectPattern `properties` must only contain Property or RestElement nodes"
        else
          validate-loc prop, errs
          if prop.kind? and prop.kind isnt \init
            errs.push new InvalidAstError prop, "ObjectPattern property `kind` member must be \"init\""
          if prop.method
            errs.push new InvalidAstError prop, "ObjectPattern property `method` must not be true"
          if prop.shorthand and prop.computed
            errs.push new InvalidAstError prop, "ObjectPattern shorthand property must not be computed"
          if prop.computed
            if not is-expression prop.key
              errs.push new InvalidAstError prop, "computed ObjectPattern property `key` member must be an expression node"
            if prop.key?
              errs.push ...validate-node prop.key, expr-state
          else if not prop.key?
            errs.push new InvalidAstError prop, "ObjectPattern property `key` member must be an Identifier or Literal node"
          else
            switch prop.key.type
            | \Identifier =>
              if prop.shorthand
                errs.push ...validate-node prop.key, expr-state
              else
                validate-loc prop.key, errs
                if not is-valid-identifier-name prop.key.name
                  errs.push new InvalidAstError prop.key, "ObjectPattern property `key` members of type Identifier must be an IdentifierName"
            | \Literal =>
              if prop.shorthand
                errs.push new InvalidAstError prop.key, "ObjectPattern shorthand property `key` must be an Identifier node"
              else if not is-property-literal-key prop.key
                errs.push new InvalidAstError prop.key, "ObjectPattern property `key` members of type Literal must have a number, string, or bigint `value` member"
              else
                errs.push ...validate-node prop.key, expr-state
            | otherwise =>
              errs.push new InvalidAstError prop.key, "ObjectPattern property `key` member must be an Identifier or Literal node"
          if not is-pattern-element prop.value, state
            errs.push new InvalidAstError (prop.value ? prop), "ObjectPattern property `value` member must be a pattern node"
          if prop.value?
            errs.push ...recurse prop.value

  | \Program =>
    if node.source-type? and node.source-type not in <[ script module ]>
      errs.push new InvalidAstError node, "Program `sourceType` member must be \"script\" or \"module\""
    if not Array.is-array node.body
      errs.push new InvalidAstError node, "Program `body` member must be an array"
    else
      strict = state.strict or node.source-type is \module or has-use-strict node.body
      prog-state = if strict and not state.strict then merge-state state, { strict : true } else state
      for item in node.body
        if not is-statement item and not is-module-declaration item
          errs.push new InvalidAstError (item ? node), "Program `body` member must only contain statement, declaration, or module declaration nodes"
        if item?
          errs.push ...validate-node item, prog-state

  | \PropertyDefinition =>
    member-state = merge-state state, { strict : true }
    init-state = merge-state state,
      strict            : true
      in-func           : false
      in-iter           : false
      in-switch         : false
      labels            : []
      in-generator      : false
      in-async          : false
      in-assign-pattern : false
    if node.static? and typeof node.static isnt \boolean
      errs.push new InvalidAstError node, "PropertyDefinition `static` member must be a boolean"
    if node.computed? and typeof node.computed isnt \boolean
      errs.push new InvalidAstError node, "PropertyDefinition `computed` member must be a boolean"
    validate-class-member-key node, member-state, errs
    if node.value?
      if not is-expression node.value
        errs.push new InvalidAstError node, "PropertyDefinition `value` member must be an expression node or null"
      errs.push ...validate-node node.value, init-state

  | \ReturnStatement =>
    if not state.in-func
      errs.push new InvalidAstError node, "ReturnStatement must be nested within a function"
    if node.argument?
      if not is-expression node.argument
        errs.push new InvalidAstError node, "ReturnStatement `argument` member must be an expression node or null"
      errs.push ...recurse node.argument

  | \SequenceExpression =>
    if not Array.is-array node.expressions
      errs.push new InvalidAstError node, "SequenceExpression `expressions` member must be an array"
    else
      if node.expressions.length < 2
        errs.push new InvalidAstError node, "SequenceExpression `expressions` member length must be >= 2"
      for expr in node.expressions
        if not is-expression expr
          errs.push new InvalidAstError (expr ? node), "SequenceExpression `expressions` member must only contain expression nodes"
        if expr?
          errs.push ...recurse expr

  | \StaticBlock =>
    static-state = merge-state state,
      strict            : true
      in-func           : false
      in-iter           : false
      in-switch         : false
      labels            : []
      in-generator      : false
      in-async          : false
      in-assign-pattern : false
    if not Array.is-array node.body
      errs.push new InvalidAstError node, "StaticBlock `body` member must be an array"
    else
      for stmt in node.body
        if not is-statement stmt
          errs.push new InvalidAstError (stmt ? node), "StaticBlock `body` member must only contain statement nodes"
        if stmt?
          errs.push ...validate-node stmt, static-state

  | \SwitchCase =>
    if node.test?
      if not is-expression node.test
        errs.push new InvalidAstError node, "SwitchCase `test` member must be an expression node or null"
      errs.push ...recurse node.test
    if not Array.is-array node.consequent
      errs.push new InvalidAstError node, "SwitchCase `consequent` member must be an array"
    else
      case-state = merge-state state, { in-switch : true }
      for stmt in node.consequent
        if not is-statement stmt
          errs.push new InvalidAstError (stmt ? node), "SwitchCase `consequent` member must only contain statement nodes"
        if stmt?
          errs.push ...validate-node stmt, case-state

  | \SwitchStatement =>
    if not is-expression node.discriminant
      errs.push new InvalidAstError node, "SwitchStatement `discriminant` member must be an expression node"
    if not Array.is-array node.cases
      errs.push new InvalidAstError node, "SwitchStatement `cases` member must be an array"
    else
      default-count = 0
      for switch-case in node.cases
        if not switch-case? or switch-case.type isnt \SwitchCase
          errs.push new InvalidAstError (switch-case ? node), "SwitchStatement `cases` member must only contain SwitchCase nodes"
        else
          default-count += 1 unless switch-case.test?
        if switch-case?
          errs.push ...recurse switch-case
      if default-count > 1
        errs.push new InvalidAstError node, "SwitchStatement `cases` member must contain no more than one SwitchCase with a null `test` member"
    if node.discriminant?
      errs.push ...recurse node.discriminant

  | \TaggedTemplateExpression =>
    if not is-expression node.tag
      errs.push new InvalidAstError node, "TaggedTemplateExpression `tag` member must be an expression node"
    if not node.quasi? or node.quasi.type isnt \TemplateLiteral
      errs.push new InvalidAstError node, "TaggedTemplateExpression `quasi` member must be a TemplateLiteral node"
    if node.tag?   then errs.push ...recurse node.tag
    if node.quasi? then errs.push ...recurse node.quasi

  | \TemplateElement =>
    if not node.value? or typeof node.value isnt \object
      errs.push new InvalidAstError node, "TemplateElement `value` member must be an object"
    else
      if typeof node.value.raw isnt \string
        errs.push new InvalidAstError node, "TemplateElement `value.raw` member must be a string"
      if node.value.cooked? and typeof node.value.cooked isnt \string
        errs.push new InvalidAstError node, "TemplateElement `value.cooked` member must be a string or null"
    if node.tail? and typeof node.tail isnt \boolean
      errs.push new InvalidAstError node, "TemplateElement `tail` member must be a boolean"

  | \TemplateLiteral =>
    has-quasis = Array.is-array node.quasis
    has-exprs  = Array.is-array node.expressions
    if not has-quasis
      errs.push new InvalidAstError node, "TemplateLiteral `quasis` member must be an array"
    else
      if node.quasis.length < 1
        errs.push new InvalidAstError node, "TemplateLiteral `quasis` member must be non-empty"
      for quasi in node.quasis
        if not quasi? or quasi.type isnt \TemplateElement
          errs.push new InvalidAstError (quasi ? node), "TemplateLiteral `quasis` member must only contain TemplateElement nodes"
        if quasi?
          errs.push ...recurse quasi
    if not has-exprs
      errs.push new InvalidAstError node, "TemplateLiteral `expressions` member must be an array"
    else
      for expr in node.expressions
        if not is-expression expr
          errs.push new InvalidAstError (expr ? node), "TemplateLiteral `expressions` member must only contain expression nodes"
        if expr?
          errs.push ...recurse expr
    if has-quasis and has-exprs and node.quasis.length isnt node.expressions.length + 1
      errs.push new InvalidAstError node, "TemplateLiteral `quasis` length must be `expressions.length + 1`"

  | \ThisExpression => null

  | \ThrowStatement =>
    if not is-expression node.argument
      errs.push new InvalidAstError node, "ThrowStatement `argument` member must be an expression node"
    if node.argument?
      errs.push ...recurse node.argument

  | \TryStatement =>
    handlers =
      if node.handlers?
        if Array.is-array node.handlers
          node.handlers
        else
          errs.push new InvalidAstError node, "TryStatement `handlers` member must be an array"
          []
      else if node.handler?
        [ node.handler ]
      else
        []
    if not node.block? or node.block.type isnt \BlockStatement
      errs.push new InvalidAstError (node.block ? node), "TryStatement `block` member must be a BlockStatement node"
    if node.finalizer? and node.finalizer.type isnt \BlockStatement
      errs.push new InvalidAstError node.finalizer, "TryStatement `finalizer` member must be a BlockStatement node"
    for handler in handlers
      if not handler? or handler.type isnt \CatchClause
        errs.push new InvalidAstError (handler ? node), "TryStatement `handler` member must be a CatchClause node"
      if handler?
        errs.push ...recurse handler
    if node.block?     then errs.push ...recurse node.block
    if node.finalizer? then errs.push ...recurse node.finalizer
    if handlers.length < 1 and not node.finalizer?
      errs.push new InvalidAstError node, "TryStatement must have a non-null `handler` member or a non-null `finalizer` member"

  | \UnaryExpression =>
    if node.operator not in UNARY_OPERATORS
      errs.push new InvalidAstError node, "UnaryExpression `operator` member must be one of #{JSON.stringify UNARY_OPERATORS}"
    if node.prefix? and typeof node.prefix isnt \boolean
      errs.push new InvalidAstError node, "UnaryExpression `prefix` member must be a boolean"
    if not is-expression node.argument
      errs.push new InvalidAstError node, "UnaryExpression `argument` member must be an expression node"
    if node.argument?
      errs.push ...recurse node.argument
      if state.strict and node.operator is \delete and node.argument.type is \Identifier
        errs.push new InvalidAstError node, "`delete` with unqualified identifier not allowed in strict mode"

  | \UpdateExpression =>
    if node.operator not in UPDATE_OPERATORS
      errs.push new InvalidAstError node, "UpdateExpression `operator` member must be one of #{JSON.stringify UPDATE_OPERATORS}"
    if node.prefix? and typeof node.prefix isnt \boolean
      errs.push new InvalidAstError node, "UpdateExpression `prefix` member must be a boolean"
    if not is-expression node.argument
      errs.push new InvalidAstError node, "UpdateExpression `argument` member must be an expression node"
    if node.argument?
      errs.push ...recurse node.argument

  | \VariableDeclaration =>
    if not Array.is-array node.declarations
      errs.push new InvalidAstError node, "VariableDeclaration `declarations` member must be an array"
    else
      if node.declarations.length < 1
        errs.push new InvalidAstError node, "VariableDeclaration `declarations` member must be non-empty"
      if node.kind not in VARIABLE_DECLARATION_KINDS
        errs.push new InvalidAstError node, "VariableDeclaration `kind` member must be one of #{JSON.stringify VARIABLE_DECLARATION_KINDS}"
      for decl in node.declarations
        if not decl? or decl.type isnt \VariableDeclarator
          errs.push new InvalidAstError (decl ? node), "VariableDeclaration `declarations` member must contain only VariableDeclarator nodes"
        if decl?
          errs.push ...recurse decl

  | \VariableDeclarator =>
    id-state = merge-state state, { in-assign-pattern : false }
    if not is-non-rest-binding-target node.id, id-state
      errs.push new InvalidAstError (node.id ? node), "VariableDeclarator `id` member must be an Identifier or pattern node"
    if node.init?
      if not is-expression node.init
        errs.push new InvalidAstError node.init, "VariableDeclarator `init` member must be an expression node or null"
      errs.push ...recurse node.init
    if node.id?
      errs.push ...validate-node node.id, id-state

  | \WhileStatement =>
    if not is-expression node.test
      errs.push new InvalidAstError node, "WhileStatement `test` member must be an expression node"
    if not is-statement node.body
      errs.push new InvalidAstError node, "WhileStatement `body` member must be a statement node"
    if node.test? then errs.push ...recurse node.test
    if node.body?
      errs.push ...validate-node node.body, (merge-state state, { in-iter : true })

  | \WithStatement =>
    if state.strict
      errs.push new InvalidAstError node, "WithStatement not allowed in strict mode"
    if not is-expression node.object
      errs.push new InvalidAstError node, "WithStatement `object` member must be an expression node"
    if not is-statement node.body
      errs.push new InvalidAstError node, "WithStatement `body` member must be a statement node"
    if node.object? then errs.push ...recurse node.object
    if node.body?   then errs.push ...recurse node.body

  | \YieldExpression =>
    if node.delegate? and typeof node.delegate isnt \boolean
      errs.push new InvalidAstError node, "YieldExpression `delegate` member must be a boolean"
    if node.delegate and not node.argument?
      errs.push new InvalidAstError node, "delegating YieldExpression must have a non-null `argument` member"
    if node.argument?
      if not is-expression node.argument
        errs.push new InvalidAstError node, "YieldExpression `argument` member must be an expression node or null"
      errs.push ...recurse node.argument

  # Context-restricted nodes reached outside their valid container slots:
  | \Super =>
    errs.push new InvalidAstError node, "Super is only allowed as CallExpression callee or MemberExpression object"

  | \SpreadElement =>
    errs.push new InvalidAstError node, "SpreadElement is only allowed in ArrayExpression, CallExpression, NewExpression, or ObjectExpression"
    if node.argument?
      errs.push ...recurse node.argument

  | \RestElement =>
    errs.push new InvalidAstError node, "RestElement is only allowed as the last element of ArrayPattern, ObjectPattern, or function params"
    if node.argument?
      errs.push ...recurse node.argument

  | \PrivateIdentifier =>
    errs.push new InvalidAstError node, "PrivateIdentifier is only allowed as a non-computed class or member key or left operand of `in`"

  | \Property =>
    errs.push new InvalidAstError node, "Property is only allowed inside ObjectExpression or ObjectPattern"

  | otherwise =>
    if not node.type?
      errs.push new InvalidAstError node, "all AST nodes must have a `type` member"
    else if typeof node.type is \string
      errs.push new InvalidAstError node, "unrecognised node type: #{JSON.stringify node.type}"
    else
      errs.push new InvalidAstError node, "AST node `type` must be a string"

  errs

START_STATE =
  labels            : []
  in-func           : false
  in-iter           : false
  in-switch         : false
  strict            : false
  in-generator      : false
  in-async          : false
  in-assign-pattern : false

errors = (node) ->
  errs = []
  if not node? or typeof node isnt \object
    errs.push new InvalidAstError node, "given AST node should be a non-null object"
  else
    if node.type isnt \Program
      errs.push new InvalidAstError node, "given AST node should be of type Program"
    errs.push ...validate-node node, START_STATE
  errs

module.exports =
  InvalidAstError       : InvalidAstError
  errors                : errors
  is-expression         : is-expression
  is-statement          : is-statement
  is-declaration        : is-declaration
  is-module-declaration : is-module-declaration
  is-pattern            : is-pattern

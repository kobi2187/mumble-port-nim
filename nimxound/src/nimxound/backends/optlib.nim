## Binding a system library that may be absent.
##
## Nim's `dynlib` pragma loads at program start and ends the program when the
## library is missing, so merely importing a backend would make its library
## mandatory. `optionalLib` binds on first use instead and reports the failure.

import std/[dynlib, macros]
import ../types

macro optionalLib*(soname: static string, body: untyped): untyped =
  ## Turns each `proc name(...)` declaration in `body` into a proc variable and
  ## defines `libStatus(): ErrorCode`, which loads everything on its first call:
  ## `ecOk`, `ecLibrary` (not found) or `ecSymbol` (function missing).
  ## The variables are nil until `libStatus` has returned `ecOk`. The library is
  ## never unloaded, because its threads and handles may outlive a backend.
  result = newStmtList()
  let handle = genSym(nskLet, "handle")
  let load = newStmtList()
  for p in body:
    p.expectKind nnkProcDef
    let name = p.name
    let symbol = newLit($name)
    let ty = newTree(nnkProcTy, p.params,
      newTree(nnkPragma, ident"cdecl", ident"gcsafe",
              newTree(nnkExprColonExpr, ident"raises", newTree(nnkBracket))))
    result.add quote do:
      var `name`: `ty`
    load.add quote do:
      `name` = cast[typeof(`name`)](symAddr(`handle`, `symbol`))
      if `name`.isNil: return ecSymbol
  let libStatus = ident"libStatus"
  result.add quote do:
    proc bindLibrary(): ErrorCode =
      let `handle` = loadLib(`soname`)
      if `handle`.isNil: return ecLibrary
      `load`
      ecOk

    var isBound: bool
    var bindResult: ErrorCode

    proc `libStatus`(): ErrorCode =
      if not isBound:
        bindResult = bindLibrary()
        isBound = true
      bindResult

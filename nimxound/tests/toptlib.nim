## A missing library or function must be an error code, never a program abort.
when not defined(linux):
  echo "SKIP: loads glibc"
else:
  import std/assertions
  import nimxound/types
  import nimxound/backends/optlib

  block present:
    optionalLib "libc.so.6":
      proc abs(x: cint): cint
      proc strlen(s: cstring): csize_t
    doAssert abs.isNil # nothing is loaded before the first call
    doAssert libStatus() == ecOk
    doAssert libStatus() == ecOk
    doAssert abs(-7) == 7
    doAssert strlen("four") == 4

  block missing_library:
    optionalLib "libnimxound_does_not_exist.so.9":
      proc abs(x: cint): cint
    doAssert libStatus() == ecLibrary
    doAssert libStatus() == ecLibrary
    doAssert abs.isNil

  block missing_function:
    optionalLib "libc.so.6":
      proc abs(x: cint): cint
      proc nimxound_no_such_function()
    doAssert libStatus() == ecSymbol

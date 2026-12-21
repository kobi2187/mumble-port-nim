## Test helper: throwaway certificates from the `openssl` command, so that no
## private key lives in the repository.
import std/[exitprocs, os, osproc, strutils, tempfiles]
export strutils

let dir* = createTempDir("nimmumble", "certs")

proc cleanup() {.noconv.} = removeDir(dir)
addExitProc(cleanup)

proc sh*(cmd: string): string =
  let (output, code) = execCmdEx(cmd, workingDir = dir)
  doAssert code == 0, cmd & "\n" & output
  output

proc requireOpenssl*() =
  if findExe("openssl").len == 0:
    echo "SKIP: openssl command unavailable"
    quit 0

proc selfSigned*(name: string, subject = "/CN=" & name, extra = "") =
  ## Writes name.key and name.crt.
  discard sh("openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes" &
    " -keyout " & name & ".key -out " & name & ".crt -days 30 -utf8 -subj " &
    quoteShell(subject) & " " & extra & " 2>&1")

proc signedBy*(name, ca, san: string) =
  ## name.key/name.crt issued by `ca`.
  writeFile(dir / name & ".ext", "subjectAltName=" & san)
  discard sh("openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout " &
    name & ".key -out " & name & ".csr -subj /CN=" & name & " 2>&1")
  discard sh("openssl x509 -req -in " & name & ".csr -CA " & ca & ".crt -CAkey " & ca &
    ".key -CAcreateserial -days 30 -extfile " & name & ".ext -out " & name & ".crt 2>&1")

proc load*(file: string): string = readFile(dir / file)

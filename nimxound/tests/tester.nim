import std/os

proc fatal(msg: string) = quit "FAILURE " & msg

proc exec(cmd: string) =
  echo "Running: ", cmd
  if execShellCmd(cmd) != 0: fatal cmd

let testDir = currentSourcePath().parentDir
var buildFlags = ""
when defined(danger):
  buildFlags.add " -d:danger"
elif defined(release):
  buildFlags.add " -d:release"
for f in walkFiles(testDir / "t*.nim"):
  let name = f.extractFilename
  if name == "tester.nim": discard
  else: exec "nim c" & buildFlags & " -r " & quoteShell(f)

echo "All test files completed."

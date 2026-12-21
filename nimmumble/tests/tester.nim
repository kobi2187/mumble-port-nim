## Compiles and runs every `t*.nim` here, several at a time.
import std/[os, osproc, strutils]

let testDir = currentSourcePath().parentDir
let flags =
  when defined(danger): " -d:danger"
  elif defined(release): " -d:release"
  else: ""

var commands: seq[string]
for f in walkFiles(testDir / "t*.nim"):
  if f.extractFilename != "tester.nim":
    commands.add "nim c -r --hints:off --warnings:off" & flags & " " & quoteShell(f)

var failed: seq[string]
discard execProcesses(commands, {poStdErrToStdOut, poUsePath, poEvalCommand},
  n = max(1, countProcessors() - 1),
  afterRunEvent = proc (i: int, p: Process) =
    if p.peekExitCode != 0: failed.add commands[i])
if failed.len > 0: quit "FAILURE\n" & failed.join("\n")
echo commands.len, " test files passed."

# glob — glob matching + traversal for Nimony

![CI](https://github.com/NimCrates/glob/actions/workflows/ci.yml/badge.svg)

A **Nimony** port of the Rust [`glob`](https://crates.io/crates/glob) crate. Built for **Nimony 6.0.0**
(commit `a02d1c5c4`, 2026-12-29). See [status.md](status.md) for what is ported and how it differs.

## Installation

```sh
nimble install https://github.com/NimCrates/glob
# or, inside an Atlas workspace
atlas use https://github.com/NimCrates/glob
```

Then add the package to Nimony's search path: `nimony c -p:"$(nimble path glob)" app.nim`
(repeat `-p:` for each dependency).

## Dependencies

None.

## Development

```sh
nimble typecheck   # nimony check
nimble test        # test suite
nimble doctest     # run the examples below
nimble docs        # HTML docs in docs/
```

A port of the Rust `glob` crate (rust-lang/glob 0.3.1): Unix shell style
pattern matching against paths, plus a filesystem walker. Implemented
entirely in the library (no libc `fnmatch`), exactly like the crate, so
the semantics are platform-independent.

Pattern syntax: `?` matches one char, `*` any sequence within a
component, `**` arbitrary components (must be a whole path component),
`[abc]`/`[!abc]`/`[a-z]` char classes, `[?]`-style bracket escaping.
Braces `{a,b}` are NOT part of this crate's syntax and match literally.

## Import

Each example imports what it needs — typically
`import std/[syncio, assertions]` for `echo`/`assert` plus `import glob`.
Every ```nim block in this file is a complete, runnable program;
`nimble doctest` compiles and runs them all.

## API

| Symbol | Kind | Description |
|---|---|---|
| `globMatch*(pattern, path: string): bool` | proc | One-shot: complete path vs pattern (crate's `Pattern::matches`); invalid patterns match nothing |
| `globCompile*(pattern: string; p: out GlobPattern; errPos: out int): bool` | proc | Compile once (crate's `Pattern::new`); false = invalid, `errPos` = crate's `PatternError.pos` |
| `globMatches*(p: GlobPattern; s: string): bool` | func | Compiled pattern vs string, default options |
| `globMatchesWith*(p: GlobPattern; s: string; options: MatchOptions): bool` | func | Compiled pattern vs string, custom options (crate's `matches_with`) |
| `globEscape*(s: string): string` | func | Wrap `? * [ ]` in brackets so the result matches exactly `s` (crate's `Pattern::escape`) |
| `globWalk*(pattern: string; results: out seq[string]): bool` | proc | Collect all matching paths, default options (crate's `glob`); false = invalid pattern |
| `globWalkWith*(pattern: string; options: MatchOptions; results: out seq[string]): bool` | proc | Same with custom options (crate's `glob_with`); a trailing `/` requires directories |
| `GlobPattern` | object | Compiled pattern (`original`, `tokens`, `isRecursive`, `hasMetachars`) |
| `MatchOptions` | object | `caseSensitive`, `requireLiteralSeparator`, `requireLiteralLeadingDot` |
| `initMatchOptions*(): MatchOptions` | func | Crate's `MatchOptions::new()` defaults (case sensitive, rest off) |
| `emptyPattern*(): GlobPattern` | func | Zero-token pattern, used to initialize compile targets |
| `CharSpecifier`, `PatternToken`, `TokenKind` | object/enum | `GlobPattern.tokens`' element types (char / range / `?` / `*` / `**` / `[...]` / `[!...]`) |

## Example 1 — one-shot matching

```nim
import std/[syncio, assertions]
import glob

assert globMatch("c?t", "cat")
assert globMatch("k[!e]tteh", "kitteh")
assert globMatch("d*g", "doog")
assert not globMatch("d*g", "doggo")
assert globMatch("a[0-9]b", "a5b")
assert not globMatch("a[0-9]b", "a_b")

# `*` crosses `/` by default (only `**` is component-aware)
assert globMatch("*hello.txt", "some/path/to/hello.txt")

# `**` matches zero or more whole components
assert globMatch("some/**/needle.txt", "some/needle.txt")
assert globMatch("some/**/needle.txt", "some/one/two/needle.txt")

# escaping: match a literal `?` via brackets
let q = "what?"
assert globEscape(q) == "what[?]"
assert globMatch(globEscape(q), q)

echo "matching example OK"
```

## Example 2 — compiled patterns and options

```nim
import std/[syncio, assertions]
import glob

var pat = emptyPattern()
var errPos = -1
assert globCompile("*hello.txt", pat, errPos)
assert globMatches(pat, "hello.txt")

# invalid patterns report the crate's exact error positions; a failed
# compile also resets `pat` (the crate's Err carries no pattern)
assert not globCompile("a/**b", pat, errPos) # `**` must be a whole component
assert errPos == 4
assert not globCompile("abc[def", pat, errPos) # unclosed bracket
assert errPos == 3

# case-insensitive matching (ASCII, like the crate)
assert globCompile("*hello.txt", pat, errPos) # recompile after the failures
assert not globMatches(pat, "hello.TXT")
var ci = initMatchOptions()
ci.caseSensitive = false
assert globMatchesWith(pat, "hello.TXT", ci)
echo "compile example OK"
```

## Example 3 — filesystem traversal

```nim
import std/[syncio, assertions, dirs, paths, files]
import glob

# a tiny fixture under /tmp (re-runnable: creation is idempotent)
let root = "/tmp/glob-docs"
discard tryCreateFinalDir(path(root))
discard tryCreateFinalDir(path(root & "/src"))
for name in ["main.nim", "util.nim", "src/lib.nim"]:
  var f: File
  if open(f, root & "/" & name, fmWrite):
    write(f, "x")
    close(f)

var results: seq[string] = newSeq[string]()
assert globWalk(root & "/*.nim", results)
assert results == @[root & "/main.nim", root & "/util.nim"]

# `**` recurses into subdirectories; paths come back sorted,
# depth-first with alphabetical siblings (the crate's order)
var allResults: seq[string] = newSeq[string]()
assert globWalk(root & "/**/*.nim", allResults)
assert allResults == @[root & "/main.nim", root & "/src/lib.nim",
  root & "/util.nim"]

# a trailing `/` requires directories, like the crate
var dirsOnly: seq[string] = newSeq[string]()
assert globWalk(root & "/*/", dirsOnly)
assert dirsOnly == @[root & "/src"]

echo "traversal example OK"
```

## Notes

- `globWalk` accepts absolute or relative patterns; relative patterns walk
  from the current working directory. Unreadable directories are skipped
  silently (the crate surfaces `GlobError`s; this port has no error channel).
- Matching is byte-oriented rather than Unicode codepoint-oriented; this
  only differs from the crate for non-ASCII patterns, which the crate itself
  does not exercise beyond ASCII case folding.
- See [status.md](status.md) for the full deviation list.

## Credits and license

Ported from [`glob`](https://crates.io/crates/glob); credit for the design belongs to its authors. The Nim port is by Ghazali.
License: `MIT OR Apache-2.0`. See [LICENSE](LICENSE).

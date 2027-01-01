# glob

> Compiler: Nimony 6.0.0 (commit `a02d1c5c4`, 2026-12-29). Usage and API: [README.md](README.md).

Port of the Rust `glob` crate (rust-lang/glob 0.3.1) to Nimony: Unix shell
style pattern matching plus a filesystem walker, implemented in pure library
code (no libc fnmatch), matching the crate's exact semantics.

Ported: `globMatch` (one-shot `Pattern::matches`), `globCompile`
(`Pattern::new` with the crate's exact `PatternError` positions),
`globMatches`/`globMatchesWith` (`matches`/`matches_with` over
`MatchOptions`), `globEscape` (`Pattern::escape`), and the full traversal:
`globWalk`/`globWalkWith` (the crate's `glob`/`glob_with` — `**`
recursion with zero-or-more-component semantics, trailing-`/` requires
directories, `.`/`..` matched only by components with a leading literal
dot, entries yielded depth-first with alphabetical siblings).

Tests are the crate's own vectors: the complete `mod test` suite from
src/lib.rs (wildcards, recursive wildcards, ranges, escapes, case
insensitivity, require-literal-separator/dot, exact error positions) and a
representative subset of tests/glob-std.rs run over a /tmp fixture tree
(recursive patterns, char classes, bracket-escaped special filenames,
trailing-slash vectors, `./` scope stripping, `*/..` and `aaa/../bbb`
dot traversal).

Deviations: matching is byte-oriented rather than Unicode-codepoint
oriented (identical for ASCII); `{a,b}` alternation is not part of the
crate's syntax (it matches literally) and is likewise not supported;
`globWalk` skips unreadable directories silently instead of yielding
`GlobError`s; the symlink vectors of tests/glob-std.rs are not ported
(creating symlinks needs a raising std call), though symlinked directories
are still followed via std/dirs' `DirWalker` classification at runtime;
Windows path separator equivalence is not implemented (POSIX only).

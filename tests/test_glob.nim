## Tests for glob, ported from the glob crate's own test suite: the
## `mod test` vectors in src/lib.rs (exact) plus a representative subset of
## tests/glob-std.rs run over a fixture tree built under /tmp (symlink
## vectors are not portable to this harness; see status.md).
import std/[syncio, assertions, dirs, paths, files, oserrors]
import glob

proc checkCompileError(pattern: string; wantPos: int) =
  var p = emptyPattern()
  var errPos = -1
  assert not globCompile(pattern, p, errPos), "pattern should be invalid: " & pattern
  assert errPos == wantPos, "error position for " & pattern & ": got " &
    $errPos & " want " & $wantPos

proc matchWith(pattern: string; s: string; options: MatchOptions): bool =
  var pat = emptyPattern()
  var errPos = 0
  assert globCompile(pattern, pat, errPos), "invalid pattern: " & pattern
  globMatchesWith(pat, s, options)

proc main =
  # ---- test_pattern_from_str ----------------------------------------------
  block:
    var p = emptyPattern()
    var errPos = 0
    assert globCompile("a*b", p, errPos)
    assert globMatches(p, "a_b")

  # ---- test_wildcard_errors (exact positions) -------------------------------
  checkCompileError("a/**b", 4)
  checkCompileError("a/bc**", 3)
  checkCompileError("a/*****", 4)
  checkCompileError("a/b**c**d", 2)
  checkCompileError("a**b", 0)

  # ---- test_unclosed_bracket_errors -----------------------------------------
  checkCompileError("abc[def", 3)
  checkCompileError("abc[!def", 3)
  checkCompileError("abc[", 3)
  checkCompileError("abc[!", 3)
  checkCompileError("abc[d", 3)
  checkCompileError("abc[!d", 3)
  checkCompileError("abc[]", 3)
  checkCompileError("abc[!]", 3)

  # ---- test_wildcards -------------------------------------------------------
  block:
    assert globMatch("a*b", "a_b")
    assert globMatch("a*b*c", "abc")
    assert not globMatch("a*b*c", "abcd")
    assert globMatch("a*b*c", "a_b_c")
    assert globMatch("a*b*c", "a___b___c")
    assert globMatch("abc*abc*abc", "abcabcabcabcabcabcabc")
    assert not globMatch("abc*abc*abc", "abcabcabcabcabcabcabca")
    assert globMatch("a*a*a*a*a*a*a*a*a", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
    assert globMatch("a*b[xyz]c*d", "abxcdbxcddd")

  # ---- test_recursive_wildcards ---------------------------------------------
  block:
    var pat = emptyPattern()
    var errPos = 0
    discard globCompile("some/**/needle.txt", pat, errPos)
    assert globMatches(pat, "some/needle.txt")
    assert globMatches(pat, "some/one/needle.txt")
    assert globMatches(pat, "some/one/two/needle.txt")
    assert globMatches(pat, "some/other/needle.txt")
    assert not globMatches(pat, "some/other/notthis.txt")

    # a single ** should be valid and accept anything
    discard globCompile("**", pat, errPos)
    assert pat.isRecursive
    assert globMatches(pat, "abcde")
    assert globMatches(pat, "")
    assert globMatches(pat, ".asdf")
    assert globMatches(pat, "/x/.asdf")

    # collapse consecutive wildcards
    discard globCompile("some/**/**/needle.txt", pat, errPos)
    assert globMatches(pat, "some/needle.txt")
    assert globMatches(pat, "some/one/needle.txt")
    assert globMatches(pat, "some/one/two/needle.txt")
    assert globMatches(pat, "some/other/needle.txt")
    assert not globMatches(pat, "some/other/notthis.txt")

    # ** can begin the pattern
    discard globCompile("**/test", pat, errPos)
    assert globMatches(pat, "one/two/test")
    assert globMatches(pat, "one/test")
    assert globMatches(pat, "test")

    # /** can begin the pattern
    discard globCompile("/**/test", pat, errPos)
    assert globMatches(pat, "/one/two/test")
    assert globMatches(pat, "/one/test")
    assert globMatches(pat, "/test")
    assert not globMatches(pat, "/one/notthis")
    assert not globMatches(pat, "/notthis")

    # only start sub-patterns at the start of path segments
    discard globCompile("**/.*", pat, errPos)
    assert globMatches(pat, ".abc")
    assert globMatches(pat, "abc/.abc")
    assert not globMatches(pat, "ab.c")
    assert not globMatches(pat, "abc/ab.c")

  # ---- test_range_pattern ---------------------------------------------------
  block:
    assert globMatch("a[0-9]b", "a0b")
    assert globMatch("a[0-9]b", "a5b")
    assert not globMatch("a[0-9]b", "a_b")
    assert not globMatch("a[!0-9]b", "a5b")
    assert globMatch("a[!0-9]b", "a_b")

    let caseInsensitive = MatchOptions(caseSensitive: false,
      requireLiteralSeparator: false, requireLiteralLeadingDot: false)
    let pats = ["[a-z123]", "[1a-z23]", "[123a-z]"]
    for j in 0 ..< pats.len:
      assert globMatch(pats[j], "a")
      assert globMatch(pats[j], "z")
      assert globMatch(pats[j], "1")
      assert globMatch(pats[j], "2")
      assert globMatch(pats[j], "3")
      var pat = emptyPattern()
      var errPos = 0
      discard globCompile(pats[j], pat, errPos)
      assert globMatchesWith(pat, "A", caseInsensitive)
      assert globMatchesWith(pat, "Z", caseInsensitive)

    let pats2 = ["[abc-]", "[-abc]", "[a-c-]"]
    for j in 0 ..< pats2.len:
      assert globMatch(pats2[j], "a")
      assert globMatch(pats2[j], "b")
      assert globMatch(pats2[j], "c")
      assert globMatch(pats2[j], "-")
      assert not globMatch(pats2[j], "d")

    # a reversed range matches nothing
    assert not globMatch("[2-1]", "1")
    assert not globMatch("[2-1]", "2")
    assert globMatch("[-]", "-")
    assert not globMatch("[!-]", "-")

  # ---- test_pattern_matches -------------------------------------------------
  block:
    assert globMatch("*hello.txt", "hello.txt")
    assert globMatch("*hello.txt", "gareth_says_hello.txt")
    assert globMatch("*hello.txt", "some/path/to/hello.txt")
    assert globMatch("*hello.txt", "some\\path\\to\\hello.txt")
    assert globMatch("*hello.txt", "/an/absolute/path/to/hello.txt")
    assert not globMatch("*hello.txt", "hello.txt-and-then-some")
    assert not globMatch("*hello.txt", "goodbye.txt")

    assert globMatch("*some/path/to/hello.txt", "some/path/to/hello.txt")
    assert globMatch("*some/path/to/hello.txt", "a/bigger/some/path/to/hello.txt")
    assert not globMatch("*some/path/to/hello.txt",
      "some/path/to/hello.txt-and-then-some")
    assert not globMatch("*some/path/to/hello.txt", "some/other/path/to/hello.txt")

  # ---- test_pattern_escape --------------------------------------------------
  block:
    let s = "_[_]_?_*_!_"
    let escaped = globEscape(s)
    assert escaped == "_[[]_[]]_[?]_[*]_!_"
    assert globMatch(escaped, s)

  # ---- test_pattern_matches_case_insensitive --------------------------------
  block:
    let options = MatchOptions(caseSensitive: false,
      requireLiteralSeparator: false, requireLiteralLeadingDot: false)
    var pat = emptyPattern()
    var errPos = 0
    discard globCompile("aBcDeFg", pat, errPos)
    assert globMatchesWith(pat, "aBcDeFg", options)
    assert globMatchesWith(pat, "abcdefg", options)
    assert globMatchesWith(pat, "ABCDEFG", options)
    assert globMatchesWith(pat, "AbCdEfG", options)

  # ---- test_pattern_matches_case_insensitive_range --------------------------
  block:
    let ci = MatchOptions(caseSensitive: false, requireLiteralSeparator: false,
      requireLiteralLeadingDot: false)
    let cs = MatchOptions(caseSensitive: true, requireLiteralSeparator: false,
      requireLiteralLeadingDot: false)
    var within = emptyPattern()
    var exceptPat = emptyPattern()
    var errPos = 0
    discard globCompile("[a]", within, errPos)
    discard globCompile("[!a]", exceptPat, errPos)
    assert globMatchesWith(within, "a", ci)
    assert globMatchesWith(within, "A", ci)
    assert not globMatchesWith(within, "A", cs)
    assert not globMatchesWith(exceptPat, "a", ci)
    assert not globMatchesWith(exceptPat, "A", ci)
    assert globMatchesWith(exceptPat, "A", cs)

  # ---- test_pattern_matches_require_literal_separator ------------------------
  block:
    let literal = MatchOptions(caseSensitive: true, requireLiteralSeparator: true,
      requireLiteralLeadingDot: false)
    let notLiteral = MatchOptions(caseSensitive: true,
      requireLiteralSeparator: false, requireLiteralLeadingDot: false)
    assert matchWith("abc/def", "abc/def", literal)
    assert matchWith("abc/def", "abc/def", notLiteral)
    assert not matchWith("abc?def", "abc/def", literal)
    assert matchWith("abc?def", "abc/def", notLiteral)
    assert not matchWith("abc*def", "abc/def", literal)
    assert matchWith("abc*def", "abc/def", notLiteral)
    assert not matchWith("abc[/]def", "abc/def", literal)
    assert matchWith("abc[/]def", "abc/def", notLiteral)

  # ---- test_pattern_matches_require_literal_leading_dot ----------------------
  block:
    let reqDot = MatchOptions(caseSensitive: true,
      requireLiteralSeparator: false, requireLiteralLeadingDot: true)
    let noDot = MatchOptions(caseSensitive: true,
      requireLiteralSeparator: false, requireLiteralLeadingDot: false)
    assert matchWith("*.txt", ".hello.txt", noDot)
    assert not matchWith("*..txt", ".hello.txt", reqDot)
    assert matchWith(".*.*", ".hello.txt", noDot)
    assert matchWith(".*.*", ".hello.txt", reqDot)
    assert matchWith("aaa/bbb/*", "aaa/bbb/.ccc", noDot)
    assert not matchWith("aaa/bbb/*", "aaa/bbb/.ccc", reqDot)
    assert matchWith("aaa/bbb/*", "aaa/bbb/c.c.c.", reqDot)
    assert matchWith("aaa/bbb/.*", "aaa/bbb/.ccc", noDot)
    assert matchWith("aaa/bbb/.*", "aaa/bbb/.ccc", reqDot)
    assert matchWith("aaa/?bbb", "aaa/.bbb", noDot)
    assert not matchWith("aaa/?bbb", "aaa/.bbb", reqDot)
    assert matchWith("aaa/[.]bbb", "aaa/.bbb", noDot)
    assert not matchWith("aaa/[.]bbb", "aaa/.bbb", reqDot)
    assert matchWith("**/*", ".bbb", noDot)
    assert not matchWith("**/*", ".bbb", reqDot)

  # ---- globMatch / globWalk on an invalid pattern -----------------------------
  block:
    assert not globMatch("a**b", "a/b") # invalid pattern matches nothing
    var results: seq[string] = newSeq[string]()
    assert not globWalk("a/**b", results)
    assert results.len == 0

  # ---- filesystem traversal (tests/glob-std.rs subset) -----------------------
  const root = "/tmp/glob-tests"
  # start from a clean slate, then mirror the crate's fixture tree
  # (minus the symlinks: creating them needs a raising std call; the
  # broken/valid-symlink vectors are therefore not ported)
  try:
    removeDir(path(root))
  except ErrorCode:
    assert false, "removeDir failed"
  let dirsToMake = [
    root & "/aaa/apple", root & "/aaa/orange", root & "/aaa/tomato",
    root & "/bbb/specials", root & "/ccc", root & "/xyz",
    root & "/r/one/another/deep", root & "/r/another", root & "/r/two",
    root & "/r/three", root & "/i/qwe/.bbb"]
  for d in dirsToMake:
    try:
      createDir(path(d)) # recursive, like fs::create_dir_all
    except ErrorCode:
      assert false, "createDir failed for " & d
  let filesToMake = [
    root & "/aaa/tomato/tomato.txt", root & "/aaa/tomato/tomoto.txt",
    root & "/bbb/specials/!", root & "/bbb/specials/*",
    root & "/bbb/specials/?", root & "/bbb/specials/[",
    root & "/bbb/specials/]", root & "/xyz/x", root & "/xyz/y",
    root & "/xyz/z", root & "/r/current_dir.md", root & "/r/one/a.md",
    root & "/r/one/another/a.md", root & "/r/one/another/deep/spelunking.md",
    root & "/r/another/a.md", root & "/r/two/b.md", root & "/r/three/c.md",
    root & "/i/qwe/.aaa", root & "/i/qwe/.bbb/ccc",
    root & "/i/qwe/.bbb/.ddd", root & "/i/qwe/eee"]
  for f in filesToMake:
    var h: File
    if open(h, f, fmWrite):
      write(h, "x")
      close(h)

  proc walk(pattern: string): seq[string] =
    var results: seq[string] = newSeq[string]()
    assert globWalk(pattern, results), "pattern failed to compile: " & pattern
    results

  proc walkWith(pattern: string; options: MatchOptions): seq[string] =
    var results: seq[string] = newSeq[string]()
    assert globWalkWith(pattern, options, results)
    results

  proc checkSeq(got: seq[string]; want: openArray[string]; label: string) =
    assert got.len == want.len, label & ": length " & $got.len & " != " & $want.len
    for i in 0 ..< want.len:
      assert got[i] == want[i], label & ": item " & $i & " is " & got[i] &
        " want " & want[i]

  # all recursive entities
  checkSeq walk(root & "/r/**"), [
    root & "/r/another", root & "/r/one", root & "/r/one/another",
    root & "/r/one/another/deep", root & "/r/three", root & "/r/two"],
    "r/**"

  # collapse consecutive recursive patterns
  checkSeq walk(root & "/r/**/**"), [
    root & "/r/another", root & "/r/one", root & "/r/one/another",
    root & "/r/one/another/deep", root & "/r/three", root & "/r/two"],
    "r/**/**"

  checkSeq walk(root & "/r/**/*"), [
    root & "/r/another", root & "/r/another/a.md",
    root & "/r/current_dir.md", root & "/r/one", root & "/r/one/a.md",
    root & "/r/one/another", root & "/r/one/another/a.md",
    root & "/r/one/another/deep", root & "/r/one/another/deep/spelunking.md",
    root & "/r/three", root & "/r/three/c.md", root & "/r/two",
    root & "/r/two/b.md"], "r/**/*"

  # followed by a wildcard
  checkSeq walk(root & "/r/**/*.md"), [
    root & "/r/another/a.md", root & "/r/current_dir.md", root & "/r/one/a.md",
    root & "/r/one/another/a.md", root & "/r/one/another/deep/spelunking.md",
    root & "/r/three/c.md", root & "/r/two/b.md"], "r/**/*.md"

  # followed by a precise pattern
  checkSeq walk(root & "/r/one/**/a.md"), [
    root & "/r/one/a.md", root & "/r/one/another/a.md"], "r/one/**/a.md"

  checkSeq walk(root & "/r/one/**/**/a.md"), [
    root & "/r/one/a.md", root & "/r/one/another/a.md"], "r/one/**/**/a.md"

  # followed by two precise patterns
  checkSeq walk(root & "/r/**/another/a.md"), [
    root & "/r/another/a.md", root & "/r/one/another/a.md"], "r/**/another/a.md"

  assert walk("").len == 0 # the crate's glob_vec("")
  checkSeq walk("/"), ["/"], "root /"
  checkSeq walk("//"), ["/"], "root //"
  checkSeq walk(root & "/aaa"), [root & "/aaa"], "aaa"
  checkSeq walk(root & "/aaa/"), [root & "/aaa"], "aaa/"
  assert walk(root & "/a").len == 0
  assert walk(root & "/aa").len == 0
  assert walk(root & "/aaaa").len == 0

  checkSeq walk(root & "/aaa/apple"), [root & "/aaa/apple"], "aaa/apple"
  assert walk(root & "/aaa/apple/nope").len == 0

  checkSeq walk(root & "/???/"), [root & "/aaa", root & "/bbb", root & "/ccc",
    root & "/xyz"], "???/"

  checkSeq walk(root & "/aaa/tomato/tom?to.txt"), [
    root & "/aaa/tomato/tomato.txt", root & "/aaa/tomato/tomoto.txt"],
    "tom?to.txt"

  checkSeq walk(root & "/xyz/?"), [root & "/xyz/x", root & "/xyz/y",
    root & "/xyz/z"], "xyz/?"

  checkSeq walk(root & "/a*"), [root & "/aaa"], "a*"
  checkSeq walk(root & "/a*a"), [root & "/aaa"], "a*a"
  assert walk(root & "/aaa*/").len == 1

  checkSeq walk(root & "/aaa/*"), [root & "/aaa/apple",
    root & "/aaa/orange", root & "/aaa/tomato"], "aaa/*"

  checkSeq walk(root & "/aaa/*a*"), [root & "/aaa/apple",
    root & "/aaa/orange", root & "/aaa/tomato"], "aaa/*a*"

  checkSeq walk(root & "/*/*/*.txt"), [
    root & "/aaa/tomato/tomato.txt", root & "/aaa/tomato/tomoto.txt"],
    "*/*/*.txt"

  checkSeq walk(root & "/*/*/t[aob]m?to[.]t[!y]t"), [
    root & "/aaa/tomato/tomato.txt", root & "/aaa/tomato/tomoto.txt"],
    "t[aob]m?to[.]t[!y]t"

  checkSeq walk(root & "/aa[a]"), [root & "/aaa"], "aa[a]"
  checkSeq walk(root & "/aa[abc]"), [root & "/aaa"], "aa[abc]"
  checkSeq walk(root & "/a[bca]a"), [root & "/aaa"], "a[bca]a"
  assert walk(root & "/aa[b]").len == 0
  assert walk(root & "/aa[xyz]").len == 0
  assert walk(root & "/aa[]]").len == 0

  checkSeq walk(root & "/aa[!b]"), [root & "/aaa"], "aa[!b]"
  checkSeq walk(root & "/aa[!bcd]"), [root & "/aaa"], "aa[!bcd]"
  checkSeq walk(root & "/a[!bcd]a"), [root & "/aaa"], "a[!bcd]a"
  assert walk(root & "/aa[!a]").len == 0
  assert walk(root & "/aa[!abc]").len == 0

  checkSeq walk(root & "/bbb/specials/[[]"), [root & "/bbb/specials/["],
    "specials/[[]"
  checkSeq walk(root & "/bbb/specials/!"), [root & "/bbb/specials/!"],
    "specials/!"
  checkSeq walk(root & "/bbb/specials/[]]"), [root & "/bbb/specials/]"],
    "specials/[]]"
  checkSeq walk(root & "/bbb/specials/[*]"), [root & "/bbb/specials/*"],
    "specials/[*]"
  checkSeq walk(root & "/bbb/specials/[?]"), [root & "/bbb/specials/?"],
    "specials/[?]"

  # require_literal_leading_dot + case sensitivity through globWalkWith
  let options = MatchOptions(caseSensitive: false, requireLiteralSeparator: true,
    requireLiteralLeadingDot: true)
  assert walkWith(root & "/i/**/*a*", options).len == 0
  assert walkWith(root & "/i/**/*c*", options).len == 0
  assert walkWith(root & "/i/**/*d*", options).len == 0
  checkSeq walkWith(root & "/i/**/*e*", options), [
    root & "/i/qwe", root & "/i/qwe/eee"], "i/**/*e*"

  # a trailing slash requires directories
  assert walk(root & "/aaa/tomato/tomato.txt/").len == 0

  # ---- relative patterns against the current directory -----------------------
  block:
    # the crate runs these against the tempdir as cwd; do the same
    try:
      setCurrentDir(path(root))
    except ErrorCode:
      assert false, "setCurrentDir failed"
    proc walkRel(pattern: string): seq[string] =
      var results: seq[string] = newSeq[string]()
      assert globWalk(pattern, results), "pattern failed: " & pattern
      results
    checkSeq walkRel("."), ["."], "."
    checkSeq walkRel(".."), [".."], ".."
    checkSeq walkRel("./aaa"), ["aaa"], "./aaa"
    let same = walkRel("./*")
    let star = walkRel("*")
    assert same.len == star.len and same.len > 0
    for i in 0 ..< same.len:
      assert same[i] == star[i]
    let dots = walkRel("*/..")
    assert dots.len == 6 # aaa, bbb, ccc, i, r, xyz (fixture top level)
    assert dots[dots.len - 1] == "xyz/.." # the crate's pop() vector
    checkSeq walkRel("aaa/../bbb"), ["aaa/../bbb"], "aaa/../bbb"
    assert walkRel("nonexistent/../bbb").len == 0
    assert walkRel("aaa/tomato/tomato.txt/..").len == 0
    try:
      setCurrentDir(path("/tmp"))
    except ErrorCode:
      assert false, "restoring cwd failed"

  # ---- MatchOptions defaults --------------------------------------------------
  block:
    let o = initMatchOptions()
    assert o.caseSensitive
    assert not o.requireLiteralSeparator
    assert not o.requireLiteralLeadingDot

  echo "glob: all tests passed"

main()

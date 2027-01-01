## glob — a port of the Rust `glob` crate (rust-lang/glob 0.3.1) to Nimony.
##
## Unix shell style pattern matching, plus a filesystem walker:
##
## - `globMatch(pattern, path)` — one-shot: does this complete path match the
##   pattern? (the crate's `Pattern::matches`)
## - `globCompile(pattern, out p, out errPos)` — compile a pattern once
##   (the crate's `Pattern::new`); invalid patterns are rejected with the
##   approximate error position, exactly as the crate's `PatternError`
## - `globWalk(pattern, out results)` / `globWalkWith` — the crate's
##   `glob`/`glob_with`: collect every path on the filesystem that matches
##
## Pattern syntax (identical to the crate):
##
## - `?` matches any single character.
## - `*` matches any (possibly empty) sequence of characters, not crossing
##   `/` only under `requireLiteralSeparator`.
## - `**` matches the current directory and arbitrary subdirectories; it
##   must form a single path component (`a/**/b` valid, `a**b` invalid);
##   three or more consecutive `*` are invalid.
## - `[...]` matches one char of a set; `[!...]` negates it; `a-z` ranges
##   inside the brackets; `]` first in the set is a literal `]` (so `[]]`
##   matches `]`), and `-` at the start or end is a literal `-`.
## - `?`, `*`, `[`, `]` are escaped by wrapping them in brackets: `[?]`.
##   `{a,b}` alternation is NOT part of this crate's syntax (unlike some
##   other glob implementations) — braces match literally.
##
## Deviations from the crate (see status.md): matching is byte-oriented
## rather than Unicode-codepoint-oriented (identical for ASCII patterns,
## which is what the crate itself actually tests), and `globWalk` skips
## unreadable directories silently instead of surfacing per-entry errors.
import std/[dirs, paths, files, symlinks]

# ---------------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------------

type
  MatchOptions* = object
    ## The crate's `MatchOptions`, passed to `globMatchesWith`/`globWalkWith`.
    caseSensitive*: bool
    requireLiteralSeparator*: bool
    requireLiteralLeadingDot*: bool

func initMatchOptions*(): MatchOptions =
  ## The crate's `MatchOptions::new()`: case sensitive, everything else off.
  MatchOptions(caseSensitive: true, requireLiteralSeparator: false,
    requireLiteralLeadingDot: false)

# ---------------------------------------------------------------------------
# Pattern representation
# ---------------------------------------------------------------------------

type
  CharSpecifier* = object
    ## One element of a `[...]` class: a single char, or an inclusive range.
    isRange*: bool
    a*: char        ## the char, or the range start
    b*: char        ## the range end (unused when `isRange` is false)

  TokenKind* = enum
    tkChar                 ## a literal char
    tkAnyChar              ## `?`
    tkAnySequence          ## `*`
    tkAnyRecursiveSequence ## `**`
    tkAnyWithin            ## `[...]`
    tkAnyExcept            ## `[!...]`

  PatternToken* = object
    kind*: TokenKind
    c*: char                        ## payload for `tkChar`
    specifiers*: seq[CharSpecifier] ## payload for `tkAnyWithin`/`tkAnyExcept`

  GlobPattern* = object
    ## A compiled pattern (the crate's `Pattern`).
    original*: string       ## the original pattern text
    tokens*: seq[PatternToken]
    isRecursive*: bool      ## the pattern contains a valid `**`
    hasMetachars*: bool     ## fast-path flag: any of `? * [ ]` present

func emptyPattern*(): GlobPattern =
  ## A zero-token pattern used to initialize compile results.
  GlobPattern(original: "", tokens: newSeq[PatternToken](),
    isRecursive: false, hasMetachars: false)

# ---------------------------------------------------------------------------
# Small char helpers (ASCII only, like the crate's own case folding)
# ---------------------------------------------------------------------------

func toLowerAsciiCh(c: char): char =
  if c >= 'A' and c <= 'Z': chr(ord(c) + (ord('a') - ord('A'))) else: c

func toUpperAsciiCh(c: char): char =
  if c >= 'a' and c <= 'z': chr(ord(c) - (ord('a') - ord('A'))) else: c

func charsEq(a, b: char; caseSensitive: bool): bool =
  ## The crate's `chars_eq` on non-Windows: case-insensitive comparison is
  ## ASCII-only.
  if not caseSensitive and ord(a) < 128 and ord(b) < 128:
    toLowerAsciiCh(a) == toLowerAsciiCh(b)
  else:
    a == b

# ---------------------------------------------------------------------------
# Compilation (the crate's `Pattern::new`)
# ---------------------------------------------------------------------------

func parseCharSpecifiers(s: string; loIdx, hiExcl: int): seq[CharSpecifier] =
  ## The crate's `parse_char_specifiers` over `s[loIdx ..< hiExcl]`.
  result = newSeq[CharSpecifier]()
  var i = loIdx
  while i < hiExcl:
    if i + 3 <= hiExcl and s[i + 1] == '-':
      result.add CharSpecifier(isRange: true, a: s[i], b: s[i + 2])
      i += 3
    else:
      result.add CharSpecifier(isRange: false, a: s[i])
      inc i

proc globCompile*(pattern: string; p: out GlobPattern; errPos: out int): bool =
  ## The crate's `Pattern::new`: compiles `pattern` into `p`. Returns false
  ## for an invalid pattern, with the approximate 0-based byte position of
  ## the error in `errPos` (the crate's `PatternError.pos`). `p` is left
  ## empty on failure.
  p = emptyPattern()
  errPos = 0
  let n = pattern.len
  var tokens = newSeq[PatternToken]()
  var isRecursive = false
  var hasMetachars = false
  var i = 0
  while i < n:
    let ch = pattern[i]
    case ch
    of '?':
      hasMetachars = true
      tokens.add PatternToken(kind: tkAnyChar)
      inc i
    of '*':
      hasMetachars = true
      let old = i
      while i < n and pattern[i] == '*':
        inc i
      let count = i - old
      if count > 2:
        # `a/*****` etc.
        errPos = old + 2
        return false
      elif count == 2:
        # `**` must be a whole path component: `a/**/b` ok, `a**/b` not.
        let atStart = i == 2 # the run occupies pattern[0] and pattern[1]
        if not (atStart or pattern[i - count - 1] == '/'):
          errPos = old - 1
          return false
        if i < n and pattern[i] == '/':
          inc i # absorb one following `/` into the recursive token
        elif i != n:
          errPos = i
          return false
        # collapse consecutive `**` into a single token
        if not (tokens.len > 1 and tokens[tokens.len - 1].kind == tkAnyRecursiveSequence):
          isRecursive = true
          tokens.add PatternToken(kind: tkAnyRecursiveSequence)
      else:
        tokens.add PatternToken(kind: tkAnySequence)
    of '[':
      hasMetachars = true
      var handled = false
      if i + 4 <= n and pattern[i + 1] == '!':
        # negated class `[!x...]`: find the closing `]` at or after i+3
        var j = -1
        var k = i + 3
        while k < n:
          if pattern[k] == ']':
            j = k - (i + 3)
            break
          inc k
        if j >= 0:
          let specs = parseCharSpecifiers(pattern, i + 2, i + 3 + j)
          tokens.add PatternToken(kind: tkAnyExcept, specifiers: specs)
          i += j + 4
          handled = true
      elif i + 3 <= n and pattern[i + 1] != '!':
        # plain class `[x...]`: find the closing `]` at or after i+2
        var j = -1
        var k = i + 2
        while k < n:
          if pattern[k] == ']':
            j = k - (i + 2)
            break
          inc k
        if j >= 0:
          let specs = parseCharSpecifiers(pattern, i + 1, i + 2 + j)
          tokens.add PatternToken(kind: tkAnyWithin, specifiers: specs)
          i += j + 3
          handled = true
      if not handled:
        errPos = i
        return false
    else:
      tokens.add PatternToken(kind: tkChar, c: ch)
      inc i
  p.tokens = tokens
  p.isRecursive = isRecursive
  p.hasMetachars = hasMetachars
  p.original = pattern
  result = true

# ---------------------------------------------------------------------------
# Matching (the crate's `Pattern::matches_with` / `matches_from`)
# ---------------------------------------------------------------------------

type
  MatchRes = enum
    mrMatch            ## the whole string matched the whole pattern
    mrSubDoesnt        ## this subpattern attempt failed; keep backtracking
    mrEntireDoesnt     ## the string ended before the pattern did

func inCharSpecifiers(specifiers: seq[CharSpecifier]; c: char;
                      options: MatchOptions): bool =
  ## The crate's `in_char_specifiers`.
  for i in 0 ..< specifiers.len:
    let sp = specifiers[i]
    if not sp.isRange:
      if charsEq(c, sp.a, options.caseSensitive):
        return true
    else:
      if not options.caseSensitive and ord(c) < 128 and
          ord(sp.a) < 128 and ord(sp.b) < 128:
        let start = toLowerAsciiCh(sp.a)
        let endCh = toLowerAsciiCh(sp.b)
        let startUp = toUpperAsciiCh(start)
        let endUp = toUpperAsciiCh(endCh)
        # only case-folded matching when both endpoints are a-z letters
        if start != startUp and endCh != endUp:
          let cl = toLowerAsciiCh(c)
          if cl >= start and cl <= endCh:
            return true
      if c >= sp.a and c <= sp.b:
        return true
  false

func matchesFrom(p: GlobPattern; followsSeparator0: bool; s: string; pos0: int;
                 tokenIdx: int; options: MatchOptions): MatchRes =
  ## The crate's `matches_from`: match `p.tokens[tokenIdx..]` against
  ## `s[pos0..]`. `followsSeparator0` mirrors the crate's flag.
  var followsSeparator = followsSeparator0
  var pos = pos0
  var t = tokenIdx
  while t < p.tokens.len:
    let token = p.tokens[t]
    case token.kind
    of tkAnySequence, tkAnyRecursiveSequence:
      # try the empty match first
      let m = matchesFrom(p, followsSeparator, s, pos, t + 1, options)
      if m != mrSubDoesnt:
        return m
      while pos < s.len:
        let c = s[pos]
        inc pos
        if followsSeparator and options.requireLiteralLeadingDot and c == '.':
          return mrSubDoesnt
        followsSeparator = c == '/'
        if token.kind == tkAnyRecursiveSequence and not followsSeparator:
          continue
        if token.kind == tkAnySequence and options.requireLiteralSeparator and
            followsSeparator:
          return mrSubDoesnt
        let m2 = matchesFrom(p, followsSeparator, s, pos, t + 1, options)
        if m2 != mrSubDoesnt:
          return m2
      # the wildcard ate the whole string; fall through to the next token
    else:
      if pos >= s.len:
        return mrEntireDoesnt
      let c = s[pos]
      inc pos
      let isSep = c == '/'
      var matched = true
      if token.kind == tkAnyChar or token.kind == tkAnyWithin or
          token.kind == tkAnyExcept:
        if (options.requireLiteralSeparator and isSep) or
            (followsSeparator and options.requireLiteralLeadingDot and c == '.'):
          matched = false
        elif token.kind == tkAnyChar:
          matched = true
        elif token.kind == tkAnyWithin:
          matched = inCharSpecifiers(token.specifiers, c, options)
        else:
          matched = not inCharSpecifiers(token.specifiers, c, options)
      else:
        matched = charsEq(c, token.c, options.caseSensitive)
      if not matched:
        return mrSubDoesnt
      followsSeparator = isSep
    inc t
  if pos == s.len:
    mrMatch
  else:
    mrSubDoesnt

func globMatchesWith*(p: GlobPattern; s: string; options: MatchOptions): bool =
  ## The crate's `Pattern::matches_with`.
  matchesFrom(p, true, s, 0, 0, options) == mrMatch

func globMatches*(p: GlobPattern; s: string): bool =
  ## The crate's `Pattern::matches` (default options).
  globMatchesWith(p, s, initMatchOptions())

proc globMatch*(pattern: string; path: string): bool =
  ## One-shot `Pattern::new(pattern).unwrap().matches(path)`: compiles
  ## `pattern` and matches the complete `path` against it. An invalid
  ## pattern matches nothing (returns false) rather than panicking.
  var p = emptyPattern()
  var errPos = 0
  if not globCompile(pattern, p, errPos):
    return false
  globMatches(p, path)

func globEscape*(s: string): string =
  ## The crate's `Pattern::escape`: wraps `? * [ ]` in brackets so the
  ## result compiles into a pattern matching `s` and nothing else.
  result = ""
  for i in 0 ..< s.len:
    let c = s[i]
    case c
    of '?', '*', '[', ']':
      result.add '['
      result.add c
      result.add ']'
    else:
      result.add c

# ---------------------------------------------------------------------------
# Filesystem traversal (the crate's `glob` / `glob_with` / `fill_todo`)
# ---------------------------------------------------------------------------

type
  WalkEntry = object
    path: string   ## accumulated path (scope-stripped, like the crate)
    isDir: bool    ## whether it is a directory (symlinks resolved)
    idx: int       ## pattern component still to match, -1 = accepted

  Child = tuple[name: string, isDir: bool] # walker child (internal)

func joinPath2(prefix, name: string): string =
  ## `Path::join` with the crate's curdir-stripping flavor: children of the
  ## `"."` scope are bare names.
  if prefix == ".":
    name
  elif prefix == "/":
    "/" & name
  else:
    prefix & "/" & name

func baseName(p: string): string =
  ## The `file_name` of a path string.
  var i = p.len - 1
  while i >= 0 and p[i] != '/':
    dec i
  result = ""
  var k = i + 1
  while k < p.len:
    result.add p[k]
    inc k

proc pathExists(p: string): bool =
  ## `fs::metadata(..).is_ok() || fs::symlink_metadata(..).is_ok()`:
  ## any file, directory (followed symlinks included) or symlink.
  fileExists(path(p)) or dirExists(path(p)) or symlinkExists(path(p))

proc sortDescByName(items: var seq[Child]) =
  ## Bottom-up merge sort, descending by name (the crate sorts entries
  ## descending and pops them off a stack, yielding ascending order).
  let n = items.len
  if n < 2:
    return
  var a = items
  var b = newSeq[Child]()
  for i in 0 ..< n:
    b.add a[i]
  var w = 1
  while w < n:
    # merge runs of width w from `a` into `b`
    var i = 0
    while i < n:
      let lo = i
      var mid = i + w
      var hi = i + 2 * w
      if mid > n: mid = n
      if hi > n: hi = n
      var x = lo
      var y = mid
      var k = lo
      while x < mid and y < hi:
        if a[y].name < a[x].name: # descending: the larger name goes first
          b[k] = a[x]
          inc x
        else:
          b[k] = a[y]
          inc y
        inc k
      while x < mid:
        b[k] = a[x]
        inc x
        inc k
      while y < hi:
        b[k] = a[y]
        inc y
        inc k
      i += 2 * w
    for j in 0 ..< n:
      a[j] = b[j]
    w = w * 2
  for j in 0 ..< n:
    items[j] = a[j]

proc fillTodo(todo: var seq[WalkEntry]; pats: seq[GlobPattern]; idx: int;
              prefix: string; isDir: bool; options: MatchOptions) =
  ## The crate's `fill_todo`: push entries to match `pats[idx]` under
  ## `prefix`. Literal components are checked without readdir; `.`/`..`
  ## are only ever matched by components with a leading literal dot.
  let pat = pats[idx]
  if not pat.hasMetachars:
    # literal component: probe the filesystem directly, no readdir
    let s = pat.original
    let special = s == "." or s == ".."
    let nextPath = joinPath2(prefix, s)
    let nextIsDir = dirExists(path(nextPath))
    if (special and isDir) or (not special and pathExists(nextPath)):
      if idx + 1 == pats.len:
        todo.add WalkEntry(path: nextPath, isDir: nextIsDir, idx: -1)
      else:
        fillTodo(todo, pats, idx + 1, nextPath, nextIsDir, options)
  elif isDir:
    # pattern component: match every entry of the directory against it
    var children = newSeq[Child]()
    var w = tryOpenDir(path(prefix))
    var e = default(DirEntry)
    while tryNextDir(w, e):
      let name = $e.path
      let entryIsDir = e.kind == pcDir or e.kind == pcLinkToDir
      children.add (name, entryIsDir)
    discard tryCloseDir(w)
    if options.requireLiteralLeadingDot:
      var kept = newSeq[Child]()
      for i in 0 ..< children.len:
        if children[i].name.len == 0 or children[i].name[0] != '.':
          kept.add children[i]
      children = kept
    sortDescByName(children)
    for i in 0 ..< children.len:
      let childPath = joinPath2(prefix, children[i].name)
      todo.add WalkEntry(path: childPath, isDir: children[i].isDir, idx: idx)
    # `.` and `..` are matched only when the component starts with a
    # literal dot, since readdir never returns them.
    if pat.tokens.len > 0 and pat.tokens[0].kind == tkChar and pat.tokens[0].c == '.':
      for j in 0 ..< 2:
        let special = if j == 0: "." else: ".."
        if globMatchesWith(pat, special, options):
          let sp = joinPath2(prefix, special)
          if idx + 1 == pats.len:
            todo.add WalkEntry(path: sp, isDir: true, idx: -1)
          else:
            fillTodo(todo, pats, idx + 1, sp, true, options)
  else:
    discard # not a directory: nothing more to find

proc globWalkWith*(pattern: string; options: MatchOptions;
                  results: out seq[string]): bool =
  ## The crate's `glob_with`: collects every path matching `pattern` into
  ## `results`, in the crate's order (depth-first, alphabetical siblings).
  ## The pattern may be absolute or relative to the current directory.
  ## Returns false if the pattern is invalid. Unreadable directories are
  ## skipped (the crate surfaces `GlobError`s; this port has no per-entry
  ## error channel). A trailing `/` requires directories, as in the crate.
  results = newSeq[string]()
  var whole = emptyPattern()
  var errPos = 0
  if not globCompile(pattern, whole, errPos):
    return false
  # root handling: a leading run of `/` is the scope root
  var rootLen = 0
  while rootLen < pattern.len and pattern[rootLen] == '/':
    inc rootLen
  var comps = newSeq[string]()
  # split the remainder on `/`, dropping one trailing empty (split_terminator)
  let n = pattern.len
  var start = rootLen
  var i = rootLen
  while i < n:
    if pattern[i] == '/':
      var piece = ""
      var k = start
      while k < i:
        piece.add pattern[k]
        inc k
      comps.add piece
      start = i + 1
    inc i
  if n - rootLen > 0 and (start < n or pattern[n - 1] != '/'):
    var piece = ""
    var k = start
    while k < n:
      piece.add pattern[k]
      inc k
    comps.add piece
  # component patterns
  var pats = newSeq[GlobPattern]()
  for j in 0 ..< comps.len:
    var q = emptyPattern()
    var ep = 0
    if not globCompile(comps[j], q, ep):
      return false
    pats.add q
  if rootLen == pattern.len:
    pats.add emptyPattern() # the whole pattern is the root (`/`, `//`, "")
  if pats.len == 0:
    return true
  let scope = if rootLen > 0: "/" else: "."
  let requireDir = pattern.len > 0 and pattern[pattern.len - 1] == '/'
  var todo = newSeq[WalkEntry]()
  fillTodo(todo, pats, 0, scope, true, options)
  while todo.len > 0:
    let entry = todo.pop()
    var idx = entry.idx
    let path = entry.path
    let isDir = entry.isDir
    if idx == -1:
      # already accepted (the crate's usize::MAX); filter by require_dir
      if requireDir and not isDir:
        continue
      results.add path
      continue
    if pats[idx].isRecursive:
      # `**`: collapse consecutive recursive components
      var next = idx
      while next + 1 < pats.len and pats[next + 1].isRecursive:
        inc next
      if isDir:
        # push the directory's contents, matched against `**` again
        fillTodo(todo, pats, next, path, isDir, options)
        if next == pats.len - 1:
          # the pattern ends in `**`: the directory itself is a match
          results.add path
          continue
        idx = next + 1
      elif next == pats.len - 1:
        continue # a file cannot match a trailing `**`
      else:
        idx = next + 1
    # match the entry's file name against the component pattern
    if globMatchesWith(pats[idx], baseName(path), options):
      if idx == pats.len - 1:
        if not requireDir or isDir:
          results.add path
      else:
        fillTodo(todo, pats, idx + 1, path, isDir, options)
  result = true

proc globWalk*(pattern: string; results: out seq[string]): bool =
  ## The crate's `glob` with default match options. See `globWalkWith`.
  globWalkWith(pattern, initMatchOptions(), results)

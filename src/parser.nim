import strutils, tables

type
  RefInfo = object
    url: string
    title: string

  Parser* = ref object
    plugins: seq[proc(s: string): string]
    refs: Table[string, RefInfo]

proc newParser*(): Parser =
  Parser(plugins: @[], refs: initTable[string, RefInfo]())

proc addPlugin*(p: Parser, plugin: proc(s: string): string) =
  p.plugins.add(plugin)

proc escapeHtml(s: string): string =
  result = s
  result = result.replace("&", "&amp;")
  result = result.replace("<", "&lt;")
  result = result.replace(">", "&gt;")

proc escapeAttr(s: string): string =
  result = escapeHtml(s)
  result = result.replace("'", "&#39;")
  result = result.replace("\"", "&quot;")

proc escapeChar(c: char): string =
  case c
  of '&': "&amp;"
  of '<': "&lt;"
  of '>': "&gt;"
  else: $c

const EscapableChars = {'!', '"', '#', '$', '%', '&', '\'', '(', ')', '*', '+', ',', '-', '.', '/', ':', ';', '<', '=', '>', '?', '@', '[', '\\', ']', '^', '_', '`', '{', '|', '}', '~'}

proc unescapeMarkdown(s: string): string =
  result = ""
  var i = 0
  while i < s.len:
    if s[i] == '\\' and i + 1 < s.len and s[i + 1] in EscapableChars:
      result.add s[i + 1]
      i += 2
    else:
      result.add s[i]
      i += 1

proc isCompleteTitleDelimiter(s: string): bool =
  let t = s.strip()
  if t.len < 2: return false
  var delim: char
  if t[0] == '"' and t[^1] == '"':
    delim = '"'
  elif t[0] == '\'' and t[^1] == '\'' :
    delim = '\''
  elif t[0] == '(' and t[^1] == ')':
    delim = ')'
  else:
    return false
  var backslashCount = 0
  var idx = t.len - 2
  while idx >= 0 and t[idx] == '\\':
    backslashCount += 1
    idx -= 1
  if backslashCount mod 2 == 1:
    return false
  if delim == ')':
    var depth = 0
    var i = 1
    while i < t.len - 1:
      if t[i] == '\\' and i + 1 < t.len and t[i + 1] in EscapableChars:
        i += 2
        continue
      if t[i] == '(':
        depth += 1
      elif t[i] == ')':
        if depth == 0:
          return false
        depth -= 1
      i += 1
    return depth == 0
  var i = 1
  while i < t.len - 1:
    if t[i] == '\\' and i + 1 < t.len and t[i + 1] in EscapableChars:
      i += 2
      continue
    if t[i] == delim:
      return false
    i += 1
  return true

proc stripTitle(s: string): string =
  let t = s.strip()
  if t.len == 0: return ""
  if not isCompleteTitleDelimiter(t):
    return ""
  if t.len == 2:
    return ""
  return t[1 .. ^2]

proc normalizeRefLabel(s: string): string =
  result = ""
  var prevSpace = true
  for c in s.strip():
    if c.isSpaceAscii():
      if not prevSpace:
        result.add ' '
      prevSpace = true
    else:
      result.add toLowerAscii($c)
      prevSpace = false
  result = result.strip()

proc findMatchingBracket(s: string, openIdx: int): int =
  if openIdx < 0 or openIdx >= s.len or s[openIdx] != '[':
    return -1
  var depth = 0
  var i = openIdx
  while i < s.len:
    let c = s[i]
    if c == '\\' and i + 1 < s.len and s[i + 1] in EscapableChars:
      i += 2
      continue
    if c == '`':
      let start = i
      var tickCount = 0
      while i < s.len and s[i] == '`':
        tickCount += 1
        i += 1
      var closePos = -1
      var j = i
      while j < s.len:
        if s[j] == '`':
          var k = j
          while k < s.len and s[k] == '`':
            k += 1
          if k - j == tickCount:
            closePos = k
            break
          j = k
        else:
          j += 1
      if closePos >= 0:
        i = closePos
        continue
      i = start + tickCount
      continue
    if c == '[':
      depth += 1
    elif c == ']':
      depth -= 1
      if depth == 0:
        return i
    i += 1
  return -1

proc findClosingParen(s: string, openIdx: int): int =
  if openIdx < 0 or openIdx >= s.len or s[openIdx] != '(':
    return -1
  var depth = 1
  var i = openIdx + 1
  var inSingle = false
  var inDouble = false
  var inAngle = false
  while i < s.len:
    let c = s[i]
    if c == '\\' and i + 1 < s.len and s[i + 1] in EscapableChars:
      i += 2
      continue
    if inDouble:
      if c == '"':
        inDouble = false
    elif inSingle:
      if c == '\'' :
        inSingle = false
    elif inAngle:
      if c == '>':
        inAngle = false
    else:
      case c
      of '"':
        if i > 0 and s[i - 1].isSpaceAscii():
          inDouble = true
      of '\'' :
        if i > 0 and s[i - 1].isSpaceAscii():
          inSingle = true
      of '<':
        if i == openIdx + 1 or (i > 0 and s[i - 1].isSpaceAscii()):
          inAngle = true
      of '(': depth += 1
      of ')':
        depth -= 1
        if depth == 0:
          return i
      else: discard
    i += 1
  return -1

proc parseDestination(inner: string): (string, string) =
  let s = inner.strip()
  if s.len == 0:
    return ("", "")
  if s.startsWith("<"):
    var gt = -1
    var idx = 1
    while idx < s.len:
      if s[idx] == '\\' and idx + 1 < s.len and s[idx + 1] in EscapableChars:
        idx += 2
        continue
      if s[idx] == '>':
        gt = idx
        break
      idx += 1
    if gt >= 0:
      let url = unescapeMarkdown(if gt > 1: s[1 .. gt - 1] else: "")
      let restRaw = if gt + 1 < s.len: s[gt + 1 .. ^1] else: ""
      let title =
        if restRaw.len > 0 and restRaw[0].isSpaceAscii():
          unescapeMarkdown(stripTitle(restRaw.strip()))
        else:
          ""
      return (url, title)
  let leadingSpace = inner.len > 0 and inner[0].isSpaceAscii()
  let titleOnly = leadingSpace and isCompleteTitleDelimiter(s)
  if titleOnly:
    return ("", unescapeMarkdown(stripTitle(s)))
  var depth = 0
  var i = 0
  while i < s.len:
    let c = s[i]
    if c == '\\' and i + 1 < s.len and s[i + 1] in EscapableChars:
      i += 2
      continue
    if c.isSpaceAscii() and depth == 0:
      break
    if c == '(':
      depth += 1
    elif c == ')':
      if depth > 0:
        depth -= 1
      else:
        break
    i += 1
  let urlEnd = i
  let url = if urlEnd > 0: s[0 .. urlEnd - 1].strip() else: ""
  let rest = if urlEnd < s.len: s[urlEnd .. ^1] else: ""
  return (unescapeMarkdown(url), unescapeMarkdown(stripTitle(rest.strip())))

proc collectRefs(lines: seq[string]): Table[string, RefInfo] =
  result = initTable[string, RefInfo]()
  var inFence = false
  var fenceChar = ' '
  var fenceLen = 0
  for line in lines:
    let t = line.strip()
    let indent = leadingIndent(line)
    if inFence:
      var closeLen = 0
      while closeLen < t.len and t[closeLen] == fenceChar:
        closeLen += 1
      if closeLen >= fenceLen and indent <= 3:
        let rest = if closeLen < t.len: t[closeLen .. ^1].strip() else: ""
        if rest == "":
          inFence = false
      continue
    if indent <= 3 and (t.startsWith("```") or t.startsWith("~~~")):
      inFence = true
      fenceChar = t[0]
      fenceLen = 0
      while fenceLen < t.len and t[fenceLen] == fenceChar:
        fenceLen += 1
      continue
    if t.len == 0 or not t.startsWith("["): continue
    if t.startsWith("[^"): continue
    if indent > 3: continue
    let close = findMatchingBracket(t, 0)
    if close <= 1: continue
    if close + 1 >= t.len or t[close + 1] != ':': continue
    let label = normalizeRefLabel(t[1 .. close - 1])
    if label.len == 0: continue
    let rest = if close + 2 < t.len: t[close + 2 .. ^1] else: ""
    let (url, title) = parseDestination(rest)
    if not result.hasKey(label):
      result[label] = RefInfo(url: url, title: title)

proc isRefDef(line: string): bool =
  let t = line.strip()
  if not t.startsWith("["): return false
  let close = findMatchingBracket(t, 0)
  if close <= 1: return false
  if close + 1 >= t.len: return false
  return t[close + 1] == ':'

proc isHr(t: string): bool =
  if t.len < 3: return false
  let c = t[0]
  if c notin {'-', '*', '_'}: return false
  var count = 0
  for ch in t:
    if ch == c: count += 1
    elif ch.isSpaceAscii(): discard
    else: return false
  count >= 3

proc isListItem(t: string): bool =
  if t.len >= 2 and t[0] in {'*', '-', '+'} and t[1].isSpaceAscii(): return true
  var i = 0
  while i < t.len and t[i].isdigit(): i += 1
  if i > 0 and i <= 9 and i < t.len and (t[i] == '.' or t[i] == ')') and i + 1 < t.len and t[i + 1].isSpaceAscii(): return true
  return false

proc isOrderedItem(t: string): bool =
  var i = 0
  while i < t.len and t[i].isdigit(): i += 1
  return i > 0 and i <= 9 and i < t.len and (t[i] == '.' or t[i] == ')')

proc orderedDelimiter(t: string): char =
  var i = 0
  while i < t.len and t[i].isdigit(): i += 1
  if i > 0 and i < t.len and (t[i] == '.' or t[i] == ')'):
    return t[i]
  return '\0'

proc stripListMarker(t: string): string =
  if t.len >= 2 and t[0] in {'*', '-', '+'} and t[1].isSpaceAscii():
    return t[2 .. ^1]
  var i = 0
  while i < t.len and t[i].isdigit(): i += 1
  if i < t.len and (t[i] == '.' or t[i] == ')'):
    return t[i + 1 .. ^1]
  return t

proc stripIndent(s: string, cols: int = 4): string =
  var col = 0
  var i = 0
  while i < s.len and col < cols:
    if s[i] == ' ':
      col += 1
      i += 1
    elif s[i] == '\t':
      let nextCol = col + (4 - (col mod 4))
      if nextCol <= cols:
        col = nextCol
        i += 1
      else:
        break
    else:
      break
  if i >= s.len:
    return ""
  return s[i .. ^1]

proc leadingIndent(line: string): int =
  result = 0
  for c in line:
    if c == ' ':
      result += 1
    elif c == '\t':
      result += 4 - (result mod 4)
    else:
      break

proc isTableSep(line: string): bool =
  let t = line.strip()
  if not t.contains("|"): return false
  for ch in t:
    if ch notin {'|', '-', ' ', ':'}: return false
  return t.contains("-")

proc splitCols(line: string): seq[string] =
  var t = line.strip()
  if t.len > 1 and t.startsWith("|"): t = t[1 .. ^1]
  if t.len > 1 and t.endsWith("|"): t = t[0 .. ^2]
  return t.split('|')

proc slugify(s: string): string =
  result = ""
  var prevHyphen = false
  for c in s.toLowerAscii():
    if c.isAlphaNumeric():
      result.add c
      prevHyphen = false
    elif c.isSpaceAscii() or c == '-' or c == '_':
      if not prevHyphen and result.len > 0:
        result.add '-'
        prevHyphen = true
  if result.endsWith("-") and result.len > 0:
    result = result[0 .. ^2]
  if result.startsWith("-") and result.len > 0:
    result = result[1 .. ^1]

proc parseInline(text: string, refs: Table[string, RefInfo]): string

proc parseTable(lines: seq[string], start: int, refs: Table[string, RefInfo]): (string, int) =
  var i = start
  let headerLine = lines[i].strip()
  i += 1
  let sepLine = lines[i].strip()
  i += 1
  let sepCols = splitCols(sepLine)
  var aligns: seq[string] = @[]
  for c in sepCols:
    let ct = c.strip()
    if ct.startsWith(":") and ct.endsWith(":"): aligns.add "center"
    elif ct.endsWith(":"): aligns.add "right"
    else: aligns.add "left"
  let headerCols = splitCols(headerLine)
  var html = "<table style='border-collapse: collapse; width: 100%; margin: 1em 0;'>\n<thead>\n<tr>\n"
  for idx, hc in headerCols:
    let a = if idx < aligns.len: aligns[idx] else: "left"
    html.add "<th style='padding: 8px; border: 1px solid #ddd; background: #eee; text-align: " & a & ";'>" & parseInline(hc.strip(), refs) & "</th>\n"
  html.add "</tr>\n</thead>\n<tbody>\n"
  while i < lines.len and lines[i].strip() != "" and lines[i].contains("|"):
    let rowLine = lines[i].strip()
    if isRefDef(rowLine): break
    let cols = splitCols(rowLine)
    html.add "<tr>\n"
    for idx, c in cols:
      let a = if idx < aligns.len: aligns[idx] else: "left"
      html.add "<td style='padding: 8px; border: 1px solid #ddd; text-align: " & a & ";'>" & parseInline(c.strip(), refs) & "</td>\n"
    html.add "</tr>\n"
    i += 1
  html.add "</tbody>\n</table>"
  return (html, i)

proc parseInline(text: string, refs: Table[string, RefInfo]): string =
  result = ""
  var i = 0
  let n = text.len
  while i < n:
    if text[i] == '\\' and i + 1 < n and text[i + 1] == '\n':
      var precedingBackslashes = 0
      var j = i - 1
      while j >= 0 and text[j] == '\\':
        precedingBackslashes += 1
        j -= 1
      if precedingBackslashes mod 2 == 0:
        result.add "<br />"
        i += 2
        continue
    if text[i] == '\\' and i + 1 < n:
      let c = text[i + 1]
      if c in EscapableChars:
        result.add escapeChar(c)
        i += 2
        continue
    if text[i] == '`':
      var tickCount = 0
      var j = i
      while j < n and text[j] == '`':
        tickCount += 1
        j += 1
      var closePos = -1
      var k = j
      while k < n:
        if text[k] == '`':
          var m = k
          while m < n and text[m] == '`':
            m += 1
          if m - k == tickCount:
            closePos = k
            break
          k = m
        else:
          k += 1
      if closePos >= 0:
        var code = if closePos > j: text[j .. closePos - 1] else: ""
        var allSpaces = code.len > 0
        for ch in code:
          if not ch.isSpaceAscii():
            allSpaces = false
            break
        if code.len >= 2 and code[0].isSpaceAscii() and code[^1].isSpaceAscii() and not allSpaces:
          code = code[1 .. ^2]
        result.add "<code style='background: #f4f4f4; padding: 2px 4px; border-radius: 3px;'>" & escapeHtml(code) & "</code>"
        i = closePos + tickCount
        continue
      else:
        result.add "`"
        i += 1
        continue
    if text[i] == '!' and i + 1 < n and text[i + 1] == '[':
      let j = findMatchingBracket(text, i + 1)
      if j >= 0:
        let alt = if j > i + 2: text[i + 2 .. j - 1] else: ""
        var k = j + 1
        if k < n and text[k] == '(':
          let l = findClosingParen(text, k)
          if l >= 0:
            let destText = if l > k + 1: text[k + 1 .. l - 1] else: ""
            let (url, title) = parseDestination(destText)
            result.add "<img src='" & escapeAttr(url) & "' alt='" & escapeAttr(alt) & "'"
            if title.len > 0: result.add " title='" & escapeAttr(title) & "'"
            result.add " />"
            i = l + 1
            continue
        elif k < n and text[k] == '[':
          let l = findMatchingBracket(text, k)
          if l >= 0:
            let rawLabel = if l > k + 1: text[k + 1 .. l - 1] else: ""
            var label = rawLabel.strip()
            if label == "": label = alt
            let key = normalizeRefLabel(label)
            if refs.hasKey(key):
              let info = refs[key]
              result.add "<img src='" & escapeAttr(info.url) & "' alt='" & escapeAttr(alt) & "'"
              if info.title.len > 0: result.add " title='" & escapeAttr(info.title) & "'"
              result.add " />"
              i = l + 1
              continue
        let key = normalizeRefLabel(alt)
        if refs.hasKey(key):
          let info = refs[key]
          result.add "<img src='" & escapeAttr(info.url) & "' alt='" & escapeAttr(alt) & "'"
          if info.title.len > 0: result.add " title='" & escapeAttr(info.title) & "'"
          result.add " />"
          i = j + 1
          continue
      result.add "!"
      i += 1
      continue
    if text[i] == '[' and i + 1 < n and text[i + 1] == '^':
      let j = findMatchingBracket(text, i)
      if j >= 0 and j > i + 2:
        let label = text[i + 2 .. j - 1]
        result.add "<sup><a href='#fn-" & escapeAttr(label) & "'>" & escapeHtml(label) & "</a></sup>"
        i = j + 1
        continue
    if text[i] == '[':
      let j = findMatchingBracket(text, i)
      if j >= 0:
        let linkText = if j > i + 1: text[i + 1 .. j - 1] else: ""
        var k = j + 1
        if k < n and text[k] == '(':
          let l = findClosingParen(text, k)
          if l >= 0:
            let destText = if l > k + 1: text[k + 1 .. l - 1] else: ""
            let (url, title) = parseDestination(destText)
            result.add "<a href='" & escapeAttr(url) & "'"
            if title.len > 0: result.add " title='" & escapeAttr(title) & "'"
            result.add ">" & parseInline(linkText, refs) & "</a>"
            i = l + 1
            continue
        elif k < n and text[k] == '[':
          let l = findMatchingBracket(text, k)
          if l >= 0:
            let rawLabel = if l > k + 1: text[k + 1 .. l - 1] else: ""
            var label = rawLabel.strip()
            if label == "": label = linkText
            let key = normalizeRefLabel(label)
            if refs.hasKey(key):
              let info = refs[key]
              result.add "<a href='" & escapeAttr(info.url) & "'"
              if info.title.len > 0: result.add " title='" & escapeAttr(info.title) & "'"
              result.add ">" & parseInline(linkText, refs) & "</a>"
              i = l + 1
              continue
        if k >= n or (k < n and text[k] notin ['(', '[']):
          let key = normalizeRefLabel(linkText.strip())
          if refs.hasKey(key):
            let info = refs[key]
            result.add "<a href='" & escapeAttr(info.url) & "'"
            if info.title.len > 0: result.add " title='" & escapeAttr(info.title) & "'"
            result.add ">" & parseInline(linkText, refs) & "</a>"
            i = j + 1
            continue
      result.add "["
      i += 1
      continue
    if text[i] == '*' and i + 1 < n and text[i + 1] == '*':
      var j = i + 2
      while j + 1 < n and not (text[j] == '*' and text[j + 1] == '*'): j += 1
      if j + 1 < n and j > i + 2:
        result.add "<strong>" & parseInline(text[i + 2 .. j - 1], refs) & "</strong>"
        i = j + 2
        continue
    if text[i] == '*':
      var j = i + 1
      while j < n and text[j] != '*': j += 1
      if j < n and j > i + 1:
        result.add "<em>" & parseInline(text[i + 1 .. j - 1], refs) & "</em>"
        i = j + 1
        continue
    if text[i] == '_':
      var j = i + 1
      while j < n and text[j] != '_': j += 1
      if j < n and j > i + 1:
        result.add "<em>" & parseInline(text[i + 1 .. j - 1], refs) & "</em>"
        i = j + 1
        continue
    if text[i] == '~' and i + 1 < n and text[i + 1] == '~':
      var j = i + 2
      while j + 1 < n and not (text[j] == '~' and text[j + 1] == '~'): j += 1
      if j + 1 < n and j > i + 2:
        result.add "<del>" & parseInline(text[i + 2 .. j - 1], refs) & "</del>"
        i = j + 2
        continue
    if text[i] == '$':
      if i + 1 < n and text[i + 1] == '$':
        var j = i + 2
        while j + 1 < n and not (text[j] == '$' and text[j + 1] == '$'): j += 1
        if j + 1 < n and j > i + 2:
          result.add "<div class='math-display'>" & escapeHtml(text[i + 2 .. j - 1]) & "</div>"
          i = j + 2
          continue
      else:
        var j = i + 1
        while j < n and text[j] != '$': j += 1
        if j < n and j > i + 1:
          result.add "<span class='math-inline'>" & escapeHtml(text[i + 1 .. j - 1]) & "</span>"
          i = j + 1
          continue
    if text[i] == '<' and i + 3 < n and text[i .. i + 3] == "<!--":
      let j = text.find("-->", i)
      if j >= 0:
        i = j + 3
        continue
    if text[i] == '\n':
      if i >= 2 and text[i - 1] == ' ' and text[i - 2] == ' ':
        while result.len > 0 and result[^1] == ' ':
          setLen(result, result.len - 1)
        result.add "<br />"
      else:
        result.add " "
      i += 1
      continue
    result.add escapeHtml($text[i])
    i += 1

proc isBlockStart(t: string, lines: seq[string], i: int): bool =
  if t == "": return true
  if leadingIndent(lines[i]) > 3: return false
  if t.startsWith("#"):
    var level = 0
    while level < t.len and level < 6 and t[level] == '#': level += 1
    if level >= 1 and (level == t.len or t[level].isSpaceAscii()): return true
  if t.startsWith(">"): return true
  if t.startsWith("```") or t.startsWith("~~~"): return true
  if isHr(t): return true
  if isListItem(t): return true
  if t.startsWith("$$"): return true
  if isRefDef(t): return true
  if i + 1 < lines.len and isTableSep(lines[i + 1].strip()): return true
  return false

proc parse*(p: Parser, md: string): string =
  let lines = md.splitLines()
  p.refs = collectRefs(lines)

  var footnoteDefs = initOrderedTable[string, string]()
  var inFence = false
  var fenceChar = ' '
  var fenceLen = 0
  for line in lines:
    let t = line.strip()
    let indent = leadingIndent(line)
    if inFence:
      var closeLen = 0
      while closeLen < t.len and t[closeLen] == fenceChar:
        closeLen += 1
      if closeLen >= fenceLen and indent <= 3:
        let rest = if closeLen < t.len: t[closeLen .. ^1].strip() else: ""
        if rest == "":
          inFence = false
      continue
    if indent <= 3 and (t.startsWith("```") or t.startsWith("~~~")):
      inFence = true
      fenceChar = t[0]
      fenceLen = 0
      while fenceLen < t.len and t[fenceLen] == fenceChar:
        fenceLen += 1
      continue
    if not t.startsWith("[^"): continue
    if indent > 3: continue
    let close = findMatchingBracket(t, 0)
    if close < 3: continue
    if close + 1 >= t.len or t[close + 1] != ':': continue
    let label = t[2 .. close - 1]
    let text = if close + 2 < t.len: t[close + 2 .. ^1].strip() else: ""

    if not footnoteDefs.hasKey(label):
      footnoteDefs[label] = text

  var i = 0
  let n = lines.len
  var outBlocks: seq[string] = @[]

  while i < n:
    let line = lines[i]
    let trimmed = line.strip()
    if trimmed == "":
      i += 1
      continue
    let blockIndent = leadingIndent(line)
    if blockIndent <= 3 and isRefDef(trimmed):
      i += 1
      continue
    if blockIndent <= 3 and trimmed.startsWith("<!--"):
      let endPos = trimmed.find("-->")
      if endPos >= 0:
        let afterComment = if endPos + 3 < trimmed.len: trimmed[endPos + 3 .. ^1].strip() else: ""
        if afterComment == "":
          i += 1
          continue
      else:
        var j = i
        while j < n and not lines[j].contains("-->"):
          j += 1
        if j < n:
          i = j + 1
        else:
          i = n
        continue
    if blockIndent <= 3 and trimmed.startsWith("[^") and trimmed.contains("]:"):
      let close = findMatchingBracket(trimmed, 0)
      if close >= 3 and close + 1 < trimmed.len and trimmed[close + 1] == ':':
        i += 1
        continue
    if blockIndent <= 3 and trimmed.startsWith("#"):
      var level = 0
      while level < trimmed.len and level < 6 and trimmed[level] == '#': level += 1
      if level >= 1 and (level == trimmed.len or trimmed[level].isSpaceAscii()):
        var headerText = if level < trimmed.len: trimmed[level .. ^1].strip() else: ""
        var k = headerText.len - 1
        while k >= 0 and headerText[k] == ' ': k -= 1
        let hashEnd = k
        while k >= 0 and headerText[k] == '#': k -= 1
        if hashEnd >= 0 and k < hashEnd and (k < 0 or headerText[k].isSpaceAscii()):
          if k >= 0:
            headerText = headerText[0 .. k].strip()
          else:
            headerText = ""
        let id = slugify(headerText)
        outBlocks.add "<h" & $level & " id='" & id & "'>" & parseInline(headerText, p.refs) & "</h" & $level & ">"
        i += 1
        continue
    if blockIndent <= 3 and (trimmed.startsWith("```") or trimmed.startsWith("~~~")):
      let fenceChar = trimmed[0]
      var fenceLen = 0
      while fenceLen < trimmed.len and trimmed[fenceLen] == fenceChar:
        fenceLen += 1
      i += 1
      var codeLines: seq[string] = @[]
      while i < n:
        let ct = lines[i].strip()
        let closeIndent = leadingIndent(lines[i])
        var closeLen = 0
        while closeLen < ct.len and ct[closeLen] == fenceChar:
          closeLen += 1
        if closeLen >= fenceLen and closeIndent <= 3:
          let rest = if closeLen < ct.len: ct[closeLen .. ^1].strip() else: ""
          if rest == "":
            break
        codeLines.add stripIndent(lines[i], blockIndent)
        i += 1
      if i < n:
        i += 1
      outBlocks.add "<pre><code>" & escapeHtml(codeLines.join("\n")) & "</code></pre>"
      continue
    if blockIndent <= 3 and isHr(trimmed):
      outBlocks.add "<hr />"
      i += 1
      continue
    if blockIndent <= 3 and trimmed.startsWith(">"):
      var bqLines: seq[string] = @[]
      var lastBqHardBreak = false
      while i < n and lines[i].strip().startsWith(">"):
        let rawLine = lines[i]
        let bq = rawLine.strip()
        let trailingTwoSpaces = rawLine.len >= 2 and rawLine[^1] == ' ' and rawLine[^2] == ' '
        if bq == ">":
          if trailingTwoSpaces:
            bqLines.add "  "
            lastBqHardBreak = true
          else:
            bqLines.add ""
            lastBqHardBreak = false
        else:
          let inner = bq[1 .. ^1]
          var text = inner.strip()
          var trailingBackslashCount = 0
          var bsIdx = rawLine.len - 1
          while bsIdx >= 0 and rawLine[bsIdx] == '\\':
            trailingBackslashCount += 1
            bsIdx -= 1
          let trailingBackslash = trailingBackslashCount > 0 and (trailingBackslashCount mod 2 == 1)
          if trailingTwoSpaces:
            text = text & "  "
            lastBqHardBreak = true
          elif trailingBackslash:
            lastBqHardBreak = true
          else:
            lastBqHardBreak = false
            if text.len > 0 and text[^1] == '\\' and rawLine.len > 0 and rawLine[^1].isSpaceAscii():
              text.add ' '
          bqLines.add text
        i += 1
      if lastBqHardBreak and bqLines.len > 0:
        bqLines[^1] = bqLines[^1] & "\n"
      outBlocks.add "<blockquote class='md-blockquote'>" & parseInline(bqLines.join("\n"), p.refs) & "</blockquote>"
      continue
    if blockIndent <= 3 and trimmed.startsWith("$$") and trimmed.endsWith("$$") and trimmed.len > 4:
      outBlocks.add "<div class='math-display'>" & escapeHtml(trimmed[2 .. ^3]) & "</div>"
      i += 1
      continue
    if blockIndent <= 3 and trimmed.startsWith("$$"):
      var closeIdx = -1
      for j in i + 1 ..< n:
        if lines[j].strip().startsWith("$$"):
          closeIdx = j
          break
      if closeIdx < 0:
        outBlocks.add "<p>" & parseInline(trimmed, p.refs) & "</p>"
        i += 1
        continue
      var mathLines: seq[string] = @[]
      if trimmed.len > 2:
        let openContent = trimmed[2 .. ^1]
        if openContent.strip().len > 0:
          mathLines.add openContent
      for j in i + 1 ..< closeIdx:
        mathLines.add lines[j]
      let closeLine = lines[closeIdx].strip()
      if closeLine.len > 2:
        var c = closeLine
        if c.startsWith("$$"): c = c[2 .. ^1]
        if c.endsWith("$$") and c.len >= 2: c = c[0 .. ^3]
        if c.strip().len > 0:
          mathLines.add c
      i = closeIdx + 1
      outBlocks.add "<div class='math-display'>" & escapeHtml(mathLines.join("\n")) & "</div>"
      continue
    if blockIndent <= 3 and i + 1 < n and isTableSep(lines[i + 1].strip()):
      let (html, newI) = parseTable(lines, i, p.refs)
      outBlocks.add html
      i = newI
      continue
    if blockIndent <= 3 and isListItem(trimmed):
      var ordered = isOrderedItem(trimmed)
      var orderedDelim = if ordered: orderedDelimiter(trimmed) else: '\0'
      var bulletMarker = if ordered: '\0' else: (if trimmed.len > 0: trimmed[0] else: '\0')
      var items: seq[string] = @[]
      while true:
        if i >= n: break
        let rawItemLine = lines[i]
        let itemLine = rawItemLine.strip()
        if not isListItem(itemLine): break
        if isOrderedItem(itemLine) != ordered: break
        if ordered and orderedDelimiter(itemLine) != orderedDelim: break
        if not ordered and (itemLine.len == 0 or itemLine[0] != bulletMarker): break
        let t = itemLine
        let rawContent = stripListMarker(t)
        var content = rawContent.strip()
        let trailingTwoSpaces = rawItemLine.len >= 2 and rawItemLine[^1] == ' ' and rawItemLine[^2] == ' '
        var trailingBackslashCount = 0
        var bsIdx = rawItemLine.len - 1
        while bsIdx >= 0 and rawItemLine[bsIdx] == '\\':
          trailingBackslashCount += 1
          bsIdx -= 1
        let trailingBackslash = trailingBackslashCount > 0 and (trailingBackslashCount mod 2 == 1)
        if trailingTwoSpaces:
          content = content & "  \n"
        elif trailingBackslash:
          content = content & "\n"
        else:
          if content.len > 0 and content[^1] == '\\' and rawItemLine.len > 0 and rawItemLine[^1].isSpaceAscii():
            content.add ' '
        var itemHtml = ""
        if content.startsWith("[ ] ") or content.startsWith("[x] ") or content.startsWith("[X] "):
          let rest = content[4 .. ^1]
          if content.startsWith("[ ] "):
            itemHtml = "<input type='checkbox' disabled /> " & parseInline(rest, p.refs)
          else:
            itemHtml = "<input type='checkbox' checked disabled /> " & parseInline(rest, p.refs)
        else:
          itemHtml = parseInline(content, p.refs)
        items.add itemHtml
        i += 1
      var tag = if ordered: "ol" else: "ul"
      var html = "<" & tag & ">\n"
      for it in items:
        html.add "<li>" & it & "</li>\n"
      html.add "</" & tag & ">"
      outBlocks.add html
      continue
    if leadingIndent(line) >= 4:
      var codeLines: seq[string] = @[]
      while i < n:
        if leadingIndent(lines[i]) >= 4:
          codeLines.add stripIndent(lines[i])
          i += 1
        elif lines[i].strip() == "":
          var j = i + 1
          while j < n and lines[j].strip() == "":
            j += 1
          if j < n and leadingIndent(lines[j]) >= 4:
            codeLines.add ""
            i += 1
          else:
            break
        else:
          break
      outBlocks.add "<pre><code>" & escapeHtml(codeLines.join("\n")) & "</code></pre>"
      continue
    var paraLines: seq[string] = @[]
    var lastParaHardBreak = false
    while i < n and lines[i].strip() != "" and not isBlockStart(lines[i].strip(), lines, i):
      if leadingIndent(lines[i]) <= 3 and isRefDef(lines[i].strip()):
        i += 1
        continue
      let rawPara = lines[i]
      var textLine = rawPara.strip()
      let trailingTwoSpaces = rawPara.len >= 2 and rawPara[^1] == ' ' and rawPara[^2] == ' '
      var trailingBackslashCount = 0
      var bsIdx = rawPara.len - 1
      while bsIdx >= 0 and rawPara[bsIdx] == '\\':
        trailingBackslashCount += 1
        bsIdx -= 1
      let trailingBackslash = trailingBackslashCount > 0 and (trailingBackslashCount mod 2 == 1)
      if trailingTwoSpaces:
        textLine = textLine & "  "
        lastParaHardBreak = true
      elif trailingBackslash:
        lastParaHardBreak = true
      else:
        lastParaHardBreak = false
        if textLine.len > 0 and textLine[^1] == '\\' and rawPara.len > 0 and rawPara[^1].isSpaceAscii():
          textLine.add ' '
      paraLines.add textLine
      i += 1
    if paraLines.len > 0:
      if lastParaHardBreak:
        paraLines[^1] = paraLines[^1] & "\n"
      outBlocks.add "<p>" & parseInline(paraLines.join("\n"), p.refs) & "</p>"
    continue

  if outBlocks.len > 0:
    let last = outBlocks[^1]
    if last.startsWith("<ul>") or last.startsWith("<ol>"):
      outBlocks[^1] = last.replace("\n</ul>", "</ul>").replace("\n</ol>", "</ol>")

  var html = outBlocks.join("\n")

  if footnoteDefs.len > 0:
    var fnHtml = "<div class='md-footnote'>\n<ol>\n"
    for label, text in footnoteDefs:
      fnHtml.add "<li id='fn-" & escapeAttr(label) & "'>" & parseInline(text, p.refs) & "</li>\n"
    fnHtml.add "</ol>\n</div>"
    html.add "\n" & fnHtml

  for plugin in p.plugins:
    html = plugin(html)

  return html
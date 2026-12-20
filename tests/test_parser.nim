import unittest
import parser

suite "clippy markdown parser":
  test "header":
    let p = newParser()
    check p.parse("# Hello") == "<h1 id='hello'>Hello</h1>"

  test "paragraph":
    let p = newParser()
    check p.parse("Hello world") == "<p>Hello world</p>"

  test "bold and italic":
    let p = newParser()
    check p.parse("This is **bold** and *italic*") == "<p>This is <strong>bold</strong> and <em>italic</em></p>"

  test "inline code escapes html":
    let p = newParser()
    check p.parse("`<b>`") == "<p><code style='background: #f4f4f4; padding: 2px 4px; border-radius: 3px;'>&lt;b&gt;</code></p>"

  test "fenced code block":
    let p = newParser()
    let html = p.parse("```\n<b>\n```")
    check html.contains("<pre><code")
    check html.contains("&lt;b&gt;")

  test "table rows are not wrapped in paragraphs":
    let p = newParser()
    let md = "| a | b |\n| --- | :---: |\n| 1 | 2 |"
    let html = p.parse(md)
    check html.contains("<table")
    check html.contains("text-align: center;")
    check not html.contains("<p>  <tr")

  test "table final row without trailing newline":
    let p = newParser()
    let md = "| a | b |\n| --- | :---: |\n| 1 | 2 |"
    let html = p.parse(md)
    check html.contains("<td style='padding: 8px; border: 1px solid #ddd; text-align: left;'>1</td>")

  test "internal link":
    let p = newParser()
    check p.parse("[x](#sec)") == "<p><a href='#sec'>x</a></p>"

  test "escaped characters":
    let p = newParser()
    check p.parse("\\*star\\*") == "<p>*star*</p>"

  test "escaped dollar does not become math":
    let p = newParser()
    check p.parse("\\$5") == "<p>$5</p>"

  test "escaped backslash":
    let p = newParser()
    check p.parse("\\\\") == "<p>\\</p>"

  test "escaped html-special characters":
    let p = newParser()
    check p.parse("\\<") == "<p>&lt;</p>"
    check p.parse("\\>") == "<p>&gt;</p>"
    check p.parse("\\&") == "<p>&amp;</p>"

  test "plugin":
    var p = newParser()
    p.addPlugin(proc(s: string): string = s.replace("TODO:", "DONE:"))
    check p.parse("TODO:") == "<p>DONE:</p>"

  test "separate lists are not merged":
    let p = newParser()
    let html = p.parse("* a\n\n* b")
    check html.contains("<ul\n<li>a</li>\n</ul>")
    check html.contains("<ul\n<li>b</li></ul>")

  test "shorthand reference link":
    let p = newParser()
    let html = p.parse("[x][]\n\n[x]: /url")
    check html.contains("<a href='/url'>x</a>")

  test "collapsed reference link":
    let p = newParser()
    let html = p.parse("[x]\n\n[x]: /url")
    check html.contains("<a href='/url'>x</a>")

  test "checked task list accepts uppercase x":
    let p = newParser()
    let html = p.parse("* [X] done")
    check html.contains("<input type='checkbox' checked disabled /> done")

  test "html comments are removed":
    let p = newParser()
    check p.parse("Hello <!-- comment --> world") == "<p>Hello  world</p>"

  test "reference image":
    let p = newParser()
    let html = p.parse("![x][y]\n\n[y]: /img")
    check html.contains("<img src='/img' alt='x' />")

  test "collapsed reference image":
    let p = newParser()
    let html = p.parse("![x]\n\n[x]: /img")
    check html.contains("<img src='/img' alt='x' />")

  test "case-insensitive reference label":
    let p = newParser()
    let html = p.parse("[x]\n\n[X]: /url")
    check html.contains("<a href='/url'>x</a>")

  test "empty reference destination":
    let p = newParser()
    let html = p.parse("[x]\n\n[x]:")
    check html.contains("<a href=''>x</a>")

  test "reference definition with title only":
    let p = newParser()
    let html = p.parse("[x]\n\n[x]: \"title\"")
    check html.contains("<a href='' title='title'>x</a>")

  test "first reference definition wins":
    let p = newParser()
    let html = p.parse("[x]\n\n[x]: /first\n[x]: /second")
    check html.contains("<a href='/first'>x</a>")
    check not html.contains("/second")

  test "nested brackets in reference label":
    let p = newParser()
    let html = p.parse("[a [b]]\n\n[a [b]]: /url")
    check html.contains("<a href='/url'>a [b]</a>")

  test "empty emphasis delimiter runs are literal":
    let p = newParser()
    check p.parse("****") == "<p>****</p>"
    check p.parse("~~~~") == "<p>~~~~</p>"

  test "empty math delimiter runs are literal":
    let p = newParser()
    check p.parse("$$") == "<p>$$</p>"

  test "indented code block keeps blank lines":
    let p = newParser()
    let html = p.parse("    line 1\n\n    line 2")
    check html == "<pre><code>line 1\n\nline 2</code></pre>"

  test "indented code does not interrupt paragraph":
    let p = newParser()
    check p.parse("foo\n    bar") == "<p>foo bar</p>"

  test "indented heading is code":
    let p = newParser()
    check p.parse("    # foo") == "<pre><code># foo</code></pre>"

  test "indented list is code":
    let p = newParser()
    check p.parse("    - foo") == "<pre><code>- foo</code></pre>"

  test "tab-indented code":
    let p = newParser()
    check p.parse("\tfoo") == "<pre><code>foo</code></pre>"

  test "mixed tab and space indented code":
    let p = newParser()
    check p.parse("   \tfoo") == "<pre><code>foo</code></pre>"

  test "mixed indented code preserves blank lines":
    let p = newParser()
    let html = p.parse("    line 1\n\n   \tline 2")
    check html == "<pre><code>line 1\n\nline 2</code></pre>"

  test "indented fenced code block strips common indentation":
    let p = newParser()
    check p.parse("  ```\n  code\n  ```") == "<pre><code>code</code></pre>"

  test "parenthesized title supports balanced parentheses":
    let p = newParser()
    let html = p.parse("[x](/url (title (nested)))")
    check html.contains("title='title (nested)'")

  test "reference definition title supports balanced parentheses":
    let p = newParser()
    let html = p.parse("[x]\n\n[x]: /url (title (nested))")
    check html.contains("title='title (nested)'")

  test "angle bracket destination requires whitespace before title":
    let p = newParser()
    let html = p.parse("[x](<url> \"title\")")
    check html.contains("title='title'")
    let html2 = p.parse("[x](<url>\"title\")")
    check not html2.contains("title='")
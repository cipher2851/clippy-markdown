import unittest
import parser

suite "clippy markdown parser":
  test "heading":
    check newParser().parse("# Hello") == "<h1 id='hello'>Hello</h1>"

  test "hard line break in paragraph":
    check newParser().parse("Hello  \nWorld") == "<p>Hello<br />World</p>"

  test "hard line break spacing removed":
    check newParser().parse("Hello   \nWorld").contains("Hello<br />World")

  test "hard line break at end of paragraph":
    check newParser().parse("Hello  ").contains("<br />")

  test "hard line break preserved in list item":
    check newParser().parse("- item  \n").contains("<br />")

  test "hard line break in blockquote":
    check newParser().parse("> item  ").contains("<br />")

  test "backslash hard line break in paragraph":
    check newParser().parse("Hello\\" & "\n" & "World").contains("<br />")

  test "backslash hard line break in list item":
    check newParser().parse("- item\\" & "\n").contains("<br />")

  test "backslash hard line break in blockquote":
    check newParser().parse("> item\\" & "\n").contains("<br />")

  test "escaped backslash does not create hard line break":
    check not newParser().parse("Hello\\\\" & "\n" & "World").contains("<br />")

  test "backslash with trailing space is not a hard break":
    check not newParser().parse("Hello\\ " & "\n" & "World").contains("<br />")

  test "inline link":
    check newParser().parse("[x](https://example.com)").contains("<a href='https://example.com'>x</a>")
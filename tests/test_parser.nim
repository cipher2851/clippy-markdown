import unittest
import parser

suite "clippy markdown parser":
  test "heading":
    check newParser().parse("# Hello") == "<h1 id='hello'>Hello</h1>"

  test "hard line break in paragraph":
    check newParser().parse("Hello  \nWorld") == "<p>Hello<br />World</p>"

  test "hard line break preserved in list item":
    check newParser().parse("- item  \n").contains("<br />")

  test "inline link":
    check newParser().parse("[x](https://example.com)").contains("<a href='https://example.com'>x</a>")
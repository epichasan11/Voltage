#!/usr/bin/env python3
"""Conservative Luau/Lua syntax check for VoltageBridge.

It tokenizes comments, strings and long brackets and validates delimiter and
block balance. It never tries to be a full Luau parser: it only rejects code
that is certainly broken, so valid snippets are not blocked.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import List, Optional, Tuple


@dataclass
class SyntaxIssue:
    message: str
    line: int
    column: int

    def as_dict(self) -> dict:
        return {"message": self.message, "line": self.line, "column": self.column}


class _Scanner:
    def __init__(self, source: str) -> None:
        self.source = source
        self.length = len(source)
        self.index = 0
        self.line = 1
        self.column = 1

    def error(self, message: str) -> SyntaxIssue:
        return SyntaxIssue(message, self.line, self.column)

    def peek(self, offset: int = 0) -> str:
        position = self.index + offset
        if position >= self.length:
            return ""
        return self.source[position]

    def advance(self, count: int = 1) -> str:
        text = self.source[self.index:self.index + count]
        for character in text:
            if character == "\n":
                self.line += 1
                self.column = 1
            else:
                self.column += 1
        self.index += count
        return text

    def long_bracket_level(self, position: Optional[int] = None) -> int:
        """Return level for a long bracket ``[=*[`` at position, else -1."""
        if position is None:
            position = self.index
        if position >= self.length or self.source[position] != "[":
            return -1
        cursor = position + 1
        level = 0
        while cursor < self.length and self.source[cursor] == "=":
            level += 1
            cursor += 1
        if cursor < self.length and self.source[cursor] == "[":
            return level
        return -1

    def skip_long_bracket(self, level: int) -> Optional[SyntaxIssue]:
        start_line, start_column = self.line, self.column
        self.advance(level + 2)  # [==[
        closing = "]" + "=" * level + "]"
        end = self.source.find(closing, self.index)
        if end < 0:
            return SyntaxIssue("Nicht geschlossener Langstring/Kommentar", start_line, start_column)
        self.advance(end - self.index + len(closing))
        return None

    def skip_short_string(self, quote: str) -> Optional[SyntaxIssue]:
        start_line, start_column = self.line, self.column
        self.advance(1)
        while self.index < self.length:
            character = self.peek()
            if character == "\\":
                self.advance(2 if self.peek(1) not in ("\r", "\n") else 1)
                if self.peek() in ("\r", "\n"):
                    self.advance(1)
                continue
            if character == quote:
                self.advance(1)
                return None
            if character in ("\n", "\r"):
                return SyntaxIssue("Nicht geschlossener String", start_line, start_column)
            self.advance(1)
        return SyntaxIssue("Nicht geschlossener String", start_line, start_column)

    def tokens(self) -> Tuple[List[Tuple[str, int, int]], Optional[SyntaxIssue]]:
        result: List[Tuple[str, int, int]] = []
        while self.index < self.length:
            character = self.peek()
            line, column = self.line, self.column
            if character in " \t\r\n\f\v":
                self.advance(1)
                continue
            if character == "-" and self.peek(1) == "-":
                self.advance(2)
                level = self.long_bracket_level()
                if level >= 0:
                    issue = self.skip_long_bracket(level)
                    if issue:
                        return result, issue
                else:
                    while self.index < self.length and self.peek() not in ("\n", "\r"):
                        self.advance(1)
                continue
            if character in ('"', "'"):
                issue = self.skip_short_string(character)
                if issue:
                    return result, issue
                continue
            if character == "`":
                issue = self.skip_short_string("`")
                if issue:
                    return result, issue
                continue
            if character == "[":
                level = self.long_bracket_level()
                if level >= 0:
                    issue = self.skip_long_bracket(level)
                    if issue:
                        return result, issue
                    continue
            if character.isalpha() or character == "_":
                start = self.index
                while self.index < self.length and (self.peek().isalnum() or self.peek() == "_"):
                    self.advance(1)
                result.append((self.source[start:self.index], line, column))
                continue
            if character.isdigit():
                start = self.index
                while self.index < self.length and (self.peek().isalnum() or self.peek() in "._"):
                    self.advance(1)
                result.append(("<number>", line, column))
                continue
            if character in "()[]{}":
                result.append((character, line, column))
                self.advance(1)
                continue
            # Skip operators and punctuation; only their raw presence matters.
            self.advance(1)
        return result, None


_DELIMITER_PAIRS = {")": "(", "]": "[", "}": "{"""}
_BLOCK_OPENERS = {"function", "if", "do", "repeat"}
_BLOCK_CLOSERS = {"end", "until"}


def check_syntax(source: str) -> Optional[SyntaxIssue]:
    """Return a SyntaxIssue for certain syntax errors, else None."""
    if not isinstance(source, str):
        return SyntaxIssue("Quelltext ist kein Text", 1, 1)
    if "\x00" in source:
        return SyntaxIssue("Quelltext enthält Null-Bytes", 1, 1)
    scanner = _Scanner(source)
    tokens, issue = scanner.tokens()
    if issue:
        return issue

    delimiters: List[Tuple[str, int, int]] = []
    blocks: List[Tuple[str, int, int]] = []
    for text, line, column in tokens:
        if text in "([{":
            delimiters.append((text, line, column))
        elif text in ")]}":
            if not delimiters:
                return SyntaxIssue("Unerwartetes '%s'" % text, line, column)
            opener, open_line, open_column = delimiters.pop()
            if opener != _DELIMITER_PAIRS[text]:
                return SyntaxIssue(
                    "'%s' passt nicht zu '%s' aus Zeile %d" % (text, opener, open_line),
                    line,
                    column,
                )
        elif text in _BLOCK_OPENERS:
            blocks.append((text, line, column))
        elif text in _BLOCK_CLOSERS:
            if not blocks:
                return SyntaxIssue("Unerwartetes '%s' ohne offenen Block" % text, line, column)
            opener, open_line, _ = blocks.pop()
            if text == "until" and opener != "repeat":
                return SyntaxIssue("'until' ohne 'repeat' (offen: '%s' aus Zeile %d)" % (opener, open_line), line, column)
            if text == "end" and opener == "repeat":
                return SyntaxIssue("'repeat' aus Zeile %d muss mit 'until' geschlossen werden" % open_line, line, column)

    if delimiters:
        opener, line, column = delimiters[-1]
        return SyntaxIssue("Nicht geschlossenes '%s'" % opener, line, column)
    if blocks:
        opener, line, column = blocks[-1]
        closer = "until" if opener == "repeat" else "end"
        return SyntaxIssue("Block '%s' nicht mit '%s' geschlossen" % (opener, closer), line, column)
    return None

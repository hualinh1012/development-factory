"""Markdown → Jira wiki markup, for the subset factory comments and agents write: headings, bold,
italic, inline and fenced code, nested bullet and numbered lists, quotes, links, tables, rules.

Jira's REST v2 reads comment and description bodies as wiki markup, so Markdown sent as-is shows its
stars and backticks. Factory markers (`<!-- factory:… -->`) pass through unchanged.
"""
import re

_MARKER = re.compile(r"<!--\s*factory:.*?-->", re.S)
_FENCE = re.compile(r"^(\s*)(```|~~~)\s*([\w+-]*)\s*$")
_LIST = re.compile(r"^(\s*)([-*+]|\d+[.)])\s+(.*)$")
_HEAD = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
_TABLE_SEP = re.compile(r"^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$")


def convert(md):
    if not md:
        return md
    keep = []

    def stash(s):
        keep.append(s)
        return f"\x00{len(keep) - 1}\x00"

    out, lines, i = [], md.replace("\r\n", "\n").split("\n"), 0
    stack = []      # list nesting: [(indent, '*' or '#')]
    while i < len(lines):
        line = lines[i]
        f = _FENCE.match(line)
        if f:
            j = i + 1
            while j < len(lines) and not lines[j].strip().startswith(f.group(2)):
                j += 1
            lang = f.group(3)
            out.append(stash(("{code:" + lang + "}" if lang else "{code}") + "\n"
                             + "\n".join(lines[i + 1:j]) + "\n{code}"))
            stack, i = [], j + 1
            continue
        if line.lstrip().startswith(">"):
            block = []
            while i < len(lines) and lines[i].lstrip().startswith(">"):
                block.append(re.sub(r"^\s*>\s?", "", lines[i]))
                i += 1
            out.append("{quote}\n" + convert("\n".join(block)) + "\n{quote}")
            stack = []
            continue
        if "|" in line and i + 1 < len(lines) and _TABLE_SEP.match(lines[i + 1]):
            out.append("||" + "||".join(_inline(c, stash) for c in _cells(line)) + "||")
            i += 2
            while i < len(lines) and lines[i].strip().startswith("|"):
                out.append("|" + "|".join(_inline(c, stash) for c in _cells(lines[i])) + "|")
                i += 1
            stack = []
            continue
        h = _HEAD.match(line)
        li = _LIST.match(line)
        if h:
            out.append(f"h{len(h.group(1))}. {_inline(h.group(2), stash)}")
            stack = []
        elif li:
            ind, kind = len(li.group(1).expandtabs(4)), "#" if li.group(2)[0].isdigit() else "*"
            while stack and ind < stack[-1][0]:
                stack.pop()
            if stack and ind == stack[-1][0]:
                stack[-1] = (ind, kind)
            else:
                stack.append((ind, kind))
            out.append("".join(k for _, k in stack) + " " + _inline(li.group(3), stash))
        elif re.fullmatch(r"\s*([-*_])(\s*\1){2,}\s*", line):
            out.append("----")
            stack = []
        else:
            if line.strip() == "":
                stack = []
            elif stack and line.startswith(" "):
                out[-1] += " " + _inline(line.strip(), stash)   # a list item's wrapped line
                i += 1
                continue
            out.append(_inline(line.rstrip(), stash))
        i += 1
    text = "\n".join(out)
    return re.sub(r"\x00(\d+)\x00", lambda m: keep[int(m.group(1))], text)


def _cells(row):
    row = row.strip()
    row = row[1:] if row.startswith("|") else row
    row = row[:-1] if row.endswith("|") else row
    return [c.strip() or " " for c in row.split("|")]


def _inline(s, stash):
    s = _MARKER.sub(lambda m: stash(m.group(0)), s)
    s = re.sub(r"`([^`]+)`", lambda m: stash("{{" + m.group(1).replace("{", "\\{").replace("}", "\\}") + "}}"), s)
    s = re.sub(r"!\[([^\]]*)\]\(([^)\s]+)\)", lambda m: stash(f"!{m.group(2)}!"), s)
    s = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: stash(f"[{_inline(m.group(1), stash)}|{m.group(2)}]"), s)
    s = re.sub(r"<(https?://[^>\s]+)>", lambda m: stash(f"[{m.group(1)}]"), s)
    s = re.sub(r"https?://[^\s)\]|]+", lambda m: stash(m.group(0)), s)
    s = s.replace("{", "\\{").replace("[", "\\[")
    s = re.sub(r"(\*\*|__)(?=\S)(.+?)(?<=\S)\1", lambda m: "\x01" + m.group(2) + "\x01", s)
    s = re.sub(r"(?<![\w*])\*(?=\S)([^*]+?)(?<=\S)\*(?![\w*])", r"_\1_", s)
    s = re.sub(r"~~(?=\S)(.+?)(?<=\S)~~", r"-\1-", s)
    return s.replace("\x01", "*")

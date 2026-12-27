import re
import sys
from graphlib import CycleError, TopologicalSorter
from pathlib import Path

HEADING = re.compile(r" {0,3}##\s+(.+?)(?:\s+#+)?")
MILESTONES = re.compile(r"^\s*##[ \t]*Milestones\b", re.M)
ID = r"M[1-9][0-9]*"
ITEM = re.compile(rf"- \[([ xX])\] ({ID}) (\S.*)")
AFTER = re.compile(rf" \(after: ({ID}(?:, {ID})*)\)$")


def lines(content):
    fence = None
    for raw in content.splitlines():
        line = raw.rstrip()
        if fence:
            if re.fullmatch(fence, line):
                fence = None
        elif match := re.fullmatch(r" {0,3}(?:(`{3,})[^`]*|(~{3,}).*)", line):
            marker = match[1] or match[2]
            fence = rf" {{0,3}}{marker[0]}{{{len(marker)},}}"
        elif line and not re.fullmatch(r"<!--.*?-->", line.lstrip()):
            yield line
    if fence:
        raise ValueError("unclosed code fence")


def sections(path):
    result = {"Goal": [], "Milestones": []}
    content = path.read_text(encoding="utf-8-sig")
    if not MILESTONES.search(content):
        return result
    current = None
    for line in lines(content):
        match = HEADING.fullmatch(line)
        if MILESTONES.match(line) and (not match or match[1] != "Milestones"):
            raise ValueError("invalid Milestones heading")
        if match:
            name = match[1]
            current = None
            if name in result:
                current = []
                result[name].append(current)
        elif current is not None:
            current.append(line)
    return result


def check_items(items):
    graph = {}
    pending = []
    for line in items:
        match = ITEM.fullmatch(line)
        if not match or "<!--" in line:
            raise ValueError("invalid milestone row")
        mark, key, text = match.groups()
        if key in graph:
            raise ValueError(f"duplicate {key}")
        deps = []
        if suffix := AFTER.search(text):
            deps = suffix[1].split(", ")
            text = text[:suffix.start()]
        if not text.strip() or re.search(r"\(\s*after", text, re.I):
            raise ValueError(f"invalid description or dependencies for {key}")
        if len(set(deps)) != len(deps):
            raise ValueError(f"duplicate dependency for {key}")
        graph[key] = deps
        if mark == " ":
            pending.append(key)
    for key, deps in graph.items():
        if set(deps) - graph.keys():
            raise ValueError(f"unknown dependency for {key}")
    try:
        TopologicalSorter(graph).prepare()
    except CycleError:
        raise ValueError("cyclic dependencies") from None
    if pending:
        raise ValueError("unfinished: " + ", ".join(pending))
    return graph.keys()


def check(directory):
    task = sections(directory / "TASK.md")
    if not task["Milestones"]:
        return "legacy"
    for name, blocks in task.items():
        if len(blocks) != 1 or not blocks[0]:
            raise ValueError(f"expected one nonempty {name} section")
    goal = "\n".join(task["Goal"][0])
    if not re.sub(r"<!--.*?(?:-->|$)", "", goal, flags=re.S).strip():
        raise ValueError("empty Goal")
    ids = check_items(task["Milestones"][0])
    actions = (directory / "ACTIONS.md").read_text(encoding="utf-8-sig")
    for line in lines(actions):
        line = line.lstrip()
        if re.match(r"-\s*\*\*\s*[🔴🟠🟢⏳]", line):
            raise ValueError("unfinished ACTION")
        if re.match(r"-\s*\*\*\s*✅", line):
            for key in re.findall(r"\[(M[0-9]+)\]", line):
                if key not in ids:
                    raise ValueError(f"unknown milestone {key} in completed ACTION")
    return "complete"


if __name__ == "__main__":
    try:
        print(check(Path(sys.argv[1])))
    except (ValueError, OSError) as error:
        sys.exit(f"Cannot close task: {error}")

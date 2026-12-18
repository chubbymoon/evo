#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""EVO 发布版文档路径预检（只读）。

检查「文档里写的路径确实存在」：
  1. README.md 的「结构」代码树中列出的每个路径；
  2. 文档中的 Markdown 相对链接；
  3. 文档中显式写出的仓库路径（skills/、tools/、references/、templates/ 开头）。

用法:
  python tools/check_docs.py
  python tools/check_docs.py --root <仓库根>

通过 exit 0；发现断链 exit 1。不修改任何文件、不联网。
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path
from urllib.parse import unquote

ROOT_DEFAULT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {".git"}
OUTSIDE_DIRS = {"其他"}  # 外围/实验记录，不随 skills 安装，也不按仓库路径校验
TREE_MARKS = ("├──", "└──")
EXPLICIT_PREFIXES = ("skills/", "tools/", "references/", "templates/")
FENCE_RE = re.compile(r"(?ms)^```[^\n]*\n(.*?)^```[ \t]*$")
INLINE_CODE_RE = re.compile(r"`([^`\n]+)`")
LINK_RE = re.compile(r"\[[^\]\n]*\]\(([^)\n]+)\)")


def doc_files(root: Path):
    for p in sorted(root.rglob("*.md")):
        rel = p.relative_to(root)
        if any(part in SKIP_DIRS or part in OUTSIDE_DIRS for part in rel.parts):
            continue
        yield p, rel.as_posix()


def blank_fences(text: str) -> str:
    """抹掉围栏代码块但保留行数，便于报告真实行号。"""
    return FENCE_RE.sub(lambda m: "\n" * m.group(0).count("\n"), text)


def fenced_blocks(text: str):
    return [m.group(1) for m in FENCE_RE.finditer(text)]


def check_tree(root: Path, blocks):
    errors = []
    total = 0
    checked = False
    for block in blocks:
        lines = block.splitlines()
        if not any(any(mark in ln for mark in TREE_MARKS) for ln in lines):
            continue
        checked = True
        stack = []
        for ln in lines:
            pos = -1
            for mark in TREE_MARKS:
                i = ln.find(mark)
                if i >= 0 and (pos < 0 or i < pos):
                    pos = i
            if pos < 0:
                continue
            depth = pos // 4
            stack = stack[:depth]
            rest = ln[pos + 4:].strip()
            if not rest:
                continue
            name = rest.split()[0]
            is_dir = name.endswith("/")
            bare = name.rstrip("/")
            rel = "/".join(stack + [bare])
            total += 1
            hit = root / rel
            if not hit.exists() or (is_dir and not hit.is_dir()):
                errors.append("README.md 结构树指向不存在的路径: " + rel)
            if is_dir:
                stack.append(bare)
    if not checked:
        errors.append("README.md 中没有找到结构树代码块")
    return errors, total


def check_links(docs):
    errors = []
    total = 0
    for p, rel in docs:
        text = p.read_text(encoding="utf-8")
        for no, line in enumerate(blank_fences(text).splitlines(), 1):
            stripped = INLINE_CODE_RE.sub("", line)
            for m in LINK_RE.finditer(stripped):
                raw = m.group(1).strip()
                if raw.startswith("<"):
                    end = raw.find(">")
                    if end < 0:
                        continue
                    raw = raw[1:end]
                else:
                    raw = raw.split()[0] if raw.split() else ""
                target = raw.split("#", 1)[0]
                if not target:
                    continue
                if re.match(r"^(?:[a-zA-Z][a-zA-Z0-9+.-]*:|/|\\)", target):
                    continue
                if any(ch in target for ch in "<>{}*"):
                    continue
                total += 1
                if not (p.parent / unquote(target)).exists():
                    errors.append("%s:%d Markdown 链接目标不存在: %s" % (rel, no, target))
    return errors, total


def check_explicit(root: Path, docs):
    errors = []
    total = 0
    for p, rel in docs:
        text = p.read_text(encoding="utf-8")
        for no, line in enumerate(blank_fences(text).splitlines(), 1):
            for token in INLINE_CODE_RE.findall(line):
                token = token.strip()
                if not token.startswith(EXPLICIT_PREFIXES):
                    continue
                if any(ch in token for ch in "<>{}*\\"):
                    continue
                total += 1
                if not any((base / token).exists() for base in (p.parent, root, root / "skills")):
                    errors.append("%s:%d 显式路径不存在: %s" % (rel, no, token))
    return errors, total


def main() -> int:
    ap = argparse.ArgumentParser(description="EVO 文档路径预检（只读）")
    ap.add_argument("--root", default=str(ROOT_DEFAULT), help="仓库根（默认：脚本的上一级）")
    args = ap.parse_args()
    root = Path(args.root).resolve()
    readme = root / "README.md"
    if not readme.is_file():
        print("FAIL 找不到 README.md: " + str(readme))
        return 1
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    docs = list(doc_files(root))
    tree_errors, n_tree = check_tree(root, fenced_blocks(readme.read_text(encoding="utf-8")))
    link_errors, n_link = check_links(docs)
    path_errors, n_path = check_explicit(root, docs)
    errors = tree_errors + link_errors + path_errors
    for e in errors:
        print("x " + e)
    if errors:
        print("FAIL 文档路径校验未通过：%d 处" % len(errors))
        return 1
    print("OK 文档路径校验通过：结构树 %d 项 / 链接 %d 个 / 显式路径 %d 个" % (n_tree, n_link, n_path))
    return 0


if __name__ == "__main__":
    sys.exit(main())

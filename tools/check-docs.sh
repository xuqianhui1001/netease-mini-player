#!/usr/bin/env bash
# 检查公开仓根目录和 docs/ 的 Markdown 相对链接。
# --fix-index 额外预览可选索引行，不写文件。
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

MODE=check
case "${1:---check}" in
  --check) MODE=check ;;
  --fix-index) MODE=fix-index ;;
  -h|--help)
    echo "用法: $0 [--check|--fix-index]"
    echo '--fix-index 额外预览可选索引行，不写文件。'
    exit 0
    ;;
  *)
    echo "用法: $0 [--check|--fix-index]" >&2
    exit 2
    ;;
esac

exec python3 - "$ROOT" "$MODE" <<'PY'
import glob
import os
import re
import subprocess
import sys
import urllib.parse

ROOT = sys.argv[1]
MODE = sys.argv[2]
ALLOWLIST = os.path.join(ROOT, "tools", "docs-gate-allowlist.txt")
INDEX = os.path.join(ROOT, "docs", "README.md")

LINK_RE = re.compile(r"!?\[[^\]]*\]\(\s*<?([^)\s>]+)>?(?:\s+\"[^\"]*\")?\s*\)")
SKIP_SCHEMES = ("http://", "https://", "mailto:", "tel:", "ftp://", "ftp:", "data:", "irc:", "ircs:")


def rel(path):
    return os.path.relpath(path, ROOT).replace(os.sep, "/")


def strip_noise(text):
    """逐行去掉围栏代码块 / HTML 注释 / 行内代码 —— 里面的 [a, b] 不是链接。

    必须按行扫而不是整篇正则: docs 里有大量代码块, 整篇非贪婪配对一旦错位,
    行内代码的配对被带跑, 会出现 `[start,duration](wStart,wDur,0)` 这种假死链。
    """
    out = []
    fence = None  # 当前围栏标记(``` 或 ~~~ 的原文)
    in_comment = False
    for line in text.splitlines():
        stripped = line.lstrip()
        if fence is not None:
            if stripped.startswith(fence):
                fence = None
            continue
        if not in_comment:
            m = re.match(r"(`{3,}|~{3,})", stripped)
            if m:
                fence = m.group(1)
                continue
        if in_comment:
            if "-->" in line:
                in_comment = False
                line = line.split("-->", 1)[1]
            else:
                continue
        line = re.sub(r"<!--.*?-->", "", line)
        if "<!--" in line:
            line = line.split("<!--", 1)[0]
            in_comment = True
        line = re.sub(r"`+[^`]*`+", "", line)
        out.append(line)
    return "\n".join(out)


def links_of(path):
    with open(path, encoding="utf-8") as fh:
        text = strip_noise(fh.read())
    out = []
    for m in LINK_RE.finditer(text):
        url = m.group(1)
        if url.startswith("#") or url.startswith("//"):
            continue
        if url.startswith(SKIP_SCHEMES):
            continue
        if url.startswith("/"):
            continue  # 站内绝对路径, 与仓库布局无关
        target = url.split("#")[0].split("?")[0]
        target = urllib.parse.unquote(target).strip()
        if not target:
            continue
        out.append((url, target))
    return out


def load_allowlist():
    entries = {}
    errors = []
    if not os.path.exists(ALLOWLIST):
        return entries, errors
    with open(ALLOWLIST, encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            parts = [p.strip() for p in line.split("|")]
            if len(parts) < 3 or not parts[2] or parts[0] != "dead-link":
                errors.append(
                    f"{rel(ALLOWLIST)}:{lineno}: 语法错误(应为 `dead-link | subject | 理由`, 理由必填): {line}"
                )
                continue
            entries[(parts[0], parts[1])] = parts[2]
    return entries, errors


def public_paths():
    # 包含新文档，同 Git 一样忽略本地工作资料。源码归档没有索引。
    if not os.path.exists(".git"):
        return None
    paths = subprocess.check_output([
        "git", "ls-files", "-z", "--cached", "--others", "--exclude-standard",
    ])
    visible = {ROOT}
    for name in os.fsdecode(paths).split("\0"):
        if not name:
            continue
        path = os.path.join(ROOT, name)
        while path not in visible:
            visible.add(path)
            path = os.path.dirname(path)
    return visible


def walk_markdown(visible):
    if visible is None:
        files = glob.glob(os.path.join(ROOT, "*.md"))
        files += glob.glob(os.path.join(ROOT, "docs", "**", "*.md"), recursive=True)
    else:
        files = (p for p in visible if p.endswith(".md") and
                 (os.path.dirname(p) == ROOT or rel(p).startswith("docs/")))
    return sorted(p for p in files if os.path.isfile(p))


def suggest_index(files):
    base = os.path.dirname(INDEX)
    indexed = {os.path.normpath(os.path.join(base, target)) for _, target in links_of(INDEX)}
    for path in files:
        if os.path.dirname(path) != base or path == INDEX or path in indexed:
            continue
        name = os.path.basename(path)
        with open(path, encoding="utf-8") as fh:
            title = next((line[2:].strip() for line in fh if line.startswith("# ")), "")
        print(f"| [{name}]({urllib.parse.quote(name)}) | {title.replace('|', '&#124;')} |")


def main():
    allow, allow_errors = load_allowlist()
    violations = list(allow_errors)  # 白名单本身的语法错误也算违规
    used_allow = set()

    visible = public_paths()
    files = walk_markdown(visible)
    for path in files:
        base = os.path.dirname(path)
        for url, target in links_of(path):
            resolved = os.path.normpath(os.path.join(base, target))
            if os.path.exists(resolved) and (visible is None or resolved in visible):
                continue
            key = ("dead-link", f"{rel(path)} -> {target}")
            if key in allow:
                used_allow.add(key)
                continue
            violations.append(f"死链: {rel(path)} -> {target}" + (f"  (原文 {url})" if url != target else ""))

    if INDEX not in files:
        violations.append("缺少 docs/README.md")
    elif MODE == "fix-index":
        suggest_index(files)

    stale = sorted(set(allow) - used_allow)
    if violations:
        print("FAIL docs-gate")
        for item in violations:
            print(f"  - {item}")
        print(f"共 {len(violations)} 条违规(白名单命中 {len(used_allow)} 条 / 白名单总数 {len(allow)})")
        return 1

    print(
        f"PASS docs-gate: {len(files)} 篇文档 · 相对链接死链 0"
        f" · 白名单命中 {len(used_allow)}/{len(allow)}"
    )
    if stale:
        print("提示: 以下白名单条目已不再命中, 可删掉: " + ", ".join(f"{k}:{v}" for k, v in stale))
    return 0


sys.exit(main())
PY

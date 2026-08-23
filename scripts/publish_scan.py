# -*- coding: utf-8 -*-
# 发布前扫描：python -X utf8 publish_scan.py [仓库根，默认=脚本所在仓库]
# 规则：密钥特征串 / 私有中转域名 / 绝对盘符路径 —— 任何命中即 exit 1（拒绝发布）
import io, os, re, sys

_base = os.path.dirname(os.path.abspath(__file__))
if len(sys.argv) >= 2:
    root = os.path.abspath(sys.argv[1])
else:
    root = os.path.dirname(_base) if os.path.basename(_base) == "scripts" else _base

PATTERNS = [
    ("api-key(OpenAI系)", re.compile(r"sk-[A-Za-z0-9]{16,}")),
    ("gh-token", re.compile(r"gho_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{16,}")),
    ("bearer", re.compile(r"(?i)Bearer\s+[A-Za-z0-9._\-]{16,}")),
    ("private-relay", re.compile(r"llms\.best|api\.llmsbest|private-relay")),
    ("key-value", re.compile(r"(?i)(api[_-]?key|secret|password)\s*[=:]\s*['\"]?[A-Za-z0-9._\-]{12,}")),
    ("win-absolute-path", re.compile(r"(?<![A-Za-z0-9_])[A-Za-z]:\\[^\s\\](?!\\Users\\Public)")),
    ("win-absolute-path-json", re.compile(r"(?<![A-Za-z0-9_])[A-Za-z]:\\\\[^\s\\]")),

]
SKIP_FILES = {"publish_scan.py"}
hits = 0
for dp, dn, fns in os.walk(root):
    dn[:] = [d for d in dn if d not in (".git", "__pycache__", "node_modules")]
    for fn in fns:
        if fn in SKIP_FILES and os.path.splitext(fn)[1] == ".py":
            continue
        if os.path.splitext(fn)[1] not in (".txt", ".md", ".py", ".ps1", ".json", ".yaml", ".yml", ".toml", ".cfg", ".ini", ".template"):
            continue
        p = os.path.join(dp, fn)
        try:
            t = io.open(p, encoding="utf-8", errors="ignore").read()
        except Exception:
            continue
        for name, rx in PATTERNS:
            for m in rx.finditer(t):
                line = t.count("\n", 0, m.start()) + 1
                rel = os.path.relpath(p, root)
                print("HIT  [%s] %s:%d  ->  %s" % (name, rel, line, m.group(0)[:40]))
                hits += 1
print()
if hits:
    print("PUBLISH_SCAN: FAILED (%d hits) - fix or remove before pushing" % hits)
    sys.exit(1)
print("PUBLISH_SCAN: CLEAN - safe to push")

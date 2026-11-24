#!/usr/bin/env python3
"""从 uiautomator dump 的所有文案里抽一个数字。

给「共 N 项」「已完成 · K」这类计数用。抽不到返回 -1——
**不要**把抽不到当成 0：那会让「界面还没加载完」被记成「本来就 0 条」，
于是「删除成功」这种结论就凭空成立了。永久删除复验里已经栽过一次。
"""
import re
import sys

pattern = sys.argv[1]
XML = sys.stdin.read()

labels = []
for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    if label:
        labels.append(label.replace('&#10;', '\n'))

for label in labels:
    hit = re.search(pattern, label)
    if hit:
        print(hit.group(1))
        sys.exit(0)

print("-1")

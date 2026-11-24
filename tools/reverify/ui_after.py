#!/usr/bin/env python3
"""取「某个标签之后的下一个非空标签」。

用途：转换面板里「安排名称」下面是输入框，输入框的当前值就是即将创建的安排
标题。把它读出来，重启后就能按标题去清单里核对——比"总数多了一条"强，
因为总数说不清是哪一条。

用法：python ui_after.py "安排名称" < ui.xml
"""
import re
import sys

ANCHOR = sys.argv[1]
XML = sys.stdin.read()

labels = []
for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    label = label.replace('&#10;', ' ').strip()
    if label:
        labels.append(label)

for i, label in enumerate(labels):
    if label == ANCHOR or ANCHOR in label:
        for nxt in labels[i + 1:]:
            if nxt != label:
                print(nxt)
                sys.exit(0)

print("-1")

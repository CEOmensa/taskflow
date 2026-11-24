#!/usr/bin/env python3
"""列出页面上"像正文"的文案，一行一条。

给「转化为已处理」这类**不产生新标题**的操作做身份核对用：
操作前记下待处理页的正文，重启后在「已处理」列表里找同一条原文。
只比条数的话，"这条被处理了"和"别的被处理了"分不开。

过滤规则：
  * 长度 < 阈值（默认 12）的不要——那是按钮和标签；
  * 纯数字/纯计数文案不要（`共 3 条`、`已完成 · 2`）；
  * 去重。

用法：python ui_labels.py [最小长度] < ui.xml
"""
import re
import sys

MIN = int(sys.argv[1]) if len(sys.argv) > 1 else 12
XML = sys.stdin.read()

skip = re.compile(r'^(共\s*\d+\s*[条项]|已完成\s*·|待处理\s*·|已处理\s*·)')
seen = set()
for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    label = label.replace('&#10;', ' ').strip()
    if len(label) < MIN or skip.match(label) or label in seen:
        continue
    seen.add(label)
    print(label)

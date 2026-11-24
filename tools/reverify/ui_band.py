#!/usr/bin/env python3
"""列出纵向某个区间内的所有文案（用来给"一张卡片的完整字段"拍快照）。

撤销删除要证明的是「同一条记录回来了」，而不只是「列表多了一行」。所以删除前
把那一行的标题、类型标签、状态、截止时间全部记下来，重启后逐条比对——
只要有一项变了（比如撤销后 due 丢了、类型退化成任务），就算失败。

用法：python ui_band.py <中心y> <上下范围> < ui.xml
"""
import re
import sys

CY = int(sys.argv[1])
SPAN = int(sys.argv[2]) if len(sys.argv) > 2 else 120
XML = sys.stdin.read()

seen = set()
for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not bounds:
        continue
    y1, y2 = int(bounds.group(2)), int(bounds.group(4))
    cy = (y1 + y2) // 2
    if abs(cy - CY) > SPAN:
        continue
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    label = label.replace('&#10;', ' ').strip()
    if not label or label in seen:
        continue
    seen.add(label)
    print(label)

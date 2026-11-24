#!/usr/bin/env python3
"""给定一段文案，找出它所在**那一行**的可勾选圆心（或退回标题自身坐标）。

为什么需要：卡片列表按分组排序，新加的一条不一定在第一张。要左滑删掉
「我们刚造的那条」，必须先定位到它所在的行——用第一张卡片的坐标会删错记录，
而弹窗文案会暴露这一点（脚本会把这种情形记成准备失败，不是通过）。

用法：python ui_row.py "RVU3" < ui.xml
输出：x y ty n   —— x,y 是勾选圈中心（找不到则用标题坐标），ty 是标题中心 y
"""
import re
import sys

LABEL = sys.argv[1]
XML = sys.stdin.read()

nodes = []
for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    cls = re.search(r'class="([^"]*)"', tag)
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not bounds:
        continue
    x1, y1, x2, y2 = (int(bounds.group(i)) for i in (1, 2, 3, 4))
    if x2 - x1 <= 0 or y2 - y1 <= 0:
        continue
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    nodes.append({
        'label': label.replace('&#10;', '\n'),
        'cls': cls.group(1) if cls else '',
        'cx': (x1 + x2) // 2, 'cy': (y1 + y2) // 2,
        'x1': x1, 'y1': y1, 'x2': x2, 'y2': y2,
    })

target = next((n for n in nodes if LABEL in n['label']), None)
if target is None:
    print("-1 -1 -1 0")
    sys.exit(0)

ty = target['cy']
# 勾选圈：同一行（纵向中心相差 80px 以内）的 CheckBox，取最靠近标题的那个
best = None
for n in nodes:
    if not n['cls'].endswith('CheckBox'):
        continue
    if abs(n['cy'] - ty) > 80:
        continue
    if best is None or abs(n['cy'] - ty) < abs(best['cy'] - ty):
        best = n

if best is None:
    # 没有可点的勾选圈就用标题自身：左滑落点在图内即可
    print(f"{target['cx']} {ty} {ty} 1")
else:
    print(f"{best['cx']} {best['cy']} {ty} 1")

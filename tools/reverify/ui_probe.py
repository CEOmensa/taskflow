#!/usr/bin/env python3
"""从 uiautomator dump 里读出本轮复验要用的坐标与计数（V2.8.1 R1）。

为什么不让 shell 用 sed 硬啃：UI 层级里 `content-desc` 带换行转义（&#10;），
又有大量空字符串节点，正则一写就容易抓错节点。这里只做三件事：

1. `total`   —— 清单页「共 N 项」里的 N；
2. `done`    —— 分组头「已完成 · K」里的 K；
3. 目标坐标  —— 第一个未勾选的 CheckBox / 「删除」按钮的中心点。

用法：
    adb exec-out cat /sdcard/ui.xml | python ui_probe.py
输出（一行，空格分隔，缺项用 -1）：
    total done tap_x tap_y del_x del_y page ed_x ed_y
`page` 是 `list` / `dialog` / `other`，用来区分「还没进到清单页」和「确认弹窗开着」。
"""
import re
import sys

XML = sys.stdin.read()


def nodes():
    for m in re.finditer(r"<node\b[^>]*>", XML):
        tag = m.group(0)
        desc = re.search(r'content-desc="([^"]*)"', tag)
        bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        cls = re.search(r'class="([^"]*)"', tag)
        checked = re.search(r'checked="(\w+)"', tag)
        if not bounds:
            continue
        yield {
            'desc': (desc.group(1) if desc else '').replace('&#10;', '\n'),
            'cls': cls.group(1) if cls else '',
            'checked': (checked.group(1) == 'true') if checked else False,
            'x1': int(bounds.group(1)), 'y1': int(bounds.group(2)),
            'x2': int(bounds.group(3)), 'y2': int(bounds.group(4)),
        }


NODES = list(nodes())

total = -1
done = -1
for n in NODES:
    m = re.search(r'共\s*(\d+)\s*项', n['desc'])
    if m:
        total = int(m.group(1))
    m = re.search(r'已完成\s*·\s*(\d+)', n['desc'])
    if m:
        done = int(m.group(1))

# 第一个「可以勾」的圆环：CheckBox 且当前未勾选。
tap_x = tap_y = -1
for n in NODES:
    if n['cls'].endswith('CheckBox') and not n['checked']:
        tap_x = (n['x1'] + n['x2']) // 2
        tap_y = (n['y1'] + n['y2']) // 2
        break

# 清单页顶部那条「输入任务名称」的文本框。
#
# 位置不能写死：加了提示块之后它会被推到 y≈720，和上一版差了 150px。
# 这里按「第一个顶部在 300–1200 之间、宽度大于 500 的 EditText」认它。
ed_x = ed_y = -1
for n in NODES:
    if n['cls'].endswith('EditText') and 300 < n['y1'] < 1200 and (n['x2'] - n['x1']) > 500:
        ed_x = (n['x1'] + n['x2']) // 2
        ed_y = (n['y1'] + n['y2']) // 2
        break

# 确认弹窗里的「删除」按钮。
del_x = del_y = -1
dialog = False
for n in NODES:
    if n['desc'].strip() == '删除这条安排？':
        dialog = True
    if n['desc'].strip() == '删除':
        del_x = (n['x1'] + n['x2']) // 2
        del_y = (n['y1'] + n['y2']) // 2

if dialog:
    page = 'dialog'
elif total >= 0:
    page = 'list'
else:
    page = 'other'

print(f"{total} {done} {tap_x} {tap_y} {del_x} {del_y} {page} {ed_x} {ed_y}")

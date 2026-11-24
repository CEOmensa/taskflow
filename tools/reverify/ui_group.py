#!/usr/bin/env python3
"""按「分组头」把消息页切成待处理区 / 已处理区，并只在指定区里找文案。

## 为什么必须分区

消息页是**一页两组**：上半是待处理，下半是已处理，中间用一个
「已处理 共 N 条」的分组头隔开。如果拿 `has_label` 全页搜索，一条**还在待处理**
的消息也会被命中——脚本就会把"它其实没转过去"判成"已处理里有它，成功保留"。
这正是假通过的来源之一，光靠"唯一身份"还不够，还得在同一组里找。

## 分组的依据

页头摘要是「待处理 3 条 · 已处理 7 条」（用 · 连接，不带"共"），
分组头是「待处理 共 3 条」「已处理 共 7 条」。只认带"共"的形式，
就不会把顶部摘要误当分组头。

    待处理区 = (待处理分组头的 y, 已处理分组头的 y)
    已处理区 = (已处理分组头的 y, +∞)

## 用法

    python ui_group.py count done      < ui.xml   # 已处理区有几张卡片
    python ui_group.py count pending   < ui.xml
    python ui_group.py find <文本> done    < ui.xml   # 输出 "命中数 y"
    python ui_group.py find <文本> pending < ui.xml

取不到分组头时：已处理区视为空，`count` 输出 0，`find` 输出 "0 -1"。
"""
import re
import sys

SUB = sys.argv[1] if len(sys.argv) > 1 else 'count'
XML = sys.stdin.read()

PENDING_HEADER = re.compile(r'^待处理\s*共\s*\d+\s*条$')
DONE_HEADER = re.compile(r'^已处理\s*共\s*\d+\s*条$')
BUTTON_LABELS = ('转为清单', '转化为已处理', '转为已处理')

nodes = []
for m in re.finditer(r'<node\b[^>]*>', XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not bounds:
        continue
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    label = label.replace('&#10;', ' ').replace('&amp;', '&')
    label = re.sub(r'\s+', ' ', label).strip()
    y1, y2 = int(bounds.group(2)), int(bounds.group(4))
    nodes.append({'label': label, 'cy': (y1 + y2) // 2})


def header_y(pattern):
    ys = [n['cy'] for n in nodes if pattern.match(n['label'])]
    return min(ys) if ys else -1


PEND_Y = header_y(PENDING_HEADER)
DONE_Y = header_y(DONE_HEADER)


def in_region(cy, region):
    if region == 'done':
        # 没有分组头（一条已处理都没有）时，已处理区为空。
        return DONE_Y >= 0 and cy > DONE_Y
    # 待处理区：分组头之间。分组头本身不算。
    if PEND_Y < 0:
        return DONE_Y < 0 or cy < DONE_Y
    return cy > PEND_Y and (DONE_Y < 0 or cy < DONE_Y)


if SUB == 'count':
    region = sys.argv[2] if len(sys.argv) > 2 else 'done'
    # 用「删除」按钮数卡片：每张卡片恰好一个，而「转为清单 / 转化为已处理」
    # 只在待处理卡片上出现，拿它们数已处理区会永远得 0。
    #
    # 注意 content-desc 里按钮文案是重复的（`删除&#10;删除`，归一化后
    # "删除 删除"），所以只能用前缀判断，不能用等号。
    n = sum(
        1 for node in nodes
        if in_region(node['cy'], region) and node['label'].startswith('删除')
    )
    print(n)
    sys.exit(0)

if SUB == 'find':
    target = sys.argv[2]
    region = sys.argv[3] if len(sys.argv) > 3 else 'done'
    hits = [
        node for node in nodes
        if target in node['label'] and in_region(node['cy'], region)
    ]
    if not hits:
        print('0 -1')
    else:
        print('%d %d' % (len(hits), hits[0]['cy']))
    sys.exit(0)

print('0 -1')

#!/usr/bin/env python3
"""在 uiautomator dump 里按文案找控件中心点。

为什么不沿用写死坐标：本轮要复验的路径（撤销、改时间、消息转清单、
转为已处理、确认 AI 建议）分布在四个页面，硬编码的 `input tap 540 201`
会在某次改版后**点到别的东西上**——而脚本不会报错，它会记一条
「persisted」。这正是 R1 复验里已经栽过的坑：脚本比产品更宽容。

用法：
    adb exec-out cat /sdcard/u.xml | python ui_find.py "撤销"
    adb exec-out cat /sdcard/u.xml | python ui_find.py "转为已处理" 2   # 第 2 个匹配

输出（一行，找不到时两个 -1）：
    x y count
`count` 是总匹配数，调用方据此判断「唯一命中」还是「页面上有好几个」。
"""
import re
import sys

LABEL = sys.argv[1]
INDEX = int(sys.argv[2]) if len(sys.argv) > 2 else 1
# 第四参数 `--clickable`：只在可点节点里找。
#
# 必须有的原因（本轮第二次踩）：底部导航的「日历」和清单页那段说明长文
# （"…概览、日历同步变化…"）都含「日历」二字，长文在树里排在前面对它不可点。
# 脚本命中长文 → 点击落在正文上 → 什么都没发生，但 tap 退出码是 0，
# 于是后面所有判定都建立在"没发生的导航"上，报出来的却是"日视图里
# 找不到 AI 建议块"。调用方应当先按可点找，找不到再回退到全部节点。
CLICKABLE_ONLY = '--clickable' in sys.argv
# 前缀 `@` = 精确匹配。
#
# 必须支持精确匹配的原因：删确认弹窗的标题是「删除这条安排？」，
# 按钮是「删除」。用"包含"去找「删除」会先命中标题——它在 uiautomator 树里
# 同样是个有尺寸的节点——于是脚本点在了标题上，什么都没发生，
# 然后把「没弹确认框」记成准备失败。这类误命中最难查，因为脚本不报错。
EXACT = LABEL.startswith('@')
if EXACT:
    LABEL = LABEL[1:]
XML = sys.stdin.read()

hits = []
for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not bounds:
        continue
    if CLICKABLE_ONLY and 'clickable="true"' not in tag:
        continue
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    label = label.replace('&#10;', ' ')
    matched = (label == LABEL) if EXACT else (LABEL in label)
    if matched:
        x1, y1, x2, y2 = (int(bounds.group(i)) for i in (1, 2, 3, 4))
        # 宽或高为 0 的是不可点节点，跳过：点了也不会触发任何事，
        # 但会让调用方以为「已经点过了」。
        if x2 - x1 <= 0 or y2 - y1 <= 0:
            continue
        hits.append(((x1 + x2) // 2, (y1 + y2) // 2))

if not hits:
    print("-1 -1 0")
else:
    x, y = hits[min(INDEX, len(hits)) - 1]
    print(f"{x} {y} {len(hits)}")

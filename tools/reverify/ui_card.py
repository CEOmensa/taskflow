#!/usr/bin/env python3
"""从消息列表的 uiautomator dump 里取出**某一张卡片自己**的身份信息。

## 为什么不能按固定 y 区间扫文本

上一版用「按钮的 y 上下 ±240px」取文本，再从里面挑最长的三条当候选。
问题是卡片上方紧挨着分组头、下方紧挨着第二条卡片，这个窗口一定会捎带邻居；
再拿"三条里任意一条命中"当通过条件，就等于**用别人的身份给自己作证**。
第三轮的 5 次记录因此只能算"身份判定不足"。

## 改成按操作按钮切卡片

每张消息卡片底部都有一个「转为清单」按钮。按钮的 y 坐标就是这张卡片的**底边**，
两张卡片按钮之间的间隙就是卡片高度。按钮自上而下递增，于是：

    第 1 张卡片 = (顶部,         第 1 个按钮的 y]
    第 2 张卡片 = (第 1 个按钮的 y, 第 2 个按钮的 y]

取这个左开右闭区间里的文本，得到的就是这张卡片自己的内容，一条不多。
第一张卡片没有"上一个按钮"，往上退固定高度兜底。

## 输出

    python ui_card.py body [index]   # 该卡片最长的文本（通常是消息正文）
    python ui_card.py meta [index]   # 该卡片其余文本，去重后以 | 连接
    python ui_card.py y    [index]   # 该卡片按钮的 y 坐标（找不到输出 -1）

index 从 1 开始。取不到时输出 -1，由调用方记 setup_fail —— **绝不输出空串**
让调用方误以为"身份取到了但是空的"。
"""
import re
import sys

FIELD = sys.argv[1] if len(sys.argv) > 1 else 'body'
INDEX = int(sys.argv[2]) if len(sys.argv) > 2 else 1
XML = sys.stdin.read()

# 卡片底部的操作按钮文案。用它们定位卡片边界。
BUTTON_LABELS = ('转为清单', '转化为已处理', '转为已处理')

# 接收时间的样子：`昨天 07:45` / `11月22日 06:45` / `今天 09:30`。
# 待处理卡片用它把"来源/群名/发送人"和正文切开。
TIME_PATTERN = re.compile(
    r'(?:昨天|今天|前天)\s*\d{1,2}:\d{2}'
    r'|\d{1,2}月\d{1,2}日\s*\d{1,2}:\d{2}'
)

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
    nodes.append({
        'label': label,
        'cy': (y1 + y2) // 2,
        'y1': y1,
        'y2': y2,
    })


def is_button(node):
    return any(b in node['label'] for b in BUTTON_LABELS)


# 每张卡片底部一个按钮。按 y 排序后，相邻两个按钮之间就是一张卡片。
button_ys = sorted({n['cy'] for n in nodes if is_button(n)})

if len(button_ys) < INDEX:
    print('-1')
    sys.exit(0)

top = button_ys[INDEX - 1]
# 下界是**上一张**卡片的按钮（不含）：按钮在卡片底部，所以第 i 张卡片
# 的内容落在「第 i-1 个按钮」与「第 i 个按钮」之间。首张卡片往上退固定高度。
if INDEX >= 2:
    bottom = button_ys[INDEX - 2]
else:
    bottom = top - 600

card = [
    n for n in nodes
    if bottom < n['cy'] <= top and n['label'] and not is_button(n)
]

if FIELD == 'y':
    print(top)
    sys.exit(0)

if not card:
    print('-1')
    sys.exit(0)

if FIELD == 'body':
    # 最长的一段就是正文。按长度取而不是按位置取：卡片顶部可能有时间戳，
    # 中间才是正文，位置法在"没有来源行"的卡片上会选错。
    best = max(card, key=lambda n: len(n['label']))
    print(best['label'])
    sys.exit(0)

if FIELD == 'bodytext':
    # 只取**消息正文**，去掉"来源 · 群名 · 发送人 · 时间"前缀。
    #
    # 为什么不能拿整段卡片文案当身份：待处理卡片是
    #   「微信 · 群名 · 发送人 昨天 07:45 <正文>」
    # 而已处理子页的卡片是
    #   「<正文> 微信 · 群名 · 发送人 昨天 07:45 已转化为已处理」
    # **顺序不一样**。拿整段去子页搜必然搜不到，于是"明明转成功了"也会判 lost。
    # 旧脚本之所以能通过，是因为它取的是片段，恰好落在正文上——那是运气，不是设计。
    best = max(card, key=lambda n: len(n['label']))['label']
    m = TIME_PATTERN.search(best)
    if m and best[m.end():].strip():
        print(best[m.end():].strip())
    else:
        print(best)
    sys.exit(0)

if FIELD == 'meta':
    # 除正文之外的其余文本（来源、时间、分组名），按 y 顺序拼起来。
    body = max(card, key=lambda n: len(n['label']))['label']
    seen = set()
    parts = []
    for n in sorted(card, key=lambda n: n['cy']):
        if n['label'] == body or n['label'] in seen:
            continue
        seen.add(n['label'])
        parts.append(n['label'])
    print('|'.join(parts))
    sys.exit(0)

print('-1')

"""打印包含某段文案的**安排卡片**的完整文案。

## 为什么需要它

「标题出现了」只能证明有一条安排叫这个名字，证明不了它的类型和时间对不对。
清单卡片是**一个**节点，文案形如

    明天下午五点前把活动策划发我 任务 待完成 截止 明天 17:00 微信 · 社团部长群 · 王宇

标题、类型、状态、时间、来源全在这一串里。所以核对字段要拿**整串**比，
而不是再分别 `has_label '任务'`——页面上到处都是「任务」二字，
那种断言永远不会失败，也就永远不会发现字段错了。

用法：卡片的完整文案打到 stdout，找不到时输出空行。
"""

import re
import sys

NEEDLE = sys.argv[1]
XML = sys.stdin.read()

CARD = re.compile(r'^(?P<title>.+?) (?P<type>考试|任务|个人安排) ')

for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    label = label.replace('&#10;', ' ').strip()
    if NEEDLE not in label:
        continue
    if CARD.match(label):
        print(label)
        break

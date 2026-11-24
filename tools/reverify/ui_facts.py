"""从一次 uiautomator dump 里抽出跨页核对需要的那几个数字。

## 为什么单独一个脚本

三条路径（全自动 / 先确认 / 日历建议）都要核对同样五件事：消息计数、
清单总数、清单分组计数、概览「接下来」、日历三类计数。把它写进 shell
会变成一堆 `num_of '...'` 串联，每串一次就多 dump 一次（2–3 秒），
而且正则散在各处、改一处要改三遍。

这里一次性读完，输出 `key=value`，shell 只负责比较。

读不到的项一律输出 `-1`：**不要**用 0 兜底。0 是"页面上确实是 0"，
-1 是"这一页没打开/没渲染"。两者在判定里必须分开，否则一次白屏会
被记成"计数为 0，符合预期"。
"""

import re
import sys

XML = sys.stdin.read()

# 一个节点的"文案"：text 优先，其次 content-desc；`&#10;` 是 Flutter 的换行。
NODES = []
for m in re.finditer(r"<node\b[^>]*>", XML):
    tag = m.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    desc = re.search(r'content-desc="([^"]*)"', tag)
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    label = ((text.group(1) if text else '') or (desc.group(1) if desc else ''))
    label = label.replace('&#10;', ' ')
    if label.strip():
        NODES.append((label, bounds.groups() if bounds else None))

JOINED = '\n'.join(label for label, _ in NODES)


def first(pattern, group=1, text=None):
    m = re.search(pattern, JOINED if text is None else text)
    return int(m.group(group)) if m else -1


facts = {}

# 消息页顶部：「待处理 8 条 · 已处理 2 条」
facts['msg_pending'] = first(r'待处理\s*(\d+)\s*条\s*·\s*已处理\s*\d+\s*条')
facts['msg_processed'] = first(r'待处理\s*\d+\s*条\s*·\s*已处理\s*(\d+)\s*条')
# 消息页分组头：「待处理 共 8 条」/「已处理 共 3 条」
facts['msg_pending_group'] = first(r'待处理\s*共\s*(\d+)\s*条')
facts['msg_processed_group'] = first(r'已处理\s*共\s*(\d+)\s*条')

# 清单页头：「共 18 项 · 演示数据」
#
# 必须**按节点精确匹配**，不能用拼接后的全文正则：日历的当日面板也有一句
# 「共 4 项 · 演示数据，改动会同步到清单与概览」，用 `共 (\d+) 项` 会把
# 日历的 4 项当成清单总数。本轮就差点拿这个 4 去判「清单没变」。
facts['list_total'] = -1
for label, _ in NODES:
    m = re.match(r'^共\s*(\d+)\s*项\s*·\s*演示数据\s*$', label)
    if m:
        facts['list_total'] = int(m.group(1))
        break

# 日历当日面板：「11月25日 周三 的安排 共 4 项」
facts['cal_day_total'] = first(r'的安排\s*共\s*(\d+)\s*项')

# 清单/概览的分组条：已逾期／已过期 · 2 今天 · 3 ... 已完成 · 2
facts['list_overdue'] = first(r'已逾期／已过期\s*·\s*(\d+)')
facts['list_today'] = first(r'已逾期／已过期\s*·\s*\d+\s*今天\s*·\s*(\d+)')
facts['list_soon'] = first(r'即将到期[^·]*·\s*(\d+)')
facts['list_future'] = first(r'未来\s*·\s*(\d+)')
facts['list_done'] = first(r'已完成\s*·\s*(\d+)')

# 概览：「已逾期／已过期 · 2 今天 · 3 接下来 · 11 已完成 · 2」
facts['ov_next'] = first(r'接下来\s*·\s*(\d+)')
facts['ov_overdue'] = first(r'已逾期／已过期\s*·\s*(\d+)')
facts['ov_today'] = first(r'已逾期／已过期\s*·\s*\d+\s*今天\s*·\s*(\d+)')

# 日历图例：三个节点分别形如「考试 4 考试 4」。
# 只在**以类型名开头**的节点里取，否则清单里的卡片
# （「… 任务 待完成 …」）会被误算进来。
for kind, key in (('考试', 'cal_exam'), ('任务', 'cal_task'), ('个人安排', 'cal_personal')):
    value = -1
    for label, _ in NODES:
        m = re.match(r'^' + kind + r'\s+(\d+)(?:\s+' + kind + r'\s+\d+)?\s*$', label)
        if m:
            value = int(m.group(1))
            break
    facts[key] = value

for key, value in facts.items():
    print('%s=%d' % (key, value))

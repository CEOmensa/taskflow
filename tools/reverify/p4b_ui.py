"""P4b 界面探针：从 uiautomator dump 里找节点、算中心点。

Flutter 应用把语义写在 `content-desc` 里，`text` 一律为空——所以匹配只认
content-desc。这个脚本只做两件事，避免每次手写正则：

  python p4b_ui.py point <label> [第几个]   → 打印 "x y"
  python p4b_ui.py list                     → 打印所有非空 content-desc

找不到时退出码 1，由调用方决定怎么记（不猜坐标）。
"""

import re
import sys


def load(path):
    with open(path, encoding="utf-8", errors="ignore") as f:
        return f.read()


def nodes(xml):
    out = []
    for m in re.finditer(r'<node[^>]*>', xml):
        tag = m.group(0)
        desc = re.search(r'content-desc="([^"]*)"', tag)
        bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if not desc or not bounds:
            continue
        label = desc.group(1)
        if not label.strip():
            continue
        # content-desc 里的换行在 XML 里是 &#10;
        label = label.replace("&#10;", "\n").strip()
        x1, y1, x2, y2 = (int(bounds.group(i)) for i in range(1, 5))
        out.append((label, (x1 + x2) // 2, (y1 + y2) // 2))
    return out


def main():
    if len(sys.argv) < 3:
        print("用法: p4b_ui.py <point|list> ...", file=sys.stderr)
        return 2
    xml = load(sys.argv[1])
    cmd = sys.argv[2]
    if cmd == "list":
        for label, x, y in nodes(xml):
            print(f"{x},{y}\t{label!r}")
        return 0
    if cmd == "point":
        needle = sys.argv[3]
        idx = int(sys.argv[4]) if len(sys.argv) > 4 else 1
        hits = [n for n in nodes(xml) if needle in n[0]]
        if len(hits) < idx:
            return 1
        label, x, y = hits[idx - 1]
        print(f"{x} {y}")
        return 0
    if cmd == "exact":
        # 精确等于：缩略图角标这类只有 "1" "2" 的标签，用 in 会误伤正文。
        needle = sys.argv[3]
        idx = int(sys.argv[4]) if len(sys.argv) > 4 else 1
        hits = [n for n in nodes(xml) if n[0] == needle]
        if len(hits) < idx:
            return 1
        label, x, y = hits[idx - 1]
        print(f"{x} {y}")
        return 0
    print(f"未知命令: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())

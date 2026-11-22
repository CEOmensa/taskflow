import sys, re
import xml.etree.ElementTree as ET

path = sys.argv[1] if len(sys.argv) > 1 else '/tmp/ui.xml'
try:
    tree = ET.parse(path)
except Exception as e:
    print('PARSE_FAIL', e)
    sys.exit(1)

def center(b):
    m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', b or '')
    if not m:
        return None
    x1, y1, x2, y2 = map(int, m.groups())
    return (x1 + x2) // 2, (y1 + y2) // 2, x2 - x1, y2 - y1

for node in tree.iter():
    t = (node.get('text') or '').strip()
    d = (node.get('content-desc') or '').strip()
    label = t or d
    if not label:
        continue
    c = center(node.get('bounds'))
    if not c:
        continue
    print('%d\t%d\t%d\t%d\t%s' % (c[0], c[1], c[2], c[3], label))

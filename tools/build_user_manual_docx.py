"""Build the TaskFlow user manual DOCX from the Markdown source.

Run with the bundled Python runtime:
  python tools/build_user_manual_docx.py
"""

from __future__ import annotations

import re
from pathlib import Path

from docx import Document
from docx.enum.section import WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH, WD_TAB_ALIGNMENT
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "docs" / "用户使用说明书.md"
OUTPUT = ROOT / "docs" / "TaskFlow-用户使用说明书.docx"

FONT = "微软雅黑"
MONO = "Consolas"
BRAND = RGBColor(0x25, 0x63, 0xEB)
INK = RGBColor(0x1F, 0x29, 0x37)
MUTED = RGBColor(0x6B, 0x72, 0x80)
WHITE = RGBColor(0xFF, 0xFF, 0xFF)
CONTENT_WIDTH_CM = 16.6


# ---------------------------------------------------------------------------
# low level helpers
# ---------------------------------------------------------------------------
def set_run_font(run, name=FONT, size=None, bold=None, color=None):
    run.font.name = name
    rpr = run._element.get_or_add_rPr()
    rfonts = rpr.find(qn("w:rFonts"))
    if rfonts is None:
        rfonts = OxmlElement("w:rFonts")
        rpr.append(rfonts)
    for attr in ("w:ascii", "w:hAnsi", "w:eastAsia", "w:cs"):
        rfonts.set(qn(attr), name)
    if size is not None:
        run.font.size = Pt(size)
    if bold is not None:
        run.font.bold = bold
    if color is not None:
        run.font.color.rgb = color


def shade(cell, fill):
    tc_pr = cell._tc.get_or_add_tcPr()
    shd = OxmlElement("w:shd")
    shd.set(qn("w:val"), "clear")
    shd.set(qn("w:color"), "auto")
    shd.set(qn("w:fill"), fill)
    tc_pr.append(shd)


def set_cell_margins(table, top=50, start=100, bottom=50, end=100):
    tbl_pr = table._tbl.tblPr
    mar = OxmlElement("w:tblCellMar")
    for side, value in (("top", top), ("start", start), ("bottom", bottom), ("end", end)):
        el = OxmlElement(f"w:{side}")
        el.set(qn("w:w"), str(value))
        el.set(qn("w:type"), "dxa")
        mar.append(el)
    tbl_pr.append(mar)


def set_table_borders(table, color="E5E7EB", size=6):
    tbl_pr = table._tbl.tblPr
    borders = OxmlElement("w:tblBorders")
    for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
        el = OxmlElement(f"w:{edge}")
        el.set(qn("w:val"), "single")
        el.set(qn("w:sz"), str(size))
        el.set(qn("w:space"), "0")
        el.set(qn("w:color"), color)
        borders.append(el)
    tbl_pr.append(borders)


def set_table_width(table, widths_cm):
    table.autofit = False
    tbl_pr = table._tbl.tblPr
    tbl_w = tbl_pr.find(qn("w:tblW"))
    if tbl_w is None:
        tbl_w = OxmlElement("w:tblW")
        tbl_pr.append(tbl_w)
    tbl_w.set(qn("w:type"), "dxa")
    tbl_w.set(qn("w:w"), str(int(sum(widths_cm) / 2.54 * 1440)))
    for row in table.rows:
        for index, width in enumerate(widths_cm):
            row.cells[index].width = Cm(width)


def add_paragraph_border(paragraph, edge="bottom", color="DBEAFE", size=8, space=6):
    p_pr = paragraph._p.get_or_add_pPr()
    p_bdr = OxmlElement("w:pBdr")
    el = OxmlElement(f"w:{edge}")
    el.set(qn("w:val"), "single")
    el.set(qn("w:sz"), str(size))
    el.set(qn("w:space"), str(space))
    el.set(qn("w:color"), color)
    p_bdr.append(el)
    p_pr.append(p_bdr)


def add_page_field(paragraph):
    run = paragraph.add_run()
    fld_begin = OxmlElement("w:fldChar")
    fld_begin.set(qn("w:fldCharType"), "begin")
    instr = OxmlElement("w:instrText")
    instr.set(qn("xml:space"), "preserve")
    instr.text = " PAGE "
    fld_sep = OxmlElement("w:fldChar")
    fld_sep.set(qn("w:fldCharType"), "separate")
    text = OxmlElement("w:t")
    text.text = "1"
    fld_end = OxmlElement("w:fldChar")
    fld_end.set(qn("w:fldCharType"), "end")
    run._r.append(fld_begin)
    run._r.append(instr)
    run._r.append(fld_sep)
    run._r.append(text)
    run._r.append(fld_end)
    set_run_font(run, size=8.5, color=MUTED)


# ---------------------------------------------------------------------------
# inline markdown
# ---------------------------------------------------------------------------
TOKEN = re.compile(r"(\*\*.+?\*\*|`[^`]+`)")


def add_inline(paragraph, text, size=10.5, color=INK, bold=False):
    for part in TOKEN.split(text):
        if not part:
            continue
        if part.startswith("**") and part.endswith("**"):
            run = paragraph.add_run(part[2:-2])
            set_run_font(run, size=size, bold=True, color=color)
        elif part.startswith("`") and part.endswith("`"):
            run = paragraph.add_run(part[1:-1])
            set_run_font(run, name=MONO, size=size - 0.5, bold=bold, color=color)
        else:
            run = paragraph.add_run(part)
            set_run_font(run, size=size, bold=bold, color=color)


# ---------------------------------------------------------------------------
# block builders
# ---------------------------------------------------------------------------
def body_paragraph(document, text, space_after=6, first_line=False):
    p = document.add_paragraph()
    fmt = p.paragraph_format
    fmt.space_before = Pt(0)
    fmt.space_after = Pt(space_after)
    fmt.line_spacing = 1.45
    if first_line:
        fmt.first_line_indent = Pt(21)
    add_inline(p, text, size=10.5)
    return p


def heading1(document, text):
    p = document.add_paragraph()
    fmt = p.paragraph_format
    fmt.space_before = Pt(20)
    fmt.space_after = Pt(9)
    fmt.keep_with_next = True
    run = p.add_run(text)
    set_run_font(run, size=15, bold=True, color=BRAND)
    add_paragraph_border(p, color="DBEAFE", size=8, space=2)
    return p


def heading2(document, text):
    p = document.add_paragraph()
    fmt = p.paragraph_format
    fmt.space_before = Pt(13)
    fmt.space_after = Pt(5)
    fmt.keep_with_next = True
    run = p.add_run(text)
    set_run_font(run, size=12, bold=True, color=RGBColor(0x11, 0x18, 0x27))
    return p


def bullet(document, text):
    p = document.add_paragraph()
    fmt = p.paragraph_format
    fmt.left_indent = Cm(0.7)
    fmt.first_line_indent = Cm(-0.42)
    fmt.space_before = Pt(0)
    fmt.space_after = Pt(3.5)
    fmt.line_spacing = 1.4
    dot = p.add_run("•  ")
    set_run_font(dot, size=10.5, bold=True, color=BRAND)
    add_inline(p, text, size=10.5)
    return p


def numbered(document, number, text):
    p = document.add_paragraph()
    fmt = p.paragraph_format
    fmt.left_indent = Cm(0.8)
    fmt.first_line_indent = Cm(-0.55)
    fmt.space_before = Pt(0)
    fmt.space_after = Pt(3.5)
    fmt.line_spacing = 1.4
    marker = p.add_run(f"{number}.  ")
    set_run_font(marker, size=10.5, bold=True, color=BRAND)
    add_inline(p, text, size=10.5)
    return p


def callout(document, text):
    table = document.add_table(rows=1, cols=1)
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    set_table_width(table, [CONTENT_WIDTH_CM])
    cell = table.cell(0, 0)
    shade(cell, "F8FAFC")
    # only a left accent border
    tbl_pr = table._tbl.tblPr
    borders = OxmlElement("w:tblBorders")
    for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
        el = OxmlElement(f"w:{edge}")
        el.set(qn("w:val"), "nil")
        if edge == "left":
            el.set(qn("w:val"), "single")
            el.set(qn("w:sz"), "18")
            el.set(qn("w:color"), "2563EB")
        borders.append(el)
    tbl_pr.append(borders)
    set_cell_margins(table, top=120, start=200, bottom=120, end=160)
    p = cell.paragraphs[0]
    p.paragraph_format.space_after = Pt(0)
    p.paragraph_format.line_spacing = 1.4
    add_inline(p, text, size=10)
    spacer = document.add_paragraph()
    spacer.paragraph_format.space_after = Pt(0)
    spacer.paragraph_format.line_spacing = 1
    spacer.paragraph_format.space_before = Pt(0)
    for run in spacer.runs:
        run.font.size = Pt(4)


def table_block(document, rows):
    header, body = rows[0], rows[1:]
    table = document.add_table(rows=len(rows), cols=len(header))
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    set_table_borders(table)
    set_cell_margins(table)
    if len(header) == 2:
        widths = [4.6, CONTENT_WIDTH_CM - 4.6]
    elif len(header) == 3:
        widths = [4.4, 5.0, CONTENT_WIDTH_CM - 9.4]
    else:
        widths = [CONTENT_WIDTH_CM / len(header)] * len(header)
    set_table_width(table, widths)

    for col, value in enumerate(header):
        cell = table.cell(0, col)
        shade(cell, "EFF6FF")
        p = cell.paragraphs[0]
        p.paragraph_format.space_after = Pt(0)
        add_inline(p, value, size=9.0, color=RGBColor(0x1D, 0x4E, 0xD8), bold=True)

    for r, row in enumerate(body, start=1):
        for c, value in enumerate(row):
            cell = table.cell(r, c)
            p = cell.paragraphs[0]
            p.paragraph_format.space_after = Pt(0)
            p.paragraph_format.line_spacing = 1.2
            add_inline(p, value, size=9.0)

    # keep the table on one page, and repeat the header if it ever splits
    for index, row in enumerate(table.rows):
        tr_pr = row._tr.get_or_add_trPr()
        cant = OxmlElement("w:cantSplit")
        tr_pr.append(cant)
        if index == 0:
            header = OxmlElement("w:tblHeader")
            tr_pr.append(header)
        if index < len(table.rows) - 1:
            for cell in row.cells:
                for paragraph in cell.paragraphs:
                    paragraph.paragraph_format.keep_with_next = True

    # a little breathing room after the table
    spacer = document.add_paragraph()
    spacer.paragraph_format.space_before = Pt(0)
    spacer.paragraph_format.space_after = Pt(0)
    spacer.paragraph_format.line_spacing = 0.7


def next_content(lines, index):
    """Return the next non-empty, non-divider line after index."""
    j = index + 1
    while j < len(lines) and (not lines[j].strip() or lines[j].strip() == "---"):
        j += 1
    return lines[j].strip() if j < len(lines) else ""


def image_block(document, caption, rel_path, number):
    path = (SOURCE.parent / rel_path).resolve()
    with Image.open(path) as image:
        pixel_width, pixel_height = image.size
    aspect = pixel_width / pixel_height
    if aspect >= 2.0:
        width_cm = 12.5
    elif aspect >= 1.3:
        width_cm = 10.5
    elif aspect >= 0.75:
        width_cm = 9.0
    else:
        width_cm = 6.6
    # never let a tall image push the caption off the page
    width_cm = min(width_cm, 17.0 * aspect)

    image_para = document.add_paragraph()
    image_para.alignment = WD_ALIGN_PARAGRAPH.CENTER
    image_para.paragraph_format.space_before = Pt(6)
    image_para.paragraph_format.space_after = Pt(2)
    image_para.paragraph_format.keep_with_next = True
    image_para.paragraph_format.keep_together = True
    image_para.add_run().add_picture(str(path), width=Cm(width_cm))

    caption_para = document.add_paragraph()
    caption_para.alignment = WD_ALIGN_PARAGRAPH.CENTER
    caption_para.paragraph_format.space_before = Pt(0)
    caption_para.paragraph_format.space_after = Pt(14)
    caption_para.paragraph_format.keep_together = True
    caption_run = caption_para.add_run(f"图 {number}　{caption}")
    set_run_font(caption_run, size=8.5, color=MUTED)


def part_heading(document, text, number):
    if number > 1:
        document.add_page_break()
    label, _, title = text.partition(" ")

    overline = document.add_paragraph()
    overline.paragraph_format.space_before = Pt(12 if number == 1 else 0)
    overline.paragraph_format.space_after = Pt(2)
    overline.paragraph_format.keep_with_next = True
    run = overline.add_run(label)
    set_run_font(run, size=10, bold=True, color=BRAND)

    heading = document.add_paragraph()
    heading.paragraph_format.space_before = Pt(0)
    heading.paragraph_format.space_after = Pt(10)
    heading.paragraph_format.keep_with_next = True
    run = heading.add_run(title)
    set_run_font(run, size=26, bold=True, color=RGBColor(0x0A, 0x0A, 0x0A))
    add_paragraph_border(heading, color="2563EB", size=18, space=6)


# ---------------------------------------------------------------------------
# cover
# ---------------------------------------------------------------------------
def build_cover(document):
    section = document.sections[0]
    # top brand band
    band = document.add_table(rows=1, cols=1)
    band.alignment = WD_TABLE_ALIGNMENT.CENTER
    set_table_width(band, [CONTENT_WIDTH_CM])
    cell = band.cell(0, 0)
    shade(cell, "2563EB")
    row = band.rows[0]
    row.height = Cm(0.45)
    p = cell.paragraphs[0]
    p.paragraph_format.space_after = Pt(0)
    p.add_run("")

    def gap(points):
        p = document.add_paragraph()
        p.paragraph_format.space_after = Pt(0)
        p.paragraph_format.line_spacing = 1
        p.add_run(" ").font.size = Pt(points)

    gap(90)
    p = document.add_paragraph()
    p.paragraph_format.space_after = Pt(14)
    run = p.add_run("USER GUIDE")
    set_run_font(run, size=9.5, bold=True, color=BRAND)
    run.font.spacing = Pt(3)

    p = document.add_paragraph()
    p.paragraph_format.space_after = Pt(6)
    run = p.add_run("TaskFlow")
    set_run_font(run, size=40, bold=True, color=RGBColor(0x0A, 0x0A, 0x0A))

    p = document.add_paragraph()
    p.paragraph_format.space_after = Pt(26)
    run = p.add_run("使用说明书")
    set_run_font(run, size=26, bold=False, color=RGBColor(0x33, 0x33, 0x33))

    p = document.add_paragraph()
    p.paragraph_format.space_after = Pt(4)
    run = p.add_run("把今天安排明白")
    set_run_font(run, size=13, color=BRAND)

    # short rule
    p = document.add_paragraph()
    p.paragraph_format.space_before = Pt(18)
    p.paragraph_format.space_after = Pt(22)
    add_paragraph_border(p, color="2563EB", size=16, space=1)
    p.paragraph_format.right_indent = Cm(CONTENT_WIDTH_CM - 4)

    p = document.add_paragraph()
    p.paragraph_format.space_after = Pt(2)
    run = p.add_run("版本 4.0.6（59）")
    set_run_font(run, size=10.5, color=MUTED)

    p = document.add_paragraph()
    p.paragraph_format.space_after = Pt(2)
    run = p.add_run("适用 Android 7.0 及以上 · 建议 Android 10 及以上")
    set_run_font(run, size=10.5, color=MUTED)

    p = document.add_paragraph()
    p.paragraph_format.space_after = Pt(2)
    run = p.add_run("2026 年 12 月")
    set_run_font(run, size=10.5, color=MUTED)

    p = document.add_paragraph()
    p.alignment = WD_ALIGN_PARAGRAPH.LEFT
    p.paragraph_format.space_before = Pt(180)
    run = p.add_run("本地优先 · 少打扰 · 把事情做完")
    set_run_font(run, size=10.5, color=MUTED)

    document.add_page_break()


# ---------------------------------------------------------------------------
# parse markdown
# ---------------------------------------------------------------------------
def parse_source(text):
    lines = [line.rstrip("\n") for line in text.splitlines()]
    # drop the title block already represented on the cover
    start = 0
    for i, line in enumerate(lines):
        if line.startswith("# 第"):
            start = i
            break
    else:
        for i, line in enumerate(lines):
            if line.startswith("## "):
                start = i
                break
    return lines[start:]


def build_body(document, lines):
    i = 0
    figure = 0
    part = 0
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if not stripped or stripped == "---":
            i += 1
            continue

        # the closing line is rendered centered at the very end instead
        if stripped.startswith("TaskFlow · 本地优先"):
            i += 1
            continue

        if stripped == "<pagebreak>":
            document.add_page_break()
            i += 1
            continue

        if stripped.startswith("# "):
            part += 1
            part_heading(document, stripped[2:].strip(), part)
            i += 1
            continue

        if stripped.startswith("## "):
            heading1(document, stripped[3:].strip())
            i += 1
            continue

        image_match = re.match(r"^!\[(.+?)\]\((.+?)\)\s*$", stripped)
        if image_match:
            figure += 1
            image_block(
                document,
                image_match.group(1).strip(),
                image_match.group(2).strip(),
                figure,
            )
            i += 1
            continue

        if stripped.startswith("### "):
            heading2(document, stripped[4:].strip())
            i += 1
            continue

        if stripped.startswith("> "):
            callout(document, stripped[2:].strip())
            i += 1
            continue

        if stripped.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
                if not all(re.fullmatch(r":?-{3,}:?", c) for c in cells):
                    rows.append(cells)
                i += 1
            if rows:
                # keep the lead-in sentence on the same page as its table
                if document.paragraphs:
                    document.paragraphs[-1].paragraph_format.keep_with_next = True
                table_block(document, rows)
            continue

        match = re.match(r"^(\d+)\.\s+(.*)$", stripped)
        if match:
            numbered(document, match.group(1), match.group(2))
            i += 1
            continue

        if stripped.startswith("- "):
            bullet(document, stripped[2:].strip())
            i += 1
            continue

        body_paragraph(document, stripped)
        # avoid orphaned lead-ins and question lines at the bottom of a page
        nxt = next_content(lines, i)
        if stripped.startswith("**Q：") or nxt.startswith("- ") or re.match(
            r"^\d+\.\s", nxt
        ) or nxt.startswith("|"):
            document.paragraphs[-1].paragraph_format.keep_with_next = True
        i += 1


def main():
    document = Document()

    # page setup
    section = document.sections[0]
    section.page_width = Cm(21)
    section.page_height = Cm(29.7)
    section.top_margin = Cm(2.2)
    section.bottom_margin = Cm(2.0)
    section.left_margin = Cm(2.2)
    section.right_margin = Cm(2.2)

    # base style
    normal = document.styles["Normal"]
    normal.font.name = FONT
    normal.font.size = Pt(10.5)
    normal.font.color.rgb = INK
    rpr = normal.element.get_or_add_rPr()
    rfonts = rpr.find(qn("w:rFonts"))
    if rfonts is None:
        rfonts = OxmlElement("w:rFonts")
        rpr.append(rfonts)
    for attr in ("w:ascii", "w:hAnsi", "w:eastAsia", "w:cs"):
        rfonts.set(qn(attr), FONT)
    normal.paragraph_format.line_spacing = 1.45

    # footer
    footer = section.footer
    fp = footer.paragraphs[0]
    fp.style = document.styles["Normal"]
    fp.paragraph_format.tab_stops.clear_all()
    fp.paragraph_format.tab_stops.add_tab_stop(
        Cm(CONTENT_WIDTH_CM), WD_TAB_ALIGNMENT.RIGHT
    )
    run = fp.add_run("TaskFlow 使用说明书 · v4.0.6")
    set_run_font(run, size=8.5, color=MUTED)
    run = fp.add_run("\t")
    set_run_font(run, size=8.5, color=MUTED)
    add_page_field(fp)

    # properties
    document.core_properties.title = "TaskFlow 使用说明书"
    document.core_properties.subject = "TaskFlow 面向用户的使用说明"
    document.core_properties.author = "TaskFlow"
    document.core_properties.comments = "由 docs/用户使用说明书.md 生成"

    build_cover(document)

    lines = parse_source(SOURCE.read_text(encoding="utf-8"))
    build_body(document, lines)

    # closing line
    p = document.add_paragraph()
    p.paragraph_format.space_before = Pt(24)
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER
    run = p.add_run("TaskFlow · 本地优先，少打扰，把事情做完。")
    set_run_font(run, size=9.5, color=MUTED)

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    document.save(OUTPUT)
    print(f"saved: {OUTPUT}")


if __name__ == "__main__":
    main()

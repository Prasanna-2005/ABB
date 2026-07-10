from pathlib import Path
from PIL import Image, ImageDraw, ImageFont
import json

# ─────────────────────────────────────────────
# GRID CONSTANTS  (must match defect_gen.py exactly)
# ─────────────────────────────────────────────
NUM_ROWS = 16
NUM_SETS = 99
CELL_H   = 29
CELL_W   = 16
PADDING  = 80

# Box extends this many pixels left and right of the nozzle line centre
# 14px total width — wide enough that rectangle outline won't look like a line
BOX_HALF_W = 7

TYPE_COLORS = {
    "nozzle_clog":    (220,  50,  50),   # red
    "partial_clog":   ( 40, 200, 220),   # cyan
    "thickness_diff": (220, 150,   0),   # orange
    "shift":          ( 40, 200,  60),   # green
    "defect":         (200,   0, 200),   # magenta fallback
}


# ─────────────────────────────────────────────
# STAGGERED NOZZLE X — exact mirror of defect_gen.py
# ─────────────────────────────────────────────
def nominal_x(set_idx: int, row: int) -> int:
    """
    Absolute canvas x of the nozzle line centre for (set_idx, row).
    defect_gen.py:
        if r < 8:   c_base = 2*r + 1
        else:       c_base = 2*(r-8)
        x = PADDING + s * 16 + c_base
    """
    c_base = (2 * row + 1) if row < 8 else (2 * (row - 8))
    return PADDING + set_idx * CELL_W + c_base


# ─────────────────────────────────────────────
# SINGLE UNIFIED BBOX — full cell height for ALL defect types
# centred on the staggered nozzle x
# ─────────────────────────────────────────────
def get_bbox(set_idx: int, row: int) -> tuple:
    cx = nominal_x(set_idx, row)
    y1 = PADDING + row * CELL_H
    y2 = y1 + CELL_H
    return cx - BOX_HALF_W, y1, cx + BOX_HALF_W, y2


# ─────────────────────────────────────────────
# FONT
# ─────────────────────────────────────────────
def load_font(size=10):
    for path in [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "C:/Windows/Fonts/arial.ttf",
    ]:
        try:
            return ImageFont.truetype(path, size)
        except (IOError, OSError):
            pass
    return ImageFont.load_default()

LABEL_FONT = load_font(10)


# ─────────────────────────────────────────────
# LABEL
# ─────────────────────────────────────────────
def draw_label(draw, x1, y1, x2, text, color, img_w):
    pad_x, pad_y, margin = 3, 1, 2
    try:
        tb = draw.textbbox((0, 0), text, font=LABEL_FONT)
        tw, th = tb[2] - tb[0], tb[3] - tb[1]
    except AttributeError:
        tw, th = draw.textsize(text, font=LABEL_FONT)

    lh = th + 2 * pad_y
    lx = int(x1)
    ly = int(y1) - lh - margin if int(y1) - lh - margin >= 0 else int(y1) + margin
    lx = max(0, min(lx, img_w - tw - 2 * pad_x - margin))

    draw.rectangle([lx, ly, lx + tw + 2 * pad_x, ly + lh], fill=color)
    draw.text((lx + pad_x, ly + pad_y), text, font=LABEL_FONT, fill=(255, 255, 255))


# ─────────────────────────────────────────────
# GRID — light grey, drawn BEFORE boxes
# ─────────────────────────────────────────────
def draw_grid(draw):
    gc = (210, 210, 210)
    for r in range(NUM_ROWS + 1):
        y = PADDING + r * CELL_H
        draw.line(
            [(PADDING, y), (PADDING + NUM_SETS * CELL_W, y)],
            fill=gc, width=1
        )
    for s in range(NUM_SETS + 1):
        x = PADDING + s * CELL_W
        draw.line(
            [(x, PADDING), (x, PADDING + NUM_ROWS * CELL_H)],
            fill=gc, width=1
        )


# ─────────────────────────────────────────────
# PER-IMAGE ANNOTATOR
# ─────────────────────────────────────────────
def annotate_image(img_path: Path, json_path: Path):
    with open(json_path, "r", encoding="utf-8") as f:
        data = json.load(f)

    annotations = data.get("annotations") or data.get("defects") or []

    img  = Image.open(img_path).convert("RGB")
    draw = ImageDraw.Draw(img)
    img_w, img_h = img.size

    # 1. light grey grid reference (drawn first, behind boxes)
    draw_grid(draw)

    drawn = skipped = 0

    for ann in annotations:
        set_idx = ann.get("set")
        row     = ann.get("row")
        mtype   = ann.get("type", "defect")
        color   = TYPE_COLORS.get(mtype, TYPE_COLORS["defect"])

        if set_idx is None or row is None:
            print(f"  SKIP (no set/row): {ann}")
            skipped += 1
            continue

        x1, y1, x2, y2 = get_bbox(int(set_idx), int(row))

        # clamp to image bounds
        x1 = max(0, x1);  y1 = max(0, y1)
        x2 = min(img_w, x2);  y2 = min(img_h, y2)

        # clean rectangle — 2px outline, no fill so defect line stays visible
        draw.rectangle([x1, y1, x2, y2], outline=color, width=2)

        draw_label(draw, x1, y1, x2, mtype, color, img_w)
        drawn += 1

    return img, drawn, skipped


# ─────────────────────────────────────────────
# MAIN FOLDER PROCESSOR
# ─────────────────────────────────────────────
def process_folder(source_root="defects", target_root="defects_annotated"):
    src_root = Path(source_root)
    dst_root = Path(target_root)

    if not src_root.exists():
        raise FileNotFoundError(f"Source root not found: {src_root}")

    json_files = sorted(src_root.rglob("*.json"))
    if not json_files:
        print("No JSON files found.")
        return

    total_images = total_defects = total_skipped = 0

    for jf in json_files:
        img_path = jf.with_suffix(".png")
        if not img_path.exists():
            print(f"WARNING: no image for {jf.name}")
            continue

        rel_dir  = jf.relative_to(src_root).parent
        out_dir  = dst_root / rel_dir
        out_dir.mkdir(parents=True, exist_ok=True)
        out_path = out_dir / img_path.name

        try:
            ann_img, drawn, skipped = annotate_image(img_path, jf)
        except Exception as exc:
            print(f"ERROR {img_path.name}: {exc}")
            continue

        ann_img.save(out_path)
        print(f"[{drawn:3d} drawn | {skipped} skipped]  {out_path}")
        total_images  += 1
        total_defects += drawn
        total_skipped += skipped

    print(f"\n✓ Done. {total_images} images | "
          f"{total_defects} defects drawn | {total_skipped} skipped")
    print(f"  Output → {dst_root.resolve()}")


if __name__ == "__main__":
    process_folder(source_root="defects", target_root="defects_annotated_8")
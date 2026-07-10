from PIL import Image, ImageDraw
import random
import json
import os

# ===== CONFIG =====
num_rows = 16
num_sets = 99

cell_h = 29
canvas_w = num_sets * 16
canvas_h = num_rows * cell_h

BG = (255, 255, 255)
LINE = (42, 42, 42)
LIGHT_LINE = (120, 120, 120)
THICK_LINE = (0, 0, 0)

PADDING = 80

THICKNESS_VARIANTS = {
    "thin": 1,
    "normal": 2,
    "thick": 4
}

DEFECT_TYPES = ["nozzle_clog", "partial_clog", "thickness_diff", "shift"]

IMAGES_PER_VARIANT = 600


# ===== DEFECT COUNT (AGGRESSIVE) =====
def sample_total_defects():
    scenario = random.choices(
        ["moderate", "severe", "catastrophic"],
        weights=[0.2, 0.4, 0.4]
    )[0]

    if scenario == "moderate":
        return random.randint(100, 300)
    elif scenario == "severe":
        return random.randint(300, 700)
    else:
        return random.randint(700, 1000)


# ===== DEFECT CREATION =====
def create_defect(dtype=None):
    if dtype is None:
        dtype = random.choices(
            DEFECT_TYPES,
            weights=[0.40, 0.30, 0.10, 0.20]
        )[0]

    d = {"type": dtype}

    if dtype == "nozzle_clog":
        d["full_missing"] = True

    elif dtype == "partial_clog":
        min_len = 3
        max_len = cell_h - 2

        d["line_len"] = random.randint(min_len, max_len)
        d["direction"] = random.choice(["top", "bottom"])  # 🔥 new

    elif dtype == "thickness_diff":
        d["variant"] = random.choice(["thin", "thick"])

    elif dtype == "shift":
        d["offset"] = random.randint(4, 12)

    return d


# ===== STREAK TARGETS =====
def generate_streak_targets():
    targets = set()

    for _ in range(random.randint(6, 12)):
        s = random.randint(0, num_sets - 1)
        start_r = random.randint(0, num_rows - 6)

        for i in range(random.randint(3, 6)):
            targets.add((s, start_r + i))

    return targets


# ===== EXPAND TARGETS =====
def expand_targets(base_targets, target_size):
    max_cells = num_sets * num_rows
    target_size = min(target_size, max_cells)

    targets = set(base_targets)

    while len(targets) < target_size:
        s = random.randint(0, num_sets - 1)
        r = random.randint(0, num_rows - 1)
        targets.add((s, r))

    return list(targets)


# ===== BBOX =====
def compute_bbox(x, y1, y2, width, fw, fh):
    x1 = x - width // 2
    x2 = x + width // 2

    cx = (x1 + x2) / 2 / fw
    cy = (y1 + y2) / 2 / fh
    w = (x2 - x1) / fw
    h = (y2 - y1) / fh

    return {
        "x1": x1, "y1": y1,
        "x2": x2, "y2": y2,
        "cx": cx, "cy": cy,
        "w": w, "h": h
    }


# ===== GENERATE IMAGE =====
def generate_image(line_width):
    full_w = canvas_w + 2 * PADDING
    full_h = canvas_h + 2 * PADDING

    img = Image.new("RGB", (full_w, full_h), BG)
    draw = ImageDraw.Draw(img)

    ox, oy = PADDING, PADDING

    total_defects = sample_total_defects()

    base_targets = generate_streak_targets()
    targets = expand_targets(base_targets, total_defects)

    defect_map = {}

    # ensure all types exist
    for dtype in DEFECT_TYPES:
        if targets:
            t = random.choice(targets)
            defect_map[t] = create_defect(dtype)

    # fill remaining
    for t in targets:
        if t in defect_map:
            continue
        if len(defect_map) >= total_defects:
            break
        defect_map[t] = create_defect()

    annotations = []

    # ---- horizontal lines ----
    for r in range(num_rows + 1):
        y = oy + r * cell_h
        draw.line([(ox, y), (ox + canvas_w - 1, y)],
                  fill=LINE, width=line_width)

    # ---- vertical lines ----
    for s in range(num_sets):
        for r in range(num_rows):

            if r < 8:
                c_base = 2 * r + 1
            else:
                c_base = 2 * (r - 8)

            x = s * 16 + c_base

            y_top = oy + r * cell_h
            y_bot = y_top + cell_h

            key = (s, r)

            draw_x = x
            y1, y2 = y_top, y_bot
            color = LINE
            width = line_width

            if key in defect_map:
                d = defect_map[key]

                if d["type"] == "shift":
                    draw_x += d["offset"]

                # ===== NOZZLE CLOG (FULL MISSING) =====
                if d["type"] == "nozzle_clog":
                    y2 = y_top  # no draw

                # ===== PARTIAL CLOG (TOP / BOTTOM) =====
                elif d["type"] == "partial_clog":

                    if d["direction"] == "top":
                        y1 = y_top
                        y2 = y_top + d["line_len"]
                    else:
                        y1 = y_bot - d["line_len"]
                        y2 = y_bot

                    draw.line([(ox + draw_x, y1), (ox + draw_x, y2)],
                              fill=color, width=width)

                # ===== THICKNESS =====
                if d["type"] == "thickness_diff":
                    if d["variant"] == "thin":
                        color = LIGHT_LINE
                        width = 1
                    else:
                        color = THICK_LINE
                        width += 2

                # ===== NORMAL DRAW =====
                if d["type"] not in ["nozzle_clog", "partial_clog"]:
                    draw.line([(ox + draw_x, y1), (ox + draw_x, y2)],
                              fill=color, width=width)

                bbox = compute_bbox(
                    ox + draw_x, y1, y2, width, full_w, full_h
                )

                annotations.append({
                    "set": s,
                    "row": r,
                    "type": d["type"],
                    "params": d,
                    "bbox": bbox
                })

            else:
                draw.line([(ox + x, y_top), (ox + x, y_bot)],
                          fill=LINE, width=line_width)

    return img, annotations, full_w, full_h


# ===== MAIN =====
if __name__ == "__main__":

    base_dir = "defects"
    os.makedirs(base_dir, exist_ok=True)

    for variant, lw in THICKNESS_VARIANTS.items():

        sub_dir = os.path.join(base_dir, variant)
        os.makedirs(sub_dir, exist_ok=True)

        print(f"\nGenerating '{variant}' ({lw}px)...")

        for i in range(IMAGES_PER_VARIANT):

            img, ann, fw, fh = generate_image(lw)

            img_name = f"img_{i:03d}.png"
            json_name = f"img_{i:03d}.json"

            img.save(os.path.join(sub_dir, img_name))

            meta = {
                "thickness_variant": variant,
                "image_size": {"w": fw, "h": fh},
                "num_defects": len(ann),
                "annotations": ann
            }

            with open(os.path.join(sub_dir, json_name), "w") as f:
                json.dump(meta, f, indent=2)

            if (i + 1) % 50 == 0:
                print(f"  {i+1}/{IMAGES_PER_VARIANT} done")

        print(f"✓ '{variant}' complete")

    print("\n✓ Dataset generation complete")

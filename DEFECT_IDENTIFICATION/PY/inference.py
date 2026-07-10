import argparse
import json
import sys
from pathlib import Path

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import matplotlib.patches as patches
from PIL import Image
from ultralytics import YOLO

# ── Defaults ────────────────────────────────────────────
DEFAULT_WEIGHTS = r'./PT/4.pt'
DEFAULT_OUTPUT_ROOT = r'./eval_results'
DEFAULT_CONF_THRESH = 0.8

# ── Grid constants ───────────────────────────────────────
ROWS = 16
SETS = 99
CELL_H = 29
BG_MARGIN = 80

CANVAS_W = SETS * 16
CANVAS_H = ROWS * CELL_H

CLASS_NAMES = ['nozzle_clog', 'thickness_diff', 'partial_clog', 'shift']
CLASS_COLORS = {
    'nozzle_clog': '#FF3333',
    'thickness_diff': '#FF9900',
    'partial_clog': '#00CCFF',
    'shift': '#00FF66'
}
SEVERITY = {
    'nozzle_clog': 'CRITICAL',
    'thickness_diff': 'WARNING',
    'partial_clog': 'WARNING',
    'shift': 'CRITICAL'
}


def pixel_to_nozzle(cx_px, cy_px):
    cx = cx_px - BG_MARGIN
    cy = cy_px - BG_MARGIN

    if not (0 <= cx <= CANVAS_W and 0 <= cy <= CANVAS_H):
        return None

    row = int(cy / CELL_H)
    row = max(0, min(row, ROWS - 1))

    if row < 8:
        c_base = 2 * row + 1
    else:
        c_base = 2 * (row - 8)

    set_idx = int(cx // 16)
    set_idx = max(0, min(set_idx, SETS - 1))

    col = set_idx * 16 + c_base
    nozzle_id = col * ROWS + (ROWS - 1 - row) + 1

    return {
        'row': row,
        'col': col,
        'nozzle_id': nozzle_id
    }


def run_inference(model, img_path, conf_thresh=DEFAULT_CONF_THRESH):
    results = model.predict(
        str(img_path),
        imgsz=1280,
        conf=conf_thresh,
        device='cpu',
        verbose=False,
        max_det=1600
    )

    dets = []
    for result in results:
        if result.boxes is None:
            continue

        for box in result.boxes:
            cls_id = int(box.cls.item())
            conf = float(box.conf.item())
            x1, y1, x2, y2 = box.xyxy[0].tolist()

            info = pixel_to_nozzle((x1 + x2) / 2, (y1 + y2) / 2)
            if info is None:
                continue

            dets.append({
                'nozzle_id': info['nozzle_id'],
                'row': info['row'],
                'col': info['col'],
                'defect_type': CLASS_NAMES[cls_id],
                'severity': SEVERITY[CLASS_NAMES[cls_id]],
                'confidence': round(conf, 3),
                'bbox': [round(x1, 1), round(y1, 1), round(x2, 1), round(y2, 1)]
            })

    return sorted(dets, key=lambda d: d['nozzle_id'])


def save_annotated(img_path, dets, out_path):
    img = Image.open(img_path)

    fig, ax = plt.subplots(figsize=(16, 12))
    ax.imshow(img)

    for d in dets:
        x1, y1, x2, y2 = d['bbox']
        color = CLASS_COLORS.get(d['defect_type'], 'white')

        ax.add_patch(patches.Rectangle(
            (x1, y1), x2 - x1, y2 - y1,
            linewidth=1,
            edgecolor=color,
            facecolor='none',
            linestyle='--'
        ))

        ax.text(
            x1, y1 - 5,
            f"#{d['nozzle_id']} {d['defect_type'][:4]} {d['confidence']:.2f}",
            color=color,
            fontsize=6,
            bbox=dict(facecolor='black', alpha=0.6, pad=1)
        )

    ax.axis('off')
    plt.tight_layout()
    plt.savefig(str(out_path), dpi=120)
    plt.close()


def collect_images(root_dir):
    root = Path(root_dir)
    out = []

    for img in sorted(root.rglob('*.png')):
        rel = img.relative_to(root)
        out.append((img, rel))

    return out


def infer_and_save(model, img_path, out_annotated_path, out_report_path, conf_thresh=DEFAULT_CONF_THRESH):
    dets = run_inference(model, img_path, conf_thresh=conf_thresh)

    out_annotated_path.parent.mkdir(parents=True, exist_ok=True)
    save_annotated(img_path, dets, out_annotated_path)

    report = {
        'image': str(img_path),
        'det_count': len(dets),
        'detections': dets
    }

    out_report_path.parent.mkdir(parents=True, exist_ok=True)
    out_report_path.write_text(json.dumps(report, indent=2), encoding='utf-8')

    return report


def parse_args():
    parser = argparse.ArgumentParser(description='Run defect inference on all images in a directory and save annotated output + report.')
    parser.add_argument('--weights', '-w', default=DEFAULT_WEIGHTS, help='Path to YOLO weights file')
    parser.add_argument('--input-dir', '-i', default='./defects', help='Path to input image directory')
    parser.add_argument('--output', '-o', default=DEFAULT_OUTPUT_ROOT, help='Output root directory')
    parser.add_argument('--conf', type=float, default=DEFAULT_CONF_THRESH, help='Confidence threshold')
    return parser.parse_args()


def main():
    args = parse_args()
    weights_path = Path(args.weights)
    input_dir = Path(args.input_dir)
    out_root = Path(args.output)

    if not weights_path.exists():
        print(f'Error: weights file not found: {weights_path}')
        sys.exit(1)

    if not input_dir.exists() or not input_dir.is_dir():
        print(f'Error: input directory not found or is not a directory: {input_dir}')
        sys.exit(1)

    print(f'Loading model: {weights_path}')
    model = YOLO(str(weights_path))

    ann_dir = out_root / 'annotated'
    rep_dir = out_root / 'reports'

    images = collect_images(input_dir)
    if not images:
        print(f'No PNG images found under {input_dir}')
        sys.exit(1)

    print(f'Found {len(images)} images in {input_dir}\n')

    for img_path, rel in images:
        out_sub = ann_dir / rel.parent
        rep_sub = rep_dir / rel.parent

        report = infer_and_save(
            model,
            img_path,
            out_sub / f'result_{img_path.name}',
            rep_sub / f'{img_path.stem}.json',
            conf_thresh=args.conf
        )

        print(f'Processed {img_path.name}: {report["det_count"]} detections')

    print(f"\nDone. Results saved to: {out_root}")


if __name__ == '__main__':
    main()

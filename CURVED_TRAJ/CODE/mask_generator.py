import numpy as np
import pandas as pd
import cv2
import os


def simulate_solid_fill(traj_filename, img_filename):
    print("\n=== Solid Fill Simulation (Enhanced) ===")

    # =====================================================
    # 1. LOAD DATA
    # =====================================================
    df = pd.read_csv(traj_filename, sep=r'\s+')

    if df['PosX'].max() < 10.0:
        print("[INFO] Converting trajectory units to mm")
        df[['PosX', 'PosY', 'PosZ']] *= 1000

    input_img = cv2.imread(img_filename)
    if input_img is None:
        print("[ERROR] Image not found")
        return

    img_h, img_w = input_img.shape[:2]
    img_gray = cv2.cvtColor(input_img, cv2.COLOR_BGR2GRAY)
    is_black = img_gray < 128

    print(f"[INFO] Image: {img_w} x {img_h}")

    # overlap tracker (SOURCE image space)
    hit_map = np.zeros((img_h, img_w), dtype=np.uint16)

    # =====================================================
    # 2. CONFIGURATION
    # =====================================================
    DPI = 360
    SCALE = DPI / 25.4
    ROW_SPACING, COL_SPACING = 1.27, 0.0706
    num_rows, num_sets = 16, 99
    width_mm = ((num_sets * 16) - 1) * COL_SPACING

    # =====================================================
    # 3. BUILD NOZZLE GEOMETRY
    # =====================================================
    print("[INFO] Building nozzle geometry...")

    nozzle_offsets = []
    nozzle_col_indices = []

    for s in range(num_sets):
        for r in range(num_rows):
            c_base = (2 * r + 1) if r < 8 else (2 * (r - 8))

            x = ((s * 16 + c_base) * COL_SPACING) - width_mm / 2
            y = (r * ROW_SPACING) - ((num_rows - 1) * ROW_SPACING) / 2

            nozzle_offsets.append([x, y, 0.0])

            col_map = (1.0 - (x - (-width_mm / 2)) / width_mm) * (img_w - 1)
            nozzle_col_indices.append(
                int(np.clip(col_map, 0, img_w - 1))
            )

    nozzle_offsets = np.array(nozzle_offsets)
    print(f"[INFO] Total nozzles: {len(nozzle_offsets)}")

    # =====================================================
    # 4. CANVAS SETUP (CURVED SPACE)
    # =====================================================
    padding = 20
    min_x, min_y = df['PosX'].min(), df['PosY'].min()
    offset = np.array([-min_x + padding, -min_y + padding])

    W_px = int(np.ceil((df['PosX'].max() - min_x + 2 * padding) * SCALE)) + 10
    H_px = int(np.ceil((df['PosY'].max() - min_y + 2 * padding) * SCALE)) + 10

    canvas = np.full((H_px, W_px), 255, dtype=np.uint8)
    print(f"[INFO] Canvas: {W_px} x {H_px}")

    # =====================================================
    # 5. PRECOMPUTE
    # =====================================================
    N = len(df)

    R_mats = np.stack([
        np.stack([df['Xx'], df['Yx'], df['Zx']], axis=1),
        np.stack([df['Xy'], df['Yy'], df['Zy']], axis=1),
        np.stack([df['Xz'], df['Yz'], df['Zz']], axis=1)
    ], axis=1)

    pos_vecs = df[['PosX', 'PosY', 'PosZ']].values

    # ── FIX B (part 1): base row index for head CENTRE only ──────────────────
    # Each nozzle row sits at a physical y-offset from centre (up to ±9.5 mm).
    # That offset shifts which image row the nozzle samples at every trajectory
    # step. Storing only the centre mapping and deriving per-nozzle offsets
    # below is the correct approach. The old single shared v_indices collapsed
    # all 16 physical scanlines onto the same image row.
    base_v_indices = np.clip(
        (img_h - 1) - np.linspace(0, img_h - 1, N).astype(np.int32),
        0, img_h - 1
    )

    # Conversion factor: how many image rows correspond to 1 mm of trajectory.
    # Uses the net Y-displacement of the recorded path as a proxy for total
    # print height (valid for paths that advance primarily in Y).
    y_range_mm = max(df['PosY'].max() - df['PosY'].min(), 1e-6)
    mm_to_img_row = float(img_h) / y_range_mm   # rows / mm

    # =====================================================
    # 6. MAIN SIMULATION
    # =====================================================
    print("[INFO] Running simulation...")

    # ── FIX C: canvas-space hit map to catch cross-nozzle physical overlaps ──
    # Two nozzles with *different* col_idx can land on the same canvas pixel
    # because of the rotation applied to local offsets. The image-space hit_map
    # never sees this — it only tracks (img_row, col_idx) pairs. The canvas map
    # counts every ink deposit by world coordinate, giving the true physical
    # overlap count. Both maps are saved; downstream compensation steps can use
    # whichever is appropriate.
    canvas_hit_map = np.zeros((H_px, W_px), dtype=np.uint16)

    total_fires = 0

    for n_idx in range(len(nozzle_offsets)):
        local_pos = nozzle_offsets[n_idx]
        col_idx   = nozzle_col_indices[n_idx]

        # ── FIX B (part 2): per-nozzle row offset ────────────────────────────
        # Positive y_nozzle means this row is physically AHEAD of centre in the
        # +Y (trajectory-advance) direction. It therefore prints image rows that
        # the head centre has not yet reached, i.e. a LOWER row index in our
        # top-to-bottom mapping (base_v_indices decreases as we advance). We
        # subtract the offset so that a nozzle ahead of centre reads from a
        # lower (earlier) image row.
        row_offset   = int(round(local_pos[1] * mm_to_img_row))
        nozzle_v     = np.clip(base_v_indices - row_offset, 0, img_h - 1)

        firing = is_black[nozzle_v, col_idx]
        if not np.any(firing):
            continue

        firing_steps = np.where(firing)[0]

        # ── FIX A: drop np.unique — count EVERY hit, including revisits ──────
        # The old code called np.unique(fired_rows) before accumulating into
        # hit_map. For a curved path that passes the same image row more than
        # once (which is exactly the overlap scenario we want to detect) this
        # silently discarded all but the first visit, making every nozzle appear
        # to fire at most once per row. np.add.at accumulates every occurrence.
        fired_img_rows = nozzle_v[firing_steps]
        np.add.at(hit_map, (fired_img_rows, col_idx), 1)

        # ── FIX C: canvas-space accumulation (vectorised over firing steps) ──
        g_pts_all    = (np.einsum('ijk,k->ij', R_mats[firing_steps], local_pos)
                        + pos_vecs[firing_steps])
        c_pts_all    = ((g_pts_all[:, :2] + offset) * SCALE).astype(np.int32)
        in_bounds    = (
            (c_pts_all[:, 0] >= 0) & (c_pts_all[:, 0] < W_px) &
            (c_pts_all[:, 1] >= 0) & (c_pts_all[:, 1] < H_px)
        )
        valid_c      = c_pts_all[in_bounds]
        np.add.at(canvas_hit_map, (valid_c[:, 1], valid_c[:, 0]), 1)

        total_fires += firing_steps.size

        # ---- curved drawing (improved realism) ----
        diff   = np.diff(firing.astype(int))
        starts = np.where(diff == 1)[0] + 1
        if firing[0]:
            starts = np.insert(starts, 0, 0)
        ends   = np.where(diff == -1)[0] + 1
        if firing[-1]:
            ends = np.append(ends, N)

        for s, e in zip(starts, ends):
            g_pts      = (np.einsum('ijk,k->ij', R_mats[s:e], local_pos)
                          + pos_vecs[s:e])
            canvas_pts = ((g_pts[:, :2] + offset) * SCALE).astype(np.int32)

            if len(canvas_pts) > 1:
                cv2.polylines(
                    canvas,
                    [canvas_pts],
                    False,
                    color=0,
                    thickness=1,
                    lineType=cv2.LINE_AA
                )

    print(f"[INFO] Total firings: {total_fires}")

    # =====================================================
    # 7. DISCRETE OVERLAP VISUALIZATION
    # =====================================================
    print("[INFO] Creating discrete overlap mask...")

    masked_img = input_img.copy()

    # TRUE overlap beyond first hit
    effective_overlap = np.maximum(hit_map - 1, 0)
    vis_hits = np.clip(effective_overlap, 0, 10)

    RED_LUT = np.array([
        0, 60, 90, 120, 150, 170,
        190, 210, 230, 245, 255
    ], dtype=np.uint8)

    red_intensity_map = RED_LUT[vis_hits]

    # preserve true black first
    masked_img[is_black] = [0, 0, 0]

    # add red only where real overlap exists
    overlap_pixels = effective_overlap > 0
    masked_img[overlap_pixels, 2] = np.maximum(
        masked_img[overlap_pixels, 2],
        red_intensity_map[overlap_pixels]
    )

    # =====================================================
    # 8. LOGGING (VERY IMPORTANT FOR NEXT STEP)
    # =====================================================
    print("[INFO] Saving logs...")

    np.save("hit_map.npy", hit_map)
    np.save("canvas_hit_map.npy", canvas_hit_map)   # physical-overlap map (world pixels)

    unique, counts = np.unique(hit_map, return_counts=True)

    print("\n=== OVERLAP DIAGNOSTICS ===")
    print("max overlap_count:", int(hit_map.max()))
    print("max true_overlap :", int(np.maximum(hit_map - 1, 0).max()))
    print("pixels with overlap>1:", int(np.sum(hit_map > 1)))
    print("--- canvas-space (physical) ---")
    print("max canvas hit    :", int(canvas_hit_map.max()))
    print("canvas pixels > 1 :", int(np.sum(canvas_hit_map > 1)))
    print("================================")

    dist_df = pd.DataFrame({
        "overlap_count": unique,
        "num_pixels": counts
    })


    # Hard fix for unsigned underflow row
    dist_df.loc[dist_df["overlap_count"] == 0, "true_overlap"] = 0

    def overlap_to_red(v):
        idx = min(int(max(v - 1, 0)), 10)
        return int(RED_LUT[idx])

    dist_df["red_intensity"] = dist_df["overlap_count"].apply(overlap_to_red)

    BASE_THICKNESS = 7.9
    dist_df["relative_thickness"] = dist_df["overlap_count"] * BASE_THICKNESS

    dist_df.to_csv("overlap_distribution.csv", index=False)

    # =====================================================
    # 9. SAVE OUTPUTS
    # =====================================================
    cv2.imwrite("canvas.png", canvas)
    cv2.imwrite("mask.bmp", masked_img)

    print("\n=== DONE ===")
    print("Saved:")
    print("  • canvas.png")
    print("  • mask.bmp")
    print("  • hit_map.npy        (image-space, corrected)")
    print("  • canvas_hit_map.npy (world-space, physical overlaps)")
    print("  • overlap_distribution.csv")


if __name__ == "__main__":
    simulate_solid_fill("O1.txt", "img.bmp")

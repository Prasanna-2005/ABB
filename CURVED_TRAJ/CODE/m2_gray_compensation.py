import numpy as np
import pandas as pd
import cv2


# =====================================================
# PRINTER THICKNESS TABLE (from you)
# =====================================================
GRAY_LEVELS = np.array([216, 176, 136, 104, 64, 24, 0], dtype=np.uint8)
THICKNESS = np.array([0.0, 0.0, 0.7, 1.9, 2.5, 3.5, 7.9], dtype=np.float32)

BASE_THICKNESS = 7.9


def gray_reduce(img_path, overlap_path):
    print("\n=== Gray Reduction Stage ===")

    # -------------------------------------------------
    # 1. LOAD INPUTS
    # -------------------------------------------------
    img = cv2.imread(img_path, cv2.IMREAD_GRAYSCALE)
    if img is None:
        print("[ERROR] img.bmp not found")
        return

    overlap_map = np.load(overlap_path)

    if overlap_map.shape != img.shape:
        print("[ERROR] Shape mismatch between image and overlap map")
        return

    print(f"[INFO] Image size: {img.shape}")

    # -------------------------------------------------
    # 2. PREPARE MASKS
    # -------------------------------------------------
    is_black = img < 128
    overlap_count = overlap_map.astype(np.float32)

    # true overlap beyond first hit
    true_overlap = np.maximum(overlap_count - 1, 0)

    # number of total hits
    total_hits = np.maximum(overlap_count, 1)

    # -------------------------------------------------
    # 3. REQUIRED PER-HIT THICKNESS
    # -------------------------------------------------
    required_thickness = BASE_THICKNESS / total_hits

    # -------------------------------------------------
    # 4. FIND NEAREST GRAY LEVEL (vectorized)
    # -------------------------------------------------
    diff = np.abs(required_thickness[..., None] - THICKNESS[None, None, :])
    best_idx = np.argmin(diff, axis=2)
    compensated_gray = GRAY_LEVELS[best_idx]

    # -------------------------------------------------
    # 5. APPLY ONLY WHERE ORIGINAL WAS BLACK
    # -------------------------------------------------
    output = img.copy()

    # pixels that actually need compensation
    need_comp = (is_black) & (true_overlap > 0)

    output[need_comp] = compensated_gray[need_comp]

    # keep single-hit pixels pure black
    single_hit = (is_black) & (overlap_count == 1)
    output[single_hit] = 0

    # -------------------------------------------------
    # 6. LOGGING (very important for tuning)
    # -------------------------------------------------

    # detailed histogram
    unique_gray, counts_gray = np.unique(output, return_counts=True)
    gray_dist = pd.DataFrame({
        "gray_value": unique_gray,
        "num_pixels": counts_gray
    })

    # -------------------------------------------------
    # 7. SAVE OUTPUT
    # -------------------------------------------------
    cv2.imwrite("M1/img_gray_reduced.bmp", output)

    print("\n=== GRAY REDUCTION DONE ===")
    print("Saved:")
    print("  • img_gray_reduced.bmp")


if __name__ == "__main__":
    gray_reduce("img.bmp", "hit_map.npy")
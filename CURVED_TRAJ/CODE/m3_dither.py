import numpy as np
from PIL import Image

# Load inputs
image = np.array(Image.open("img.bmp").convert("L"))
mask  = np.array(Image.open("mask.bmp").convert("L"))

# Step 1: Gray compensation using hit count from mask
gray = image.copy().astype(np.float32)
over = mask > 1
gray[over] = np.round(255.0 / mask[over])
gray[image == 255] = 255.0
gray = np.clip(gray, 0, 255).astype(np.float32)

# Step 2: Floyd–Steinberg dithering
h, w = gray.shape
for row in range(h):
    for col in range(w):
        old = gray[row, col]
        new = 255.0 if old > 127.5 else 0.0
        gray[row, col] = new
        err = old - new
        if col + 1 < w:
            gray[row, col + 1]     += err * 7 / 16
        if row + 1 < h:
            if col - 1 >= 0:
                gray[row + 1, col - 1] += err * 3 / 16
            gray[row + 1, col]         += err * 5 / 16
            if col + 1 < w:
                gray[row + 1, col + 1] += err * 1 / 16

# Save output
result = np.clip(gray, 0, 255).astype(np.uint8)
Image.fromarray(result).save("mod_img_2.bmp")
print("Done: mod_img_2.bmp saved")
import numpy as np
from PIL import Image

# Load inputs
image = np.array(Image.open("img.bmp").convert("L"))
mask  = np.array(Image.open("mask.bmp").convert("L"))

# mask pixel value = number of hits (or use threshold directly)
# Pixels where mask > 2 are over-hit → set to white
threshold = 2
corrected = image.copy()
corrected[mask > threshold] = 255

# Save output
Image.fromarray(corrected).save("mod_img.bmp")
print("Done: mod_img.bmp saved")
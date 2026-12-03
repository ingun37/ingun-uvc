# Thumbnail training data collector

Open the Xcode project and choose an input image folder and an output folder.
The app reviews images recursively in filename order. Use the left arrow for
negative and the right arrow for positive. Each choice immediately copies the
original image bytes to `output/negative/` or `output/positive/`. The source
folder is never modified.

Output filenames are SHA-256 hashes of the image bytes with the original file
extension. This makes the dataset cumulative: choosing the same output folder
again preserves earlier labels and automatically skips exact duplicates. A
different source folder can be added to the same dataset. The output folder may
be nested inside the input folder; it is excluded from scanning.

The future classifier can read the two class folders directly. Keep training,
validation, and test splits grouped by source recording or game when training.

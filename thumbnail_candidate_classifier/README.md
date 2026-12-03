# Thumbnail candidate classifier

Binary image classifier for the collector's `data/negative/` and
`data/positive/` folders. It fine-tunes a pretrained MobileNetV3 Small head,
selects a probability threshold on validation images, reports untouched test
metrics, and exports a Core ML model. Source images are never modified.

## Setup

Core ML Tools does not currently provide Python 3.15 wheels. Create a separate
Python 3.13 environment, then install dependencies:

```sh
cd thumbnail_candidate_classifier
python3.13 -m venv .venv313
.venv313/bin/python -m pip install -r requirements.txt
```

## Run

```sh
.venv313/bin/python main.py train
.venv313/bin/python main.py export
```

Training writes `runs/baseline/best.pt` and `report.json`. Export writes
`runs/baseline/ThumbnailClassifier.mlpackage`. The Core ML output is a **logit**:
apply sigmoid, then compare with `validation_threshold` in `report.json`.
The input is 224 × 224 RGB, resized with bilinear interpolation directly from
the full frame. Core ML
normalizes the image input internally.

The default stratified 80/10/10 split is by image because the collector stores
only content-hash filenames. Nearby video frames can leak across splits, so
these metrics may be optimistic. Before relying on reported quality, collect
recording/game provenance and hold out whole recordings or games.

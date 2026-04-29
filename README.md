# Graphite Scholar

Graphite Scholar is a native macOS research workflow app for paper retrieval, PDF figure extraction, figure classification, and chart digitization.

## Features

- Premium SwiftUI launch/showcase screen with an animated Graphite Scholar logo.
- Search papers by title, topic, DOI, or arXiv-style terms across Semantic Scholar, Crossref, arXiv, OpenAlex, and Unpaywall.
- Treat Google Scholar as an external link target instead of scraping it.
- Import local PDFs or download open-access PDFs when a provider exposes a PDF URL.
- Extract only detected figure images from PDFs. PDF pages are rendered only as temporary model input; text/caption/table regions are not saved as extraction results.
- Classify extracted figures through a local-first `FigureClassifying` abstraction with a rule-based fallback.
- Queue data-chart figures for digitization.
- Digitize XY curves, scatter plots, and bar charts through axis calibration, ROI marking, foreground color thresholding, CSV export, and JSON project save.
- Export typed data to Excel-compatible `.xls` workbooks: table OCR reconstruction, bar coordinate extraction, scatter point extraction with legend OCR, and line/curve sampling.

## Run

```bash
swift run
```

## Test

```bash
swift test
```

On this machine's Command Line Tools install, `XCTest` is not available, so the test file is guarded with `canImport(XCTest)`. Open the package in a full Xcode toolchain to execute the included unit tests.

## Package

```bash
chmod +x scripts/package_app.sh
./scripts/package_app.sh
```

The packaged app is written to `dist/Graphite Scholar.app`.

## DocLayout-YOLO Layout Backend

Recommended detector for paper figure/table region detection: **DocLayout-YOLO with the DocStructBench weights** (`doclayout_yolo_docstructbench_imgsz1024.pt`). It is a document-layout detector trained for scientific/document regions and usually gives better figure/table boxes than generic rectangle detection or PubLayNet-only models, while still returning captions, formulas, text, headers, and footers that Graphite Scholar can use to reject body-text false positives.

The app calls `scripts/layout_detect_doclayout.py` automatically when the script is present. The Python ML stack is optional and no large model is downloaded unless you explicitly opt in.

Install optional dependencies in your own environment:

```bash
python3 -m pip install doclayout-yolo huggingface_hub
export GRAPHITE_DOCLAYOUT_MODEL="/absolute/path/to/doclayout_yolo_docstructbench_imgsz1024.pt"
```

Runtime knobs:

```bash
export GRAPHITE_DOCLAYOUT_SCRIPT="/absolute/path/to/layout_detect_doclayout.py" # optional override
export GRAPHITE_DOCLAYOUT_CONF="0.25"
export GRAPHITE_DOCLAYOUT_IMGSZ="1024"
```

To allow a one-time Hugging Face download instead of providing a local model path:

```bash
export GRAPHITE_DOCLAYOUT_AUTO_DOWNLOAD="1"
export GRAPHITE_DOCLAYOUT_REPO="juliozhao/DocLayout-YOLO-DocStructBench"
export GRAPHITE_DOCLAYOUT_FILENAME="doclayout_yolo_docstructbench_imgsz1024.pt"
```

The detector writes a unified `PageLayoutResult` JSON shape:

```json
{
  "backend": "DocLayout-YOLO",
  "regions": [
    {
      "label": "Figure",
      "kind": "Figure",
      "score": 0.91,
      "bbox": { "x": 120, "y": 240, "width": 640, "height": 360 },
      "backend": "DocLayout-YOLO",
      "sourceBackend": "DocLayout-YOLO"
    }
  ]
}
```

`label`/`kind`, `bbox`, `score`, and per-region `backend` are preserved by Swift. If DocLayout-YOLO is unavailable, the script emits an empty result and the app continues to the next detector. A Hugging Face DETR fallback can be enabled separately with `GRAPHITE_LAYOUT_ENABLE_DETR=1`, but DocLayout-YOLO is the preferred backend.

## PubLayNet Layout Backend

Graphite Scholar now integrates a PubLayNet-style layout detector through `scripts/publaynet_layout.py`. PubLayNet is used for page region detection and layout classification (`Text`, `Title`, `List`, `Table`, `Figure`), then the Swift app crops detected `Figure` and `Table` regions from rendered PDF pages.

Install the optional Python backend in your own environment:

```bash
python3 -m pip install "layoutparser[layoutmodels]" opencv-python pillow
# install detectron2 following the official Detectron2 instructions for your macOS/Python/PyTorch version
```

Runtime knobs:

```bash
export GRAPHITE_PUBLAYNET_SCRIPT="/absolute/path/to/publaynet_layout.py"
export GRAPHITE_PUBLAYNET_CONFIG="lp://PubLayNet/mask_rcnn_X_101_32x8d_FPN_3x/config"
export GRAPHITE_PUBLAYNET_THRESHOLD="0.55"
export GRAPHITE_PUBLAYNET_DEVICE="cpu"
```

If the Python ML stack is not installed, the app automatically falls back to the next available detector.

## Other Extraction Backends

The project also includes an adapter for AllenAI `pdffigures2`, which is often a better fit for scholarly PDFs because it extracts figures, tables, captions, and bounding boxes directly from PDFs. To use it, generate pdffigures2 JSON separately and point Graphite Scholar at it:

```bash
export GRAPHITE_PDFFIGURES2_JSON="/absolute/path/to/pdffigures2-output.json"
```

`deepfigures-open` is also relevant for neural figure extraction, but it is research code and depends on pdffigures2, so it is best treated as a future backend rather than the default app dependency.

## Notes

This v1 intentionally follows the public WebPlotDigitizer-style workflow conceptually without copying AGPL code. The classifier is swappable: replace `RuleBasedFigureClassifier` with a Core ML or ONNX-backed implementation when a trained model is available.

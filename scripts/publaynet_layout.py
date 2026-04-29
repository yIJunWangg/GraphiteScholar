#!/usr/bin/env python3
"""Run PubLayNet-compatible page layout detection for Graphite Scholar.

This script intentionally lives outside the Swift binary because PubLayNet
models are commonly consumed through Python tooling such as LayoutParser and
Detectron2. The Swift app calls it when available and falls back gracefully when
the Python model stack is not installed.
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path


LABEL_MAP = {
    0: "Text",
    1: "Title",
    2: "List",
    3: "Table",
    4: "Figure",
}


def fail(message: str, code: int = 2) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(code)


def main() -> None:
    if len(sys.argv) != 3:
        fail("Usage: publaynet_layout.py <page-image.png> <output.json>")

    image_path = Path(sys.argv[1])
    output_path = Path(sys.argv[2])
    if not image_path.exists():
        fail(f"Input image not found: {image_path}")

    try:
        import cv2
        import layoutparser as lp
    except Exception as exc:  # pragma: no cover - depends on local ML stack
        fail(
            "PubLayNet backend unavailable. Install layoutparser[layoutmodels], "
            "detectron2, opencv-python, and Pillow, or set GRAPHITE_PUBLAYNET_SCRIPT "
            f"to a compatible detector. Import error: {exc}"
        )

    config = os.environ.get(
        "GRAPHITE_PUBLAYNET_CONFIG",
        "lp://PubLayNet/mask_rcnn_X_101_32x8d_FPN_3x/config",
    )
    threshold = float(os.environ.get("GRAPHITE_PUBLAYNET_THRESHOLD", "0.55"))
    device = os.environ.get("GRAPHITE_PUBLAYNET_DEVICE")

    image = cv2.imread(str(image_path))
    if image is None:
        fail(f"Unable to read image: {image_path}")

    model_kwargs = {
        "config_path": config,
        "label_map": LABEL_MAP,
        "extra_config": ["MODEL.ROI_HEADS.SCORE_THRESH_TEST", threshold],
    }
    if device:
        model_kwargs["device"] = device

    model = lp.models.Detectron2LayoutModel(**model_kwargs)
    layout = model.detect(image)

    regions = []
    for block in layout:
        label = block.type if isinstance(block.type, str) else LABEL_MAP.get(block.type, "Unknown")
        score = float(getattr(block, "score", 0.0) or 0.0)
        x1, y1, x2, y2 = block.coordinates
        regions.append(
            {
                "kind": label,
                "score": score,
                "bbox": {
                    "x": float(x1),
                    "y": float(y1),
                    "width": float(x2 - x1),
                    "height": float(y2 - y1),
                },
            }
        )

    output_path.write_text(
        json.dumps({"backend": "PubLayNet/LayoutParser", "regions": regions}, indent=2),
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()

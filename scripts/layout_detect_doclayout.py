#!/usr/bin/env python3
"""DocLayout-YOLO / DETR layout detector for Graphite Scholar.

Usage:
  python3 layout_detect_doclayout.py page.png output.json

Recommended backend for scholarly figure/table region detection:
  pip install doclayout-yolo huggingface_hub
  export GRAPHITE_DOCLAYOUT_MODEL=/absolute/path/to/doclayout_yolo_docstructbench_imgsz1024.pt
  # Optional: auto (default), mps, cpu, cuda, cuda:0
  export GRAPHITE_DOCLAYOUT_DEVICE=auto

Fallback backend:
  pip install transformers torch pillow

The script never fabricates regions. It does not download model weights unless
GRAPHITE_DOCLAYOUT_AUTO_DOWNLOAD=1 is set, allowing the Swift app to fall back
to PubLayNet/Vision on machines without the optional Python ML stack.
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

cache_root = Path(os.environ.get("GRAPHITE_DOCLAYOUT_CACHE", "/tmp/graphite-scholar-doclayout-cache"))
cache_root.mkdir(parents=True, exist_ok=True)
os.environ.setdefault("MPLCONFIGDIR", str(cache_root / "matplotlib"))
os.environ.setdefault("YOLO_CONFIG_DIR", str(cache_root / "ultralytics"))
os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
(cache_root / "matplotlib").mkdir(parents=True, exist_ok=True)
(cache_root / "ultralytics").mkdir(parents=True, exist_ok=True)


LABEL_MAP = {
    "title": "Title",
    "plain text": "Text",
    "plain_text": "Text",
    "text": "Text",
    "abandon": "Text",
    "figure": "Figure",
    "picture": "Figure",
    "table": "Table",
    "table caption": "Caption",
    "table_caption": "Caption",
    "table-caption": "Caption",
    "table footnote": "Caption",
    "table_footnote": "Caption",
    "figure caption": "Caption",
    "figure_caption": "Caption",
    "figure-caption": "Caption",
    "caption": "Caption",
    "formula": "Formula",
    "isolate formula": "Formula",
    "isolate_formula": "Formula",
    "formula caption": "Caption",
    "formula_caption": "Caption",
    "header": "Header",
    "footer": "Footer",
}


def normalize_label(label: str) -> str:
    return LABEL_MAP.get(str(label).strip().lower(), "Unknown")


def bool_env(name: str) -> bool:
    return os.environ.get(name, "").strip().lower() in {"1", "true", "yes", "on"}


def resolve_torch_device() -> str:
    requested = os.environ.get("GRAPHITE_DOCLAYOUT_DEVICE", "auto").strip().lower()
    if requested and requested != "auto":
        return requested
    try:
        import torch

        if getattr(torch.backends, "mps", None) is not None and torch.backends.mps.is_available():
            return "mps"
        if torch.cuda.is_available():
            return "cuda"
    except Exception:
        pass
    return "cpu"


def requested_torch_device() -> str:
    return os.environ.get("GRAPHITE_DOCLAYOUT_DEVICE", "auto").strip().lower() or "auto"


def log_device_choice(backend: str, device: str, model_path: str | None = None) -> None:
    model_note = f", model={model_path}" if model_path else ""
    print(
        f"{backend} using torch device={device} (requested={requested_torch_device()}{model_note})",
        file=sys.stderr,
    )


def region(kind: str, score: float, box: list[float], backend: str) -> dict:
    x1, y1, x2, y2 = [float(v) for v in box]
    label = normalize_label(kind)
    return {
        "label": label,
        "kind": label,
        "score": float(score),
        "bbox": {
            "x": min(x1, x2),
            "y": min(y1, y2),
            "width": abs(x2 - x1),
            "height": abs(y2 - y1),
        },
        "backend": backend,
        "sourceRegions": [],
        "mergedRegionCount": 1,
        "caption": "",
        "sourceBackend": backend,
        "isCaptionLinked": False,
        "rejectedReason": None,
    }


def run_doclayout_yolo(page_path: Path) -> list[dict]:
    from doclayout_yolo import YOLOv10

    backend = "DocLayout-YOLO"
    model_path = os.environ.get("GRAPHITE_DOCLAYOUT_MODEL")
    if not model_path:
        local_model = Path(__file__).resolve().parents[1] / "Models" / "doclayout_yolo_docstructbench_imgsz1024.pt"
        if local_model.exists():
            model_path = str(local_model)
    if not model_path:
        if not bool_env("GRAPHITE_DOCLAYOUT_AUTO_DOWNLOAD"):
            raise RuntimeError(
                "GRAPHITE_DOCLAYOUT_MODEL is not set. To allow a one-time Hugging Face "
                "download, set GRAPHITE_DOCLAYOUT_AUTO_DOWNLOAD=1."
            )
        from huggingface_hub import hf_hub_download

        model_path = hf_hub_download(
            repo_id=os.environ.get("GRAPHITE_DOCLAYOUT_REPO", "juliozhao/DocLayout-YOLO-DocStructBench"),
            filename=os.environ.get("GRAPHITE_DOCLAYOUT_FILENAME", "doclayout_yolo_docstructbench_imgsz1024.pt"),
        )
    if not Path(model_path).exists():
        raise RuntimeError(f"DocLayout-YOLO model file not found: {model_path}")

    model = YOLOv10(model_path)
    image_size = int(os.environ.get("GRAPHITE_DOCLAYOUT_IMGSZ", "1024"))
    confidence = float(os.environ.get("GRAPHITE_DOCLAYOUT_CONF", "0.25"))
    device = resolve_torch_device()
    log_device_choice(backend, device, model_path)
    try:
        results = model.predict(str(page_path), imgsz=image_size, conf=confidence, device=device, verbose=False)
    except Exception as device_error:
        if device == "cpu" or os.environ.get("GRAPHITE_DOCLAYOUT_DEVICE", "auto").strip().lower() != "auto":
            raise
        print(f"DocLayout-YOLO device {device} failed, retrying on CPU: {device_error}", file=sys.stderr)
        device = "cpu"
        results = model.predict(str(page_path), imgsz=image_size, conf=confidence, device=device, verbose=False)
    names = getattr(model, "names", {})
    output: list[dict] = []
    for result in results:
        boxes = getattr(result, "boxes", None)
        if boxes is None:
            continue
        for box in boxes:
            cls_index = int(box.cls[0].item())
            label = names.get(cls_index, str(cls_index)) if isinstance(names, dict) else str(cls_index)
            confidence = float(box.conf[0].item())
            xyxy = box.xyxy[0].tolist()
            output.append(region(label, confidence, xyxy, f"{backend} ({device})"))
    return output


def run_detr_fallback(page_path: Path) -> list[dict]:
    from PIL import Image
    from transformers import AutoImageProcessor, AutoModelForObjectDetection
    import torch

    backend = "DETR layout fallback"
    device = resolve_torch_device()
    model_id = os.environ.get("GRAPHITE_DETR_LAYOUT_MODEL", "cmarkea/detr-layout-detection")
    log_device_choice(backend, device, model_id)
    image = Image.open(page_path).convert("RGB")
    processor = AutoImageProcessor.from_pretrained(model_id)
    model = AutoModelForObjectDetection.from_pretrained(model_id).to(device)
    inputs = processor(images=image, return_tensors="pt")
    inputs = {key: value.to(device) for key, value in inputs.items()}
    try:
        with torch.no_grad():
            outputs = model(**inputs)
    except Exception as device_error:
        if device == "cpu" or os.environ.get("GRAPHITE_DOCLAYOUT_DEVICE", "auto").strip().lower() != "auto":
            raise
        print(f"DETR layout fallback device {device} failed, retrying on CPU: {device_error}", file=sys.stderr)
        device = "cpu"
        model = model.to(device)
        inputs = {key: value.to(device) for key, value in inputs.items()}
        with torch.no_grad():
            outputs = model(**inputs)
    target_sizes = torch.tensor([image.size[::-1]], device=device)
    detections = processor.post_process_object_detection(outputs, threshold=0.35, target_sizes=target_sizes)[0]
    id2label = model.config.id2label
    output: list[dict] = []
    for score, label, box in zip(detections["scores"], detections["labels"], detections["boxes"]):
        output.append(region(id2label[int(label.item())], float(score.item()), box.detach().cpu().tolist(), f"{backend} ({device})"))
    return output


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: layout_detect_doclayout.py page.png output.json", file=sys.stderr)
        return 2

    page_path = Path(sys.argv[1])
    output_path = Path(sys.argv[2])
    if not page_path.exists():
        print(f"page image not found: {page_path}", file=sys.stderr)
        return 2

    backend = "DocLayout-YOLO"
    try:
        regions = run_doclayout_yolo(page_path)
    except Exception as primary_error:
        if bool_env("GRAPHITE_LAYOUT_ENABLE_DETR"):
            try:
                backend = "DETR layout fallback"
                regions = run_detr_fallback(page_path)
            except Exception as fallback_error:
                backend = f"DocLayout unavailable: {primary_error}; DETR unavailable: {fallback_error}"
                regions = []
        else:
            backend = f"DocLayout unavailable: {primary_error}"
            regions = []

    output_path.write_text(json.dumps({"backend": backend, "regions": regions}, indent=2), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

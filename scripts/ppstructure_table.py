#!/usr/bin/env python3
"""Graphite Scholar PP-Structure table helper placeholder.

Usage:
  python3 ppstructure_table.py table.png output.json

When PaddleOCR/PP-Structure is installed, replace the fallback with table
structure recognition and emit cell rows. The current fallback returns an empty
table so the Swift Vision OCR path remains active.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: ppstructure_table.py table.png output.json", file=sys.stderr)
        return 2

    image_path = Path(sys.argv[1])
    output_path = Path(sys.argv[2])
    if not image_path.exists():
        print(f"table image not found: {image_path}", file=sys.stderr)
        return 2

    output_path.write_text(json.dumps({"backend": "PP-Structure helper not configured", "rows": []}), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

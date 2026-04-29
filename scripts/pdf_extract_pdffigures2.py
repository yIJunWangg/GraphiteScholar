#!/usr/bin/env python3
"""Graphite Scholar pdffigures2 adapter placeholder.

pdffigures2 is a Scala/JVM tool. In production this adapter should invoke the
local pdffigures2 jar and normalize its output into Graphite Scholar layout JSON.
For now it validates inputs and emits an empty result so Swift can fall back.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: pdf_extract_pdffigures2.py paper.pdf output.json", file=sys.stderr)
        return 2

    pdf_path = Path(sys.argv[1])
    output_path = Path(sys.argv[2])
    if not pdf_path.exists():
        print(f"pdf not found: {pdf_path}", file=sys.stderr)
        return 2

    output_path.write_text(json.dumps([]), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

# Graphite Scholar Agent Brief

## Project Goal

Graphite Scholar is a native macOS research workflow app that helps a user move from a paper query or local PDF to usable extracted data. The intended end-to-end workflow is:

1. Search academic metadata sources or import local PDFs.
2. Save papers into a lightweight library and download/import open-access PDFs.
3. Detect and extract only meaningful figures and tables from PDF pages.
4. Classify extracted items as data charts, tables, diagrams, microscopy/images, text/equations, or unknown.
5. Send data-bearing charts and tables into a digitizer queue.
6. Digitize XY curves, scatter plots, bar charts, and tables with inspectable calibration, preview, manual correction, and export.
7. Export reliable CSV and Excel-compatible workbooks, with enough status messaging and tests to make the workflow trustworthy.

The project should feel like a complete research utility rather than a visual demo. Accuracy, recoverability, and clear user feedback matter more than adding more providers or decorative UI.

## Current Digitizer Contract

The Digitizer must keep image-space detection and data-space mapping separate:

- Detection produces `DetectedSeries` / `DetectedPoint` pixel candidates from the original chart bitmap, selected series colors, optional ROI, and legend exclusion only.
- Axis calibration maps existing detected pixels into `DigitizedSeries` / `DigitizedPoint` values; changing X/Y calibration may change x/y numbers but must not change detected pixel count, pixel coordinates, or series membership.
- Preview may show pixel points before calibration is complete. Export stays disabled until calibration is usable and those pixels have been mapped.
- Manual Option-click additions are stored first as pixel candidates, then remapped whenever calibration changes.
- Future digitizer work should preserve this boundary unless the user explicitly asks to redesign the workflow.

## Current Optimization Targets

- Search uses app-configured SerpAPI keys first, then `SERPAPI_API_KEY`, and must clearly fall back to open metadata sources when Scholar ranking is unavailable.
- Campus Access uses a persistent WebKit browser session for user-authorized school/publisher access. It must not store school passwords.
- Chart exports should use detected or user-edited axis labels as CSV/Excel headers, with `x`/`y` as fallback.
- Composite detected figures should be split into conservative single-plot queue items when a clear whitespace separator exists; ambiguous crops should stay intact.
- Image-heavy UI should prefer downsampled thumbnails and per-page extraction should release page render resources promptly.

## Current Shape

- App platform: Swift Package executable for macOS 13+, SwiftUI UI, PDFKit/Vision/AppKit/CoreGraphics/CoreImage/CoreML available.
- Main state hub: `Sources/GraphiteScholar/ScholarStore.swift`.
- UI tabs: Search, Library, Figures, Digitizer.
- Search providers: Semantic Scholar, Crossref, arXiv, OpenAlex, Unpaywall, optional SerpAPI-backed Google Scholar ranking.
- Extraction backends: optional DocLayout-YOLO script, pdffigures2 JSON, optional PubLayNet/LayoutParser, Vision rectangle fallback.
- Digitizer: series color detection, legend OCR attempts, guided axis calibration, preview/edit, CSV and Excel-style XML export.
- Tests: currently minimal and guarded by `canImport(XCTest)`.

## Parallel Subthreads

Active explorer subthreads created for this project pass:

- Search, Library, and Paper I/O: `019dd6d1-e6c2-7fc2-84cc-ab6540700349`
- PDF Layout, Figure/Table Extraction, and Classification: `019dd6d1-e701-7061-8891-9aa7ed71193c`
- Digitizer UX and Chart Extraction Algorithms: `019dd6d1-e723-7581-9a1c-74e844bcd691`
- Data Export, Tests, Packaging, and Engineering Quality: `019dd6d1-e712-7cc1-b059-020d4d8a779e`

### Thread 1: Search, Library, and Paper I/O

Owner focus:
- `Sources/GraphiteScholar/SearchService.swift`
- `Sources/GraphiteScholar/SearchView.swift`
- `Sources/GraphiteScholar/LibraryView.swift`
- `Sources/GraphiteScholar/PaperIO.swift`
- Search/library portions of `Sources/GraphiteScholar/ScholarStore.swift`

Goals:
- Make search result normalization, ranking, dedupe, provider attribution, DOI/arXiv handling, and error states reliable.
- Make PDF download/import/drop workflows predictable and user-visible.
- Preserve enough metadata to trace where each paper and PDF came from.

Initial risks to investigate:
- Google Scholar/SerpAPI results are represented as `.semanticScholar`, which can blur provider attribution.
- Search failures from one provider should not hide useful results from others, but provider-specific diagnostics should remain visible.
- Saved metadata without a local PDF needs a clear next action.

First worker tasks:
- Add persistent library storage for `papers` and `figures`, including missing-file handling for stale local PDF/image URLs.
- Add a single dedupe path used by save, download, import, and drag/drop: DOI first, then normalized title, then local PDF path.
- Fix Scholar attribution with either `.googleScholar` or a separate ranking/source field.
- Validate downloaded files as real PDFs before saving and surfacing them for extraction.
- Add a library row action for saved metadata records that still have `pdfURL`.

### Thread 2: PDF Layout, Figure/Table Extraction, and Classification

Owner focus:
- `Sources/GraphiteScholar/FigureExtractor.swift`
- `Sources/GraphiteScholar/LayoutAnalysis.swift`
- `Sources/GraphiteScholar/FiguresView.swift`
- `scripts/layout_detect_doclayout.py`
- `scripts/pdf_extract_pdffigures2.py`
- `scripts/ppstructure_table.py`
- `scripts/publaynet_layout.py`

Goals:
- Extract the right visual regions from PDFs with stable coordinates, captions, and backend provenance.
- Avoid false positives from body text, references, headers, footers, and page decorations.
- Improve figure/table classification enough that the digitizer queue is useful without excessive manual correction.

Recommended detector:
- Prefer DocLayout-YOLO with DocStructBench weights (`doclayout_yolo_docstructbench_imgsz1024.pt`) for paper figure/table region detection. It is better aligned with scholarly document regions than the Vision rectangle fallback and generally more useful than PubLayNet-only detection for mixed scientific figures, tables, captions, and formulas.
- Keep it optional: set `GRAPHITE_DOCLAYOUT_MODEL` to a local weight file, or explicitly opt into download with `GRAPHITE_DOCLAYOUT_AUTO_DOWNLOAD=1`. Do not make the app download large weights by default.
- Detector adapters should emit the unified `PageLayoutResult` contract: top-level `backend`, and per-region `label`/`kind`, `bbox`, `score`, `backend`/`sourceBackend`.

Initial risks to investigate:
- Backend coordinate systems may differ, especially between rendered page pixels and pdffigures2 PDF coordinates.
- Captions are often missing or synthetic, which weakens classification and user trust.
- Vision rectangle fallback can produce attractive but wrong crops.

First worker tasks:
- Implement caption-to-figure/table linking from detected `Caption` regions and store linked caption state.
- Fix pdffigures2 integration so PDF-space boxes are converted to rendered image pixels before crop.
- Preserve backend failure reasons instead of losing them through `try?` fallback.
- Add debug metadata/overlay in figure preview: backend, bbox, source regions, caption linked state.
- Add coordinate fixture tests for Vision, PubLayNet/DocLayout JSON, and pdffigures2 boundaries.

### Thread 3: Digitizer UX and Chart Extraction Algorithms

Owner focus:
- `Sources/GraphiteScholar/DigitizerView.swift`
- `Sources/GraphiteScholar/DigitizerEngine.swift`
- Digitizer models in `Sources/GraphiteScholar/Models.swift`
- Digitizer portions of `Sources/GraphiteScholar/ScholarStore.swift`

Goals:
- Make the chart digitization workflow understandable and hard to misuse.
- Improve axis calibration, ROI handling, series selection, legend handling, marker/curve extraction, and preview editing.
- Ensure extracted data is reproducible and visibly tied to the selected chart image.

Initial risks to investigate:
- Calibration assumes axis-aligned charts and only two points per axis.
- Series detection may confuse labels/axes/gridlines with data, especially for low-saturation charts.
- Preview editing updates points, but workflow state and export readiness need careful consistency.

First worker tasks:
- Add calibration validation for zero-distance points and invalid log-axis values.
- Fix Vision legend OCR bbox conversion before sampling colors.
- Make ROI an explicit visible tool with set, in-progress, and clear states.
- Add JSON project loading to pair with the existing project save.
- Improve curve sampling with a mask cleanup and x-bucket/median or skeleton-style pass before export.

### Thread 4: Data Export, Tests, Packaging, and Engineering Quality

Owner focus:
- `Sources/GraphiteScholar/DataExtractionEngine.swift`
- `Tests/GraphiteScholarTests/GraphiteScholarTests.swift`
- `Package.swift`
- `scripts/package_app.sh`
- `dist/` packaging behavior

Goals:
- Make CSV and Excel-compatible exports valid, inspectable, and named consistently.
- Add focused tests for algorithms, parsing, mapping, XML escaping, and failure cases.
- Keep packaging scripts aligned with runtime resources and optional Python backends.

Initial risks to investigate:
- Excel export is SpreadsheetML saved as `.xls`; this is acceptable for compatibility, but should be named/documented and tested.
- Table OCR and grid reconstruction are heuristic and need fixtures or golden tests.
- `dist/` is generated output and should not become the source of truth.

First worker tasks:
- Decide and document export format: keep "Excel-compatible .xls" or introduce a true `.xlsx` writer.
- Expose the workbook XML generator enough to test escaping, sheet names, empty workbooks, and numeric cell typing.
- Make extraction helpers testable where needed: table grid builder, connected components, bar/scatter/curve synthetic cases.
- Harden `scripts/package_app.sh`: run tests/build checks, clean generated intermediates, verify bundle resources.
- Add explicit development signing/verification steps or document that packaging is local-only.

## Phase Plan

### Phase 1: Make the Workflow Durable

- Persist the library and extracted figure index.
- Add unified dedupe across all paper ingestion paths.
- Make PDF download/import validation explicit.
- Add project loading for saved digitizer JSON.

### Phase 2: Make Extraction Explainable

- Link captions.
- Normalize coordinate systems.
- Surface backend provenance, bbox details, and analyzer failures.
- Add a small regression fixture set.

### Phase 3: Make Digitization Trustworthy

- Tighten calibration validation.
- Make ROI and legend handling explicit.
- Improve curve/marker extraction and preview edit consistency.
- Cover mapping and extraction behavior with tests.

### Phase 4: Make Export and Packaging Shippable

- Clarify `.xls` versus `.xlsx`.
- Add export and XML tests.
- Harden packaging, bundle validation, and signing assumptions.

## Coordination Rules

- Keep each worker's write set narrow and announce changed files.
- Do not rewrite shared models unless the affected threads agree on the contract.
- Preserve user changes and generated assets unless explicitly asked to replace them.
- Prefer small, verifiable improvements over broad rewrites.
- Add tests near the risk being reduced; do not add test scaffolding that cannot run locally.
- After each thread finishes a patch, run the most relevant command available, usually `swift test` or a narrower script-level check.

## Definition of Done for the Larger Project

- A user can search or import a PDF, extract figures/tables, classify them, digitize at least one chart type, review the result, and export data without hidden manual file edits.
- Failures explain what happened and what the user can do next.
- Optional ML/Python backends degrade gracefully when missing.
- Core coordinate conversion, DOI detection, extraction heuristics, CSV/Excel generation, and digitizer mapping have tests.
- README and this agent brief stay aligned with the actual app behavior.

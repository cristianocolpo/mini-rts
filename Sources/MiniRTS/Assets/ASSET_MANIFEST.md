# Asset Manifest

This project now supports generated and external assets.

Rules:
- Generated artwork belongs under `Generated/`.
- Third-party assets belong under `External/`.
- Every third-party asset must list source URL, author, license, and any required attribution before it is referenced by code.
- Generated assets should list the prompt intent and destination use.

Generated starter pack:

| File | Type | Source | License/Use | Intended use |
| --- | --- | --- | --- | --- |
| `Generated/Textures/diadochi-terrain-atlas.png` | Texture atlas | Codex image generation | Project-generated original | Terrain, fields, stone, water texture reference |
| `Generated/Models/diadochi-unit-art-sheet.png` | Model art sheet | Codex image generation | Project-generated original | 3D unit modeling/texture reference |
| `Generated/Models/diadochi-building-art-sheet.png` | Building art sheet | Codex image generation | Project-generated original | 3D building modeling/texture reference |
| `Generated/GUI/diadochi-gui-atlas.png` | GUI atlas | Codex image generation | Project-generated original | Menu/HUD panel and button visual reference |

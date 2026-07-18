# AGENTS.md

## Project goal

Build a native macOS historical RTS prototype using Swift + MetalKit.

The prototype can now grow beyond the original tiny/voxel scope.
The target look is closer to a polished ancient-world RTS such as 0 A.D., while using original artwork and respecting asset licenses.

Target:
- Use generated and external assets when they improve the result.
- Prefer original project-owned artwork generated for this repo unless a third-party asset has a clear compatible license.
- 3D models, textures, terrain artwork, building artwork, UI panels, icons, audio, and reference packs are allowed.
- Keep gameplay code readable even if the asset pipeline grows.
- No ECS framework unless explicitly approved.
- Avoid third-party code dependencies unless they are clearly needed and approved.
- The map may remain grid-backed for gameplay, but visuals can use textured terrain and 3D/asset-backed models.
- Pathfinding is BFS flow field by default unless a later design explicitly changes it.

## Hard rules

- Do not add unlicensed or ambiguously licensed third-party assets.
- Track asset source, license, and intended use in the project asset manifest.
- Generated artwork should be saved inside the workspace before being referenced by code.
- Do not create more code files unless the split clearly keeps the project easier to read.
- Do not create a new code file for a tiny helper.
- Do not add unrelated gameplay features.
- Do not introduce architecture patterns unless necessary.
- Avoid protocols, generics, and complex class hierarchies in gameplay code.
- Keep functions short and readable.
- After every change, explain what changed in simple terms.
- Prefer simple arrays and structs for simulation state.
- Do not optimize prematurely.
- Never rewrite the whole project unless explicitly asked.

## File organization

- Keep `main.swift` small: app startup and top-level wiring only.
- Split files by plain responsibility, not architecture pattern.
- Good split candidates:
  - model/data structs
  - simulation/game rules
  - rendering
  - asset loading and metadata
  - input/view UI
  - debug/stress tests
- Avoid manager/system/framework naming unless the code already needs it.
- Keep one Metal shader file until the asset-backed renderer clearly needs more.
- Keep generated project art under `Sources/MiniRTS/Assets/Generated/`.
- Keep third-party art under `Sources/MiniRTS/Assets/External/` with license notes.

## Codex behavior

- Inspect only the relevant files or symbols before editing.
- Use `rg` to find code instead of reading the whole project when possible.
- Keep explanations short: 2-4 bullets after a change.
- Do not paste large code blocks unless requested.

## Build commands

Use Xcode project or Swift Package only if necessary.
Prefer a minimal macOS MetalKit app.

## Style

Readable Swift.
Small functions.
Comments only where they explain non-obvious logic.

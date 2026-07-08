# AGENTS.md

## Project goal

Build a tiny native macOS RTS prototype using Swift + MetalKit.

The goal is not to create a complete engine.
The goal is to keep the code extremely small and understandable.

Target:
- A small set of Swift files instead of one huge file.
- One Metal shader file.
- Target 5-7 Swift files.
- Hard cap 8 Swift files unless explicitly approved.
- Prefer Swift files under 700 lines.
- A Swift file may reach 1000 lines temporarily, but split it before adding unrelated behavior.
- No ECS framework.
- No third-party dependencies.
- No 3D assets.
- Units are simple 2D quads/circles.
- Map is a 2D grid.
- Pathfinding is BFS flow field, not A*.
- Prioritize clarity over abstraction.

## Hard rules

- Do not create more files unless the split clearly keeps the project easier to read.
- Do not create a new file for a tiny helper.
- Do not add features not requested.
- Do not introduce architecture patterns unless necessary.
- Avoid protocols, generics, and complex class hierarchies.
- Keep functions short and readable.
- After every change, explain what changed in simple terms.
- Prefer simple arrays and structs.
- Do not optimize prematurely.
- Never rewrite the whole project unless explicitly asked.

## File organization

- Keep `main.swift` small: app startup and top-level wiring only.
- Split files by plain responsibility, not architecture pattern.
- Good split candidates:
  - model/data structs
  - simulation/game rules
  - rendering
  - input/view UI
  - debug/stress tests
- Avoid manager/system/framework naming unless the code already needs it.
- Keep one Metal shader file unless explicitly asked.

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

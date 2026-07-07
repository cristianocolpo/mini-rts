# AGENTS.md

## Project goal

Build a tiny native macOS RTS prototype using Swift + MetalKit.

The goal is not to create a complete engine.
The goal is to keep the code extremely small and understandable.

Target:
- One Swift file for the game logic and rendering setup.
- One Metal shader file.
- Maximum 800 lines of code initially.
- No ECS framework.
- No third-party dependencies.
- No 3D assets.
- Units are simple 2D quads/circles.
- Map is a 2D grid.
- Pathfinding is BFS flow field, not A*.
- Prioritize clarity over abstraction.

## Hard rules

- Do not create more files unless explicitly asked.
- Do not add features not requested.
- Do not introduce architecture patterns unless necessary.
- Avoid protocols, generics, and complex class hierarchies.
- Keep functions short and readable.
- After every change, explain what changed in simple terms.
- Prefer simple arrays and structs.
- Do not optimize prematurely.
- Never rewrite the whole project unless explicitly asked.

## Build commands

Use Xcode project or Swift Package only if necessary.
Prefer a minimal macOS MetalKit app.

## Style

Readable Swift.
Small functions.
Comments only where they explain non-obvious logic.
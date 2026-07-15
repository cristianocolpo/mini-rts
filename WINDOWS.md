# Windows native port

The Windows target is a native Swift executable with a Win32/Direct3D 11 frontend. It can run its own single-player simulation, host a match, or join a Windows/macOS host over ENet/UDP.

Map generation, units, buildings, resources, BFS flow fields, economy, construction, production, garrisoning, upgrades, combat, and match results live in the shared `MiniRTSCore` module. Commands, handshake, recovery keyframes, and the final state are reliable. Frequent world snapshots use ENet's sequenced unreliable UDP channel so a delayed update never blocks newer state.

## Requirements

- Windows 10 or newer.
- A Direct3D 11-capable GPU. The frontend falls back to the Windows WARP software renderer.

Music uses the licensed OGG/Vorbis files shipped with the game. Some Windows installations need Microsoft's [Web Media Extensions](https://apps.microsoft.com/detail/9N5TDP8VCMHS) to decode them; Windows N also needs the [Media Feature Pack](https://support.microsoft.com/en-US/Windows/Experience/Platform-variants/media-feature-pack-for-windows-n). If the files or codec are unavailable, the client keeps running without music.

The downloadable GitHub Actions artifact includes the executable, Swift runtime DLLs, game assets, and license notes. Building from source additionally requires Swift for Windows, the Visual Studio C++ toolchain, and the Windows SDK.

ENet is already vendored under `Vendor/ENet`; no separate network library installation is required.

## Build on Windows

From the repository root:

```powershell
swift build -c release --product MiniRTSWindows
swift run -c release MiniRTSWindows
```

Launch modes:

```powershell
# Single player (also the default when no arguments are provided)
swift run -c release MiniRTSWindows --single-player

# Host a cross-platform match
swift run -c release MiniRTSWindows --host --port 7777

# Join a Windows or macOS host
swift run -c release MiniRTSWindows --join 192.168.1.20 --port 7777
```

## Start the host on macOS

```bash
swift run MiniRTS
```

Choose **Host online** in the main menu, then join from Windows using the Mac's LAN IPv4 address. A Windows host can be joined in the same way. The host firewall must allow incoming UDP traffic on the selected port.

## Windows controls

- Left click: select a friendly unit; Shift + left click toggles additional units.
- Right click enemy: attack it.
- Right click resource with a worker selected: gather it.
- Right click friendly building: garrison selected units.
- Right click ground: move.
- Shift + right click ground: attack-move.
- S: stop selected units.
- H: hold position.
- F1–F11, then right click: place Oikos, Stratopedon, Pyrgos, Campo, Allevamento, Palizzata, Mura, Miniera, Deposito, Porto, or Scuola with selected workers.
- 1–4 with a building selected: produce the corresponding unit.
- Shift + 1–4: upgrade the corresponding unit type.
- U: upgrade the selected building.
- C: cancel the selected building's current production queue item.
- E: eject its garrison.
- Arrow keys: move the isometric camera.
- Q/R: rotate the camera.
- Mouse wheel: zoom.
- Escape: close the client.

## Current scope

- Multiplayer is cooperative and host-authoritative: connected players share control of the player's faction.
- Connection is LAN/direct IPv4. There is no public lobby, relay, account system, or NAT traversal yet.
- Treat it as a trusted-LAN prototype: peers are not authenticated and traffic is not encrypted. Do not port-forward or expose UDP `7777` to the public Internet.
- Full snapshots currently run at 10 Hz without visual interpolation. A compact binary/delta format is a later optimization for very large stress-test matches.
- The native Windows gameplay loop, hosting, and isometric 3D renderer are implemented. Asset-backed meshes/textures, the full construction HUD/menu, fog of war, and the map editor still need their dedicated Windows frontend pass.
- The headless Windows AI intentionally uses a simpler deterministic economy and group-attack policy than the adaptive macOS AI. Host migration is not supported.

## Verification

Run these on both macOS and Windows after changing the shared protocol:

```powershell
swift run ProtocolTests
swift build --product MiniRTSWindows
```

`ProtocolTests` checks validation and JSON round-tripping, deterministic world/simulation behavior, gathering and command rejection, plus a real ENet loopback handshake, reliable commands, a fragmented maximum-size snapshot, recovery/final snapshots, and the match-end message.

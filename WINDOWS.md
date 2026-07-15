# Windows cross-play prototype

The Windows target is a native Swift executable with a small Win32/Direct3D 11 frontend. It joins a macOS-hosted match over ENet/UDP and renders the authoritative game state in a tactical top-down view.

Commands, handshake, match results, recovery keyframes, and the final state are reliable. Frequent world snapshots use ENet's sequenced unreliable UDP channel so a delayed update never blocks newer state; a reliable recovery snapshot is sent periodically.

## Requirements

- Windows 10 or newer.
- Swift for Windows with the Visual Studio C++ toolchain and Windows SDK.
- A Direct3D 11-capable GPU. The frontend falls back to the Windows WARP software renderer.

ENet is already vendored under `Vendor/ENet`; no separate network library installation is required.

## Build on Windows

From the repository root:

```powershell
swift build -c release --product MiniRTSWindows
swift run -c release MiniRTSWindows --join 192.168.1.20
```

Use `--port PORT` after the host address when the host does not use UDP port `7777`.

## Start the host on macOS

```bash
swift run MiniRTS
```

Choose **Host online** in the main menu, then join from Windows using the Mac's LAN IPv4 address. The host firewall must allow incoming UDP traffic on port `7777`.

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
- Escape: close the client.

## Current scope

- Multiplayer is cooperative and host-authoritative: connected players share control of the player's faction.
- Connection is LAN/direct IPv4. There is no public lobby, relay, account system, or NAT traversal yet.
- Treat it as a trusted-LAN prototype: peers are not authenticated and traffic is not encrypted. Do not port-forward or expose UDP `7777` to the public Internet.
- Full snapshots currently run at 10 Hz without visual interpolation. A compact binary/delta format is a later optimization for very large stress-test matches.
- The macOS game remains the match host and full Metal client. The first Windows target is an online tactical client; its full 3D renderer, menus, construction HUD, audio, single-player simulation, and Windows hosting remain later milestones.

## Verification

Run these on both macOS and Windows after changing the shared protocol:

```powershell
swift run ProtocolTests
swift build --product MiniRTSWindows
```

`ProtocolTests` checks validation and JSON round-tripping plus a real ENet loopback handshake, reliable commands, a fragmented maximum-size snapshot, recovery/final snapshots, and the match-end message.

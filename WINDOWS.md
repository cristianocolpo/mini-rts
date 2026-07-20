# Windows native port

The Windows target is a native Swift executable with a Win32/Direct3D 11 frontend. It includes its own single-player game, can host a match, and can join a Windows/macOS host over ENet/UDP.

Map generation, units, buildings, resources, BFS flow fields, economy, construction, production, garrisoning, upgrades, combat, AI, fog visibility, and match results live in the shared `MiniRTSCore` module. Commands, handshake, recovery keyframes, and the final state are reliable. Frequent world snapshots use ENet's sequenced unreliable UDP channel so a delayed update never blocks newer state.

The Windows presentation is also native: animated `.unitmesh` units with three automatic LODs, asset-backed buildings, textured terrain with water and relief, authoritative fog of war, a clickable minimap, music, menu, HUD, selection rectangle, construction controls, diplomacy and resource trade, and the end-of-match screen are part of the executable.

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
# Open the native main menu
swift run -c release MiniRTSWindows

# Launch single player directly
swift run -c release MiniRTSWindows --single-player

# Validate all packaged animated unit meshes and LODs
swift run -c release MiniRTSWindows --verify-animated-assets

# Host a cross-platform match
swift run -c release MiniRTSWindows --host --port 7777

# Join a Windows or macOS host
swift run -c release MiniRTSWindows --join 192.168.1.20 --port 7777

# Host through a public relay (the room code is generated)
swift run -c release MiniRTSWindows --relay-host relay.example.com --port 7777

# Join the Internet room shown by the host
swift run -c release MiniRTSWindows --relay-join relay.example.com --room ABCD2345 --port 7777
```

## Start the host on macOS

```bash
swift run MiniRTS
```

Choose **Ospita LAN** in the main menu, then join from Windows using the Mac's LAN IPv4 address. A Windows host can be joined in the same way. The host firewall must allow incoming UDP traffic on the selected port. For different networks, run `MiniRTSRelay` on a public server and use the Internet buttons described in `RELAY.md`; the players do not need port forwarding.

## Windows controls

- Left click: select a friendly unit; Shift + left click toggles additional units.
- Left drag: select multiple friendly units; Shift + drag adds them to the selection.
- Right click enemy: attack it.
- Right click resource with a worker selected: gather it.
- Right click Campo or Allevamento with workers selected: assign them to food production.
- Right click another friendly building: garrison selected units.
- Right click ground: move.
- Shift + right click ground: attack-move.
- A, then right click: attack-move. P, then right click: patrol.
- S: stop selected units.
- H: hold position.
- F1–F12, then right click: place Oikos, Stratopedon, Pyrgos, Campo, Allevamento, Palizzata, Mura, Miniera, Deposito, Porto, Scuola, or Mercato with selected workers.
- T: open or close the native diplomacy council. Choose a relation or prepare a resource exchange; trade requires a completed Mercato and an alliance.
- 1–4 with a building selected: produce the corresponding unit.
- Shift + 1–4: upgrade the corresponding unit type.
- U: upgrade the selected building.
- C: cancel the selected building's current production queue item.
- E: eject its garrison.
- Arrow keys: move the isometric camera.
- Q/R: rotate the camera.
- Mouse wheel: zoom.
- Click the minimap: move the camera.
- Escape: return to the menu. With a direct command-line launch, Escape exits the match.

## Scope and remaining parity

- Multiplayer is cooperative and host-authoritative: connected players share control of the player's faction.
- Direct connection remains available for LAN play. Internet rooms use the standalone public relay and an eight-character room code; there is no global lobby or account system.
- Treat both transports as prototype networking: peers are not strongly authenticated and traffic is not encrypted. Do not port-forward the game host. Expose UDP `7777` only on the dedicated relay described in `RELAY.md`.
- Full snapshots run at 10 Hz; remote motion is displayed with a 100 ms interpolation delay and no extrapolation. A compact binary/delta format remains a later optimization for very large stress-test matches.
- Current Windows and macOS hosts use the same deterministic `MiniRTSCore` simulation and AI. The host platform no longer changes online rules.
- Current hosts redact hidden enemy units, buildings, orders, garrisons, production, economy, and live changes to explored resources before transmission. A legacy host that sends no visibility map remains compatible and runs without client-side fog.
- Gameplay rules, the Mercato, diplomacy, and resource trade use the same host-authoritative simulation on Windows and macOS. Static OBJ unit models remain packaged as a fallback for missing or invalid animated assets. The map editor and developer console/telemetry remain development utilities of the macOS frontend rather than match features.
- The shared AI supports economy, construction, recovery of abandoned sites, production, and attacks. The older macOS single-player renderer still has additional adaptive strategies that are not used for online authority. Host migration is not supported.

## Verification

Run these on both macOS and Windows after changing the shared protocol:

```powershell
swift run ProtocolTests
swift build --product MiniRTSWindows
swift build --product MiniRTSRelay
```

`ProtocolTests` checks validation and JSON round-tripping, authoritative diplomacy and market-gated trade, deterministic world/simulation behavior, gathering and command rejection, plus a real ENet loopback handshake, reliable commands, a fragmented maximum-size snapshot, recovery/final snapshots, and the match-end message.

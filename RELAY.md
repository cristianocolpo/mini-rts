# Internet relay

`MiniRTSRelay` lets hosts and clients play from different networks without router port forwarding. Both sides create an outbound ENet/UDP connection to the same public relay. The host remains authoritative; the relay only creates rooms and forwards validated frames.

## Run a relay

Build the standalone server on a machine with a public IPv4 address or DNS name:

```bash
swift build -c release --product MiniRTSRelay
./.build/release/MiniRTSRelay --port 7777 --max-rooms 256
```

Allow inbound **UDP**, not TCP, on the selected port. Keep the process running with the service supervisor provided by the server operating system. The Windows package includes `RelayServer/MiniRTSRelay.exe` and the same command-line options.

## Host and join

On macOS, choose **Ospita Internet** or **Entra Internet**. On Windows, put the relay hostname in **Host / relay** and use the corresponding Internet button.

1. The host enters the relay hostname and UDP port. Leaving the room field empty generates an eight-character code.
2. The generated code appears in the in-game network status.
3. Other players enter the same relay hostname, port, and room code, then choose **Entra Internet**.

Windows command-line equivalents:

```powershell
MiniRTSWindows.exe --relay-host relay.example.com --port 7777
MiniRTSWindows.exe --relay-join relay.example.com --room ABCD2345 --port 7777
```

The direct **Ospita LAN** and **Entra LAN** modes remain available and do not use the relay.

## Current security and operational limits

- The room code is an unlisted bearer code, not an account or password.
- ENet traffic is not encrypted. Do not transmit personal or confidential information through game commands or room names.
- The relay validates packet framing, room membership, direction, payload size, peer count, and protocol versions, but it is not a hardened public matchmaking service.
- A room supports one host and up to seven clients. If the host disconnects, the relay closes the room and the match ends.
- The relay keeps no persistent data and cannot migrate the host.
- A production public service still needs process supervision, firewalling, monitoring, rate limiting at the network edge, and abuse/DDoS protection.

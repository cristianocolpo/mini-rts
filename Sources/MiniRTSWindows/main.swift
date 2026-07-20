import CWindowsFrontend
import Foundation
import MiniRTSCore

enum LaunchMode {
    case singlePlayer
    case host
    case join(String)
    case relayHost(server: String, roomCode: String)
    case relayJoin(server: String, roomCode: String)

    var isClient: Bool {
        switch self {
        case .join, .relayJoin: true
        default: false
        }
    }
}

struct LaunchOptions {
    var mode: LaunchMode
    var port: UInt16
    var factionChoice: Int
    var difficulty: GameAIDifficulty

    static func parse(_ arguments: [String]) -> LaunchOptions? {
        var mode: LaunchMode = .singlePlayer
        var modeWasProvided = false
        var port: UInt16 = 7777
        var relayRoomCode = ""
        var index = 1
        while index < arguments.count {
            switch arguments[index] {
            case "--single-player":
                guard !modeWasProvided else { return nil }
                mode = .singlePlayer
                modeWasProvided = true
                index += 1
            case "--host":
                guard !modeWasProvided else { return nil }
                mode = .host
                modeWasProvided = true
                index += 1
            case "--join":
                guard !modeWasProvided, index + 1 < arguments.count,
                      !arguments[index + 1].isEmpty else { return nil }
                mode = .join(arguments[index + 1])
                modeWasProvided = true
                index += 2
            case "--relay-host":
                guard !modeWasProvided, index + 1 < arguments.count,
                      !arguments[index + 1].isEmpty else { return nil }
                mode = .relayHost(server: arguments[index + 1], roomCode: "")
                modeWasProvided = true
                index += 2
            case "--relay-join":
                guard !modeWasProvided, index + 1 < arguments.count,
                      !arguments[index + 1].isEmpty else { return nil }
                mode = .relayJoin(server: arguments[index + 1], roomCode: "")
                modeWasProvided = true
                index += 2
            case "--room":
                guard index + 1 < arguments.count else { return nil }
                relayRoomCode = RelayProtocol.normalizedRoomCode(arguments[index + 1])
                index += 2
            case "--port":
                guard index + 1 < arguments.count,
                      let parsed = UInt16(arguments[index + 1]), parsed > 0 else { return nil }
                port = parsed
                index += 2
            default:
                return nil
            }
        }
        guard modeWasProvided else { return nil }
        switch mode {
        case let .relayHost(server, _):
            guard relayRoomCode.isEmpty || RelayProtocol.isValidRoomCode(relayRoomCode) else { return nil }
            mode = .relayHost(server: server, roomCode: relayRoomCode)
        case let .relayJoin(server, _):
            guard RelayProtocol.isValidRoomCode(relayRoomCode) else { return nil }
            mode = .relayJoin(server: server, roomCode: relayRoomCode)
        default:
            guard relayRoomCode.isEmpty else { return nil }
        }
        return LaunchOptions(
            mode: mode,
            port: port,
            factionChoice: GameRules.playerFaction,
            difficulty: .medio
        )
    }
}

enum MenuOutcome {
    case launch(LaunchOptions)
    case quit
}

enum GameClientCreation {
    case success(WindowsGameClient)
    case failure(String)
}

func printUsage() {
    print("Uso:")
    print("  MiniRTSWindows                         apre il menu")
    print("  MiniRTSWindows --single-player")
    print("  MiniRTSWindows --host [--port 7777]")
    print("  MiniRTSWindows --join HOST [--port 7777]")
    print("  MiniRTSWindows --relay-host SERVER [--room CODICE] [--port 7777]")
    print("  MiniRTSWindows --relay-join SERVER --room CODICE [--port 7777]")
    print("Mouse: click/riquadro selezione · RMB ordine · Shift+RMB attacco-movimento")
    print("A/P: attacco-movimento/pattuglia · S/H: stop/mantieni · frecce/Q/R/rotella: camera")
    print("F1-F12: costruisci · T: diplomazia/scambi · 1-4: produci · U/C/E: edificio")
    print("ESC: torna al menu; con avvio CLI diretto esce")
}

func waitForMenu(
    frontend: OpaquePointer,
    audio: OpaquePointer?,
    error: String?
) -> MenuOutcome {
    mrts_frontend_set_scene(frontend, nil, 0, nil, 0, nil, 0)
    mrts_frontend_set_hud(frontend, nil)
    mrts_frontend_set_diplomacy(frontend, nil)
    mrts_frontend_set_screen(frontend, Int32(MRTS_SCREEN_MENU.rawValue))
    setFrontendTitle(
        frontend,
        error.map { "Diadochi RTS · \($0)" } ?? "Diadochi RTS · Menu principale"
    )
    var input = MRTSFrontendInput()
    while mrts_frontend_poll(frontend, &input) != 0 {
        mrts_windows_audio_update(audio)
        for event in drainFrontendEvents(frontend) {
            if event.kind == Int32(MRTS_EVENT_QUIT.rawValue) {
                return .quit
            }
            guard event.kind == Int32(MRTS_EVENT_MENU_ACTION.rawValue) else { continue }
            if event.actionID == Int32(MRTS_ACTION_QUIT_GAME.rawValue) { return .quit }
            if let options = launchOptions(from: event.actionID, frontend: frontend) {
                return .launch(options)
            }
        }
        mrts_frontend_render(frontend)
    }
    return .quit
}

func launchOptions(from actionID: Int32, frontend: OpaquePointer) -> LaunchOptions? {
    var settings = MRTSMenuSettings()
    guard mrts_frontend_get_menu_settings(frontend, &settings) != 0,
          let port = UInt16(exactly: settings.port) else { return nil }
    let faction = max(0, min(GameRules.factionProfiles.count - 1, Int(settings.faction)))
    let difficulty = GameAIDifficulty(rawValue: Int(settings.difficulty)) ?? .medio
    let mode: LaunchMode
    switch actionID {
    case Int32(MRTS_ACTION_NEW_GAME.rawValue):
        mode = .singlePlayer
    case Int32(MRTS_ACTION_HOST_GAME.rawValue):
        mode = .host
    case Int32(MRTS_ACTION_JOIN_GAME.rawValue):
        mode = .join(menuHost(from: &settings))
    case Int32(MRTS_ACTION_HOST_INTERNET.rawValue):
        let room = menuRoom(from: &settings)
        mode = .relayHost(server: menuHost(from: &settings), roomCode: room)
    case Int32(MRTS_ACTION_JOIN_INTERNET.rawValue):
        let room = menuRoom(from: &settings)
        mode = .relayJoin(server: menuHost(from: &settings), roomCode: room)
    default:
        return nil
    }
    return LaunchOptions(
        mode: mode,
        port: port,
        factionChoice: faction,
        difficulty: difficulty
    )
}

func menuHost(from settings: inout MRTSMenuSettings) -> String {
    withUnsafePointer(to: &settings.hostUTF8) {
        $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
    }
}

func menuRoom(from settings: inout MRTSMenuSettings) -> String {
    withUnsafePointer(to: &settings.roomUTF8) {
        $0.withMemoryRebound(to: CChar.self, capacity: 16) {
            RelayProtocol.normalizedRoomCode(String(cString: $0))
        }
    }
}

func createGameClient(
    frontend: OpaquePointer,
    audio: OpaquePointer?,
    options: LaunchOptions
) -> GameClientCreation {
    let session: MultiplayerSession?
    let simulation: GameSimulation?
    switch options.mode {
    case .singlePlayer:
        session = nil
        simulation = GameSimulation(aiDifficulty: options.difficulty)
    case .host:
        guard let host = MultiplayerSession.host(port: options.port) else {
            return .failure("Impossibile ospitare sulla porta \(options.port)")
        }
        session = host
        simulation = GameSimulation(aiDifficulty: options.difficulty)
    case let .join(host):
        guard let client = MultiplayerSession.client(host: host, port: options.port) else {
            return .failure("Connessione non avviata per \(host):\(options.port)")
        }
        session = client
        simulation = nil
    case let .relayHost(server, roomCode):
        guard let host = MultiplayerSession.relayHost(
            server: server,
            port: options.port,
            roomCode: roomCode
        ) else {
            return .failure("Connessione al relay non avviata per \(server):\(options.port)")
        }
        session = host
        simulation = GameSimulation(aiDifficulty: options.difficulty)
    case let .relayJoin(server, roomCode):
        guard let client = MultiplayerSession.relayClient(
            server: server,
            port: options.port,
            roomCode: roomCode
        ) else {
            return .failure("Ingresso relay non avviato per la stanza \(roomCode)")
        }
        session = client
        simulation = nil
    }
    return .success(WindowsGameClient(
        frontend: frontend,
        audio: audio,
        options: options,
        session: session,
        simulation: simulation
    ))
}

func setFrontendTitle(_ frontend: OpaquePointer, _ title: String) {
    title.withCString { mrts_frontend_set_title(frontend, $0) }
}

func runWindowsGame() {
    let verifiesAnimatedAssets = CommandLine.arguments == [
        CommandLine.arguments[0], "--verify-animated-assets"
    ]
    var directOptions: LaunchOptions?
    if CommandLine.arguments.count > 1 && !verifiesAnimatedAssets {
        guard let options = LaunchOptions.parse(CommandLine.arguments) else {
            printUsage()
            return
        }
        directOptions = options
    }
    guard let frontend = "Diadochi RTS".withCString({
        mrts_frontend_create(1280, 800, $0)
    }) else {
        print("Frontend Windows non disponibile su questa piattaforma.")
        return
    }
    if verifiesAnimatedAssets {
        let loaded = mrts_frontend_animated_unit_mesh_count(frontend)
        mrts_frontend_destroy(frontend)
        guard loaded == 12 else {
            print("Asset animati non validi: caricati \(loaded)/12 file .unitmesh")
            exit(1)
        }
        print("Asset animati verificati: 12/12 file .unitmesh")
        return
    }
    let audio = mrts_windows_audio_create()
    defer {
        mrts_windows_audio_destroy(audio)
        mrts_frontend_destroy(frontend)
    }
    var menuError: String?
    var directLaunch = directOptions != nil
    while true {
        let options: LaunchOptions
        if let pendingOptions = directOptions {
            options = pendingOptions
            directOptions = nil
        } else {
            switch waitForMenu(frontend: frontend, audio: audio, error: menuError) {
            case let .launch(menuOptions):
                options = menuOptions
                menuError = nil
            case .quit:
                return
            }
        }
        switch createGameClient(frontend: frontend, audio: audio, options: options) {
        case let .failure(message):
            if directLaunch {
                print(message)
                return
            }
            menuError = message
        case let .success(client):
            let outcome = client.run(allowsReturnToMenu: !directLaunch)
            client.session?.stopImmediately()
            directLaunch = false
            menuError = client.menuError
            if outcome == .quit { return }
        }
    }
}

runWindowsGame()

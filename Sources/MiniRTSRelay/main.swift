import Foundation
import MiniRTSCore

struct RelayLaunchOptions {
    var port = RelayProtocol.defaultPort
    var maximumRooms = RelayServer.defaultMaximumRooms

    static func parse(_ arguments: [String]) -> RelayLaunchOptions? {
        var options = RelayLaunchOptions()
        var index = 1
        while index < arguments.count {
            switch arguments[index] {
            case "--port":
                guard index + 1 < arguments.count,
                      let value = UInt16(arguments[index + 1]), value > 0 else { return nil }
                options.port = value
                index += 2
            case "--max-rooms":
                guard index + 1 < arguments.count,
                      let value = Int(arguments[index + 1]), (1...2_048).contains(value) else { return nil }
                options.maximumRooms = value
                index += 2
            default:
                return nil
            }
        }
        return options
    }
}

func printUsage() {
    print("Uso: MiniRTSRelay [--port 7777] [--max-rooms 256]")
    print("Il firewall del server deve consentire traffico UDP in ingresso sulla porta scelta.")
}

if CommandLine.arguments.contains("--help") {
    printUsage()
    exit(0)
}

guard let options = RelayLaunchOptions.parse(CommandLine.arguments) else {
    printUsage()
    exit(2)
}

guard let relay = RelayServer(port: options.port, maximumRooms: options.maximumRooms) else {
    print("Impossibile avviare il relay UDP sulla porta \(options.port).")
    exit(1)
}

print("Diadochi RTS relay attivo su UDP :\(options.port), massimo \(options.maximumRooms) stanze.")
print("Il codice stanza viene generato quando un host crea una partita Internet.")
while true {
    Thread.sleep(forTimeInterval: 60)
    print(relay.statusText)
}

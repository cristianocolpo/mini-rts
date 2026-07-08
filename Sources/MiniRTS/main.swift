import AppKit
import MetalKit
import QuartzCore

final class StartMenuView: NSView {
    var onNewGame: (() -> Void)?
    var onHostGame: (() -> Void)?
    var onJoinGame: (() -> Void)?
    var onOptions: (() -> Void)?
    var onQuit: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(red: 0.025, green: 0.028, blue: 0.035, alpha: 1).setFill()
        bounds.fill()
        "MiniRTS".draw(in: NSRect(x: 0, y: bounds.midY - 190, width: bounds.width, height: 48), withAttributes: centeredStyle(34, .bold, .white))
        "Prototype Swift + Metal".draw(in: NSRect(x: 0, y: bounds.midY - 140, width: bounds.width, height: 24), withAttributes: centeredStyle(15, .regular, NSColor(white: 0.76, alpha: 1)))
    }

    func setup() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for (title, action) in [
            ("Nuova partita", #selector(newGame)),
            ("Ospita online", #selector(hostGame)),
            ("Entra online", #selector(joinGame)),
            ("Opzioni", #selector(options)),
            ("Esci", #selector(quit))
        ] {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 17, weight: .semibold)
            button.heightAnchor.constraint(equalToConstant: 42).isActive = true
            button.widthAnchor.constraint(equalToConstant: 230).isActive = true
            stack.addArrangedSubview(button)
        }
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 40)
        ])
    }

    func centeredStyle(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    @objc func newGame() { onNewGame?() }
    @objc func hostGame() { onHostGame?() }
    @objc func joinGame() { onJoinGame?() }
    @objc func options() { onOptions?() }
    @objc func quit() { onQuit?() }
}

final class MatchSummaryView: NSView {
    let summary: MatchSummary
    var onNewGame: (() -> Void)?
    var onMainMenu: (() -> Void)?
    override var isFlipped: Bool { true }

    init(summary: MatchSummary) {
        self.summary = summary
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(red: 0.025, green: 0.028, blue: 0.035, alpha: 1).setFill()
        bounds.fill()
        let result = summary.reason == "enemy_annihilated" ? "Vittoria: fazione nemica annientata" : "Partita terminata"
        result.draw(in: NSRect(x: 32, y: 26, width: bounds.width - 64, height: 30), withAttributes: textStyle(24, .bold, .white))
        "DB: \(summary.dbPath)".draw(in: NSRect(x: 32, y: 62, width: bounds.width - 64, height: 22), withAttributes: textStyle(12, .regular, NSColor(white: 0.72, alpha: 1)))
        let chartWidth = bounds.width - 64
        let top: CGFloat = 104
        let gap: CGFloat = 18
        let chartHeight = max(74, (bounds.height - 190 - gap * 3) / 4)
        drawChart(title: "Unita vive", metric: "units", rect: NSRect(x: 32, y: top, width: chartWidth, height: chartHeight))
        drawChart(title: "Risorse", metric: "resources", rect: NSRect(x: 32, y: top + (chartHeight + gap), width: chartWidth, height: chartHeight))
        drawChart(title: "Unita eliminate", metric: "kills", rect: NSRect(x: 32, y: top + (chartHeight + gap) * 2, width: chartWidth, height: chartHeight))
        drawChart(title: "Mappa esplorata", metric: "explored", rect: NSRect(x: 32, y: top + (chartHeight + gap) * 3, width: chartWidth, height: chartHeight))
    }

    func setup() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let newGame = NSButton(title: "Nuova partita", target: self, action: #selector(newGamePressed))
        let menu = NSButton(title: "Menu principale", target: self, action: #selector(menuPressed))
        stack.addArrangedSubview(newGame)
        stack.addArrangedSubview(menu)
        NSLayoutConstraint.activate([
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24)
        ])
    }

    func drawChart(title: String, metric: String, rect: NSRect) {
        title.draw(at: NSPoint(x: rect.minX, y: rect.minY - 20), withAttributes: textStyle(12, .semibold, .white))
        NSColor(white: 0.16, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        NSColor(white: 0.36, alpha: 1).setStroke()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).stroke()
        let factions = metric == "explored" ? ["player"] : ["player", "enemy"]
        let maxTime = max(1, summary.samples.map(\.time).max() ?? 1)
        let top = max(1, factions.flatMap { samples(for: $0).map { value($0, metric: metric) } }.max() ?? 1)
        for faction in factions {
            drawLine(samples: samples(for: faction), metric: metric, rect: rect, maxTime: maxTime, top: top, color: color(for: faction))
        }
        drawLegend(rect: rect, factions: factions)
    }

    func drawLine(samples: [MatchSample], metric: String, rect: NSRect, maxTime: Double, top: Double, color: NSColor) {
        guard samples.count > 1 else { return }
        let path = NSBezierPath()
        for i in samples.indices {
            let sample = samples[i]
            let x = rect.minX + CGFloat(sample.time / maxTime) * rect.width
            let y = rect.maxY - CGFloat(value(sample, metric: metric) / top) * rect.height
            i == samples.startIndex ? path.move(to: NSPoint(x: x, y: y)) : path.line(to: NSPoint(x: x, y: y))
        }
        color.setStroke()
        path.lineWidth = 2
        path.stroke()
    }

    func drawLegend(rect: NSRect, factions: [String]) {
        var x = rect.maxX - 170
        for faction in factions {
            color(for: faction).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: rect.minY + 10, width: 9, height: 9)).fill()
            label(for: faction).draw(at: NSPoint(x: x + 14, y: rect.minY + 6), withAttributes: textStyle(10, .regular, .white))
            x += 78
        }
    }

    func samples(for faction: String) -> [MatchSample] {
        summary.samples.filter { $0.faction == faction }
    }

    func value(_ sample: MatchSample, metric: String) -> Double {
        if metric == "resources" { return Double(sample.resources) }
        if metric == "kills" { return Double(sample.unitsKilled) }
        if metric == "explored" { return sample.exploredPercent }
        return Double(sample.unitsAlive)
    }

    func color(for faction: String) -> NSColor {
        faction == "enemy" ? .systemRed : .systemCyan
    }

    func label(for faction: String) -> String {
        faction == "enemy" ? "Enemy" : "Player"
    }

    func textStyle(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    }

    @objc func newGamePressed() { onNewGame?() }
    @objc func menuPressed() { onMainMenu?() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var renderer: Renderer?
    var fpsGraph: FPSGraphView?
    var unitSummary: UnitSummaryView?
    var resourceBar: ResourceBarView?
    var minimap: MiniMapView?
    var worldLabels: WorldLabelView?
    var fpsMenuItem: NSMenuItem!
    var exitMatchMenuItem: NSMenuItem!
    var showFPSGraphs = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 900), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "MiniRTS"
        showMainMenu()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func showMainMenu() {
        renderer?.multiplayer?.stop()
        renderer?.onMatchFinished = nil
        renderer = nil
        fpsGraph = nil
        unitSummary = nil
        resourceBar = nil
        minimap = nil
        worldLabels = nil
        exitMatchMenuItem.isEnabled = false
        fpsMenuItem.isEnabled = false
        let menu = StartMenuView(frame: window.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 900, height: 900))
        menu.onNewGame = { [weak self] in self?.startNewGame() }
        menu.onHostGame = { [weak self] in self?.startHostedGame() }
        menu.onJoinGame = { [weak self] in self?.joinOnlineGame() }
        menu.onOptions = { [weak self] in self?.showOptions() }
        menu.onQuit = { NSApp.terminate(nil) }
        window.contentView = menu
        window.title = "MiniRTS"
    }

    func startNewGame() {
        startGame(multiplayer: nil)
    }

    func startHostedGame() {
        guard let session = MultiplayerSession.host() else {
            showNetworkError("Non riesco ad aprire la porta \(MultiplayerSession.defaultPort).")
            return
        }
        startGame(multiplayer: session)
    }

    func joinOnlineGame() {
        let alert = NSAlert()
        alert.messageText = "Entra online"
        alert.informativeText = "Inserisci IP o nome host del Mac che ospita la partita."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = "127.0.0.1"
        alert.accessoryView = field
        alert.addButton(withTitle: "Entra")
        alert.addButton(withTitle: "Annulla")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let session = MultiplayerSession.client(host: field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            showNetworkError("Indirizzo non valido.")
            return
        }
        startGame(multiplayer: session)
    }

    func showNetworkError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Multigiocatore"
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func startGame(multiplayer: MultiplayerSession?) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not supported on this Mac")
        }
        let view = makeGameView(device: device)
        let renderer = Renderer(view: view)
        renderer.multiplayer = multiplayer
        self.renderer = renderer
        view.renderer = renderer
        view.delegate = renderer
        addOverlays(to: view, renderer: renderer)
        renderer.onMatchFinished = { [weak self] summary in
            DispatchQueue.main.async { self?.showMatchSummary(summary) }
        }
        if multiplayer?.role != .client {
            renderer.startMatchLogging(MatchLogger())
        }
        exitMatchMenuItem.isEnabled = true
        fpsMenuItem.isEnabled = true
        window.contentView = view
        if multiplayer?.role == .host {
            window.title = "MiniRTS - Host online"
        } else if multiplayer?.role == .client {
            window.title = "MiniRTS - Client online"
        } else {
            window.title = "MiniRTS - Partita"
        }
        window.makeFirstResponder(view)
    }

    func makeGameView(device: MTLDevice) -> GameView {
        let view = GameView(frame: NSRect(x: 0, y: 0, width: 900, height: 900), device: device)
        view.clearColor = MTLClearColor(red: 0.025, green: 0.028, blue: 0.035, alpha: 1)
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.preferredFramesPerSecond = 60
        return view
    }

    func addOverlays(to view: GameView, renderer: Renderer) {
        worldLabels = WorldLabelView(frame: .zero)
        worldLabels?.renderer = renderer
        addFullOverlay(worldLabels!, to: view)
        renderer.worldLabels = worldLabels
        resourceBar = ResourceBarView(frame: .zero)
        resourceBar?.renderer = renderer
        addResourceBar(resourceBar!, to: view)
        renderer.resourceBar = resourceBar
        fpsGraph = FPSGraphView(frame: .zero)
        fpsGraph?.stats = renderer.fpsStats
        fpsGraph?.isHidden = !showFPSGraphs
        addFPSGraph(fpsGraph!, to: view)
        renderer.fpsGraph = fpsGraph
        unitSummary = UnitSummaryView(frame: .zero)
        unitSummary?.renderer = renderer
        addUnitSummary(unitSummary!, to: view)
        renderer.unitSummary = unitSummary
        minimap = MiniMapView(frame: .zero)
        minimap?.renderer = renderer
        addMinimap(minimap!, to: view)
        renderer.minimap = minimap
    }

    func addFullOverlay(_ overlay: NSView, to view: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor), overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor), overlay.topAnchor.constraint(equalTo: view.topAnchor), overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
    }

    func addResourceBar(_ overlay: NSView, to view: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        let width = overlay.widthAnchor.constraint(equalToConstant: 860)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14), overlay.topAnchor.constraint(equalTo: view.topAnchor, constant: 14), overlay.heightAnchor.constraint(equalToConstant: 54), width, overlay.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -14)])
    }

    func addFPSGraph(_ overlay: NSView, to view: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12), overlay.topAnchor.constraint(equalTo: resourceBar!.bottomAnchor, constant: 10), overlay.widthAnchor.constraint(equalToConstant: 360), overlay.heightAnchor.constraint(equalToConstant: 220)])
    }

    func addUnitSummary(_ overlay: NSView, to view: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14), overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14), overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14), overlay.heightAnchor.constraint(equalToConstant: 156)])
    }

    func addMinimap(_ overlay: NSView, to view: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14), overlay.bottomAnchor.constraint(equalTo: unitSummary!.topAnchor, constant: -12), overlay.widthAnchor.constraint(equalToConstant: 184), overlay.heightAnchor.constraint(equalToConstant: 184)])
    }

    func showMatchSummary(_ summary: MatchSummary) {
        renderer?.multiplayer?.stop()
        renderer?.onMatchFinished = nil
        renderer = nil
        fpsGraph = nil
        unitSummary = nil
        resourceBar = nil
        minimap = nil
        worldLabels = nil
        exitMatchMenuItem.isEnabled = false
        fpsMenuItem.isEnabled = false
        let summaryView = MatchSummaryView(summary: summary)
        summaryView.onNewGame = { [weak self] in self?.startNewGame() }
        summaryView.onMainMenu = { [weak self] in self?.showMainMenu() }
        window.contentView = summaryView
        window.title = "MiniRTS - Fine partita"
    }

    func makeMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let gameItem = NSMenuItem()
        let viewItem = NSMenuItem()
        mainMenu.addItem(appItem)
        mainMenu.addItem(gameItem)
        mainMenu.addItem(viewItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit MiniRTS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let gameMenu = NSMenu(title: "Partita")
        let newGame = NSMenuItem(title: "Nuova partita", action: #selector(newGameFromMenu), keyEquivalent: "n")
        newGame.target = self
        gameMenu.addItem(newGame)
        let options = NSMenuItem(title: "Opzioni", action: #selector(optionsFromMenu), keyEquivalent: ",")
        options.target = self
        gameMenu.addItem(options)
        gameMenu.addItem(.separator())
        exitMatchMenuItem = NSMenuItem(title: "Esci partita", action: #selector(exitMatch), keyEquivalent: "w")
        exitMatchMenuItem.target = self
        exitMatchMenuItem.isEnabled = false
        gameMenu.addItem(exitMatchMenuItem)
        gameItem.title = "Partita"
        gameItem.submenu = gameMenu
        let viewMenu = NSMenu(title: "View")
        fpsMenuItem = NSMenuItem(title: "FPS Graphs", action: #selector(toggleFPSGraphs(_:)), keyEquivalent: "f")
        fpsMenuItem.target = self
        fpsMenuItem.state = .on
        fpsMenuItem.isEnabled = false
        viewMenu.addItem(fpsMenuItem)
        viewItem.title = "View"
        viewItem.submenu = viewMenu
        NSApp.mainMenu = mainMenu
    }

    func showOptions() {
        let alert = NSAlert()
        alert.messageText = "Opzioni"
        alert.informativeText = "Per ora le opzioni restano minime: durante la partita puoi mostrare o nascondere i grafici FPS dal menu View."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc func newGameFromMenu() {
        guard let renderer, !renderer.matchFinished else {
            startNewGame()
            return
        }
        renderer.finishMatch(reason: "player_exit")
    }
    @objc func optionsFromMenu() { showOptions() }
    @objc func exitMatch() { renderer?.finishMatch(reason: "player_exit") }

    @objc func toggleFPSGraphs(_ sender: NSMenuItem) {
        showFPSGraphs.toggle()
        fpsGraph?.isHidden = !showFPSGraphs
        sender.state = showFPSGraphs ? .on : .off
    }
}
func makeStressRenderer() -> Renderer {
    guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal is not available") }
    let view = GameView(frame: NSRect(x: 0, y: 0, width: 900, height: 900), device: device)
    view.colorPixelFormat = .bgra8Unorm
    view.depthStencilPixelFormat = .depth32Float
    let renderer = Renderer(view: view)
    renderer.enemyAIEnabled = false
    return renderer
}
func issueStressOrder(_ renderer: Renderer, indices: Range<Int>, target: Int) {
    for i in renderer.units.indices { renderer.units[i].selected = indices.contains(i) }
    renderer.setGroupPath(to: Renderer.cellCenter(target))
}
func issueKindStressOrder(_ renderer: Renderer, kind: Int, target: Int) {
    for i in renderer.units.indices { renderer.units[i].selected = renderer.units[i].kind == kind }
    renderer.setGroupPath(to: Renderer.cellCenter(target))
}
struct StressResult {
    var minFPS: Float
    var waiting: Int
}
func runStressScenario(_ name: String, setup: (Renderer) -> Void) -> StressResult {
    let renderer = makeStressRenderer()
    setup(renderer)
    var minFPS = Float.greatestFiniteMagnitude
    var totalFPS: Float = 0
    var worstMS: Double = 0
    var maxWait = 0
    let frames = 600
    for _ in 0..<frames {
        let start = CACurrentMediaTime()
        renderer.updateGame(dt: 1 / 60)
        renderer.updateUnitBuffers()
        maxWait = max(maxWait, renderer.units.map(\.waitFrames).max() ?? 0)
        let elapsed = CACurrentMediaTime() - start
        worstMS = max(worstMS, elapsed * 1000)
        let fps = Float(1 / max(elapsed, 0.000001))
        minFPS = min(minFPS, fps)
        totalFPS += fps
    }
    let active = renderer.units.filter { $0.goal >= 0 }.count
    let waiting = renderer.units.filter { $0.goal >= 0 && $0.path.isEmpty }.count
    print(String(format: "%@  min %.1f fps  avg %.1f fps  worst %.2f ms  active %d  waiting %d  maxWait %d", name, minFPS, totalFPS / Float(frames), worstMS, active, waiting, maxWait))
    return StressResult(minFPS: minFPS, waiting: waiting)
}
func runStressTests() {
    let targetA = Renderer.index(x: 150, z: 150)
    let targetB = Renderer.index(x: 34, z: 150)
    let targetC = Renderer.index(x: 152, z: 38)
    let west = Renderer.index(x: 18, z: 96)
    let east = Renderer.index(x: 174, z: 96)
    let north = Renderer.index(x: 96, z: 174)
    let south = Renderer.index(x: 96, z: 18)
    let results = [
        runStressScenario("dense-240") { issueStressOrder($0, indices: 0..<240, target: targetA) },
        runStressScenario("split-orders") {
            issueStressOrder($0, indices: 0..<120, target: targetB)
            issueStressOrder($0, indices: 120..<240, target: targetC)
        },
        runStressScenario("four-groups-sides") {
            issueKindStressOrder($0, kind: 0, target: west)
            issueKindStressOrder($0, kind: 1, target: east)
            issueKindStressOrder($0, kind: 2, target: north)
            issueKindStressOrder($0, kind: 3, target: south)
        },
        runStressScenario("all-480-info") { issueStressOrder($0, indices: 0..<480, target: targetA) }
    ]
    let requiredFPS = results.map(\.minFPS).min() ?? 0
    guard requiredFPS >= 30 else { fatalError("FAIL min target < 30 fps") }
    guard results[2].waiting <= 40 else { fatalError("FAIL four-groups-sides leaves too many units waiting") }
    print("PASS min target >= 30 fps and four-groups waiting <= 40")
}
if CommandLine.arguments.contains("--stress-test") {
    runStressTests()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}

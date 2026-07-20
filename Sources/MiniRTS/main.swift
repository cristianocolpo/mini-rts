import AppKit
import Darwin
import MetalKit
import MiniRTSCore
import QuartzCore

final class MenuButton: NSButton {
    var isChosen = false { didSet { needsDisplay = true } }
    var isPrimary = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let pressed = cell?.isHighlighted == true
        let active = isChosen || isPrimary || pressed
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        let top = active
            ? NSColor(red: 0.31, green: 0.18, blue: 0.075, alpha: 0.98)
            : NSColor(red: 0.10, green: 0.095, blue: 0.09, alpha: 0.96)
        let bottom = active
            ? NSColor(red: 0.105, green: 0.052, blue: 0.022, alpha: 0.98)
            : NSColor(red: 0.028, green: 0.03, blue: 0.032, alpha: 0.98)
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
        (active ? GUIAtlas.gold : GUIAtlas.bronze).withAlphaComponent(pressed ? 1 : 0.82).setStroke()
        path.lineWidth = active ? 1.6 : 1
        path.stroke()
        NSColor.white.withAlphaComponent(0.07).setStroke()
        let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 3, dy: 3), xRadius: 3, yRadius: 3)
        inner.lineWidth = 0.7
        inner.stroke()

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        title.draw(in: bounds.insetBy(dx: 8, dy: (bounds.height - 20) / 2), withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: isEnabled ? NSColor(white: 0.94, alpha: 1) : NSColor(white: 0.5, alpha: 1),
            .paragraphStyle: paragraph,
            .kern: 0.35
        ])
    }
}

final class StartMenuView: NSView {
    var selectedFaction = 0
    var selectedDifficulty = AIDifficulty.medio
    var factionButtons: [NSButton] = []
    var difficultyButtons: [NSButton] = []
    let menuArt = StartMenuView.assetImage(name: "diadochi-main-menu", subdirectory: "Assets/Generated/Menu")
    var onNewGame: ((Int, AIDifficulty) -> Void)?
    var onHostGame: ((Int, AIDifficulty) -> Void)?
    var onJoinGame: ((Int, AIDifficulty) -> Void)?
    var onHostInternetGame: ((Int, AIDifficulty) -> Void)?
    var onJoinInternetGame: ((Int, AIDifficulty) -> Void)?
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
        if let menuArt {
            drawAspectFill(menuArt, in: bounds)
            NSColor.black.withAlphaComponent(0.30).setFill()
            bounds.fill()
        }
        NSGradient(
            colors: [NSColor.black.withAlphaComponent(0.18), NSColor.black.withAlphaComponent(0.58)],
            atLocations: [0, 1],
            colorSpace: .deviceRGB
        )?.draw(in: bounds, angle: -90)

        let profile = Renderer.factionProfiles[Renderer.clampedFactionChoice(selectedFaction)]
        let panelWidth = min(760, bounds.width - 48)
        let profileRect = NSRect(x: bounds.midX - panelWidth / 2, y: 168, width: panelWidth, height: 112)
        let controlsRect = NSRect(x: bounds.midX - panelWidth / 2, y: 310, width: panelWidth, height: min(450, bounds.height - 330))
        GUIAtlas.drawCleanPanel(profileRect, alpha: 0.94, accent: Renderer.nsColor(profile.banner))
        GUIAtlas.drawCleanPanel(controlsRect, alpha: 0.92, accent: GUIAtlas.bronze)

        "DIADOCHI".draw(in: NSRect(x: 0, y: 52, width: bounds.width, height: 58), withAttributes: titleStyle(46, GUIAtlas.gold))
        "R E G N I   D I   A L E S S A N D R O".draw(in: NSRect(x: 0, y: 111, width: bounds.width, height: 22), withAttributes: centeredStyle(13, .semibold, NSColor(white: 0.86, alpha: 1)))
        drawTitleOrnament(y: 143)
        profile.name.uppercased().draw(in: NSRect(x: profileRect.minX + 24, y: 182, width: profileRect.width - 48, height: 28), withAttributes: centeredStyle(21, .bold, Renderer.nsColor(profile.banner)))
        profile.subtitle.draw(in: NSRect(x: profileRect.minX + 24, y: 212, width: profileRect.width - 48, height: 19), withAttributes: centeredStyle(12, .semibold, NSColor(white: 0.76, alpha: 1)))
        profile.summary.draw(in: NSRect(x: profileRect.minX + 34, y: 238, width: profileRect.width - 68, height: 34), withAttributes: centeredStyle(12.5, .regular, NSColor(white: 0.86, alpha: 1)))
    }

    func setup() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let factionLabel = NSTextField(labelWithString: "Scegli fazione")
        factionLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        factionLabel.textColor = NSColor(white: 0.78, alpha: 1)
        factionLabel.alignment = .center
        stack.addArrangedSubview(factionLabel)

        let factionStack = NSStackView()
        factionStack.orientation = .horizontal
        factionStack.spacing = 10
        factionStack.alignment = .centerY
        stack.addArrangedSubview(factionStack)

        for index in Renderer.factionProfiles.indices {
            let button = MenuButton(title: factionButtonTitle(index), target: self, action: #selector(selectFaction(_:)))
            button.tag = index
            button.isBordered = false
            button.font = .systemFont(ofSize: 14, weight: .semibold)
            button.heightAnchor.constraint(equalToConstant: 40).isActive = true
            button.widthAnchor.constraint(equalToConstant: 154).isActive = true
            factionButtons.append(button)
            factionStack.addArrangedSubview(button)
        }

        let diffLabel = NSTextField(labelWithString: "Difficoltà IA")
        diffLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        diffLabel.textColor = NSColor(white: 0.78, alpha: 1)
        diffLabel.alignment = .center
        stack.addArrangedSubview(diffLabel)

        let difficultyStack = NSStackView()
        difficultyStack.orientation = .horizontal
        difficultyStack.spacing = 10
        difficultyStack.alignment = .centerY
        stack.addArrangedSubview(difficultyStack)

        for diff in AIDifficulty.allCases {
            let button = MenuButton(title: difficultyButtonTitle(diff), target: self, action: #selector(selectDifficulty(_:)))
            button.tag = diff.rawValue
            button.isBordered = false
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
            button.widthAnchor.constraint(equalToConstant: 150).isActive = true
            difficultyButtons.append(button)
            difficultyStack.addArrangedSubview(button)
        }
        refreshDifficultyButtons()

        stack.addArrangedSubview(sectionLabel("Al comando"))
        let newGameButton = menuButton("NUOVA PARTITA", action: #selector(newGame), width: 310, primary: true)
        newGameButton.keyEquivalent = "\r"
        stack.addArrangedSubview(newGameButton)

        let onlineStack = NSStackView()
        onlineStack.orientation = .horizontal
        onlineStack.spacing = 10
        onlineStack.addArrangedSubview(menuButton("Ospita LAN", action: #selector(hostGame), width: 190))
        onlineStack.addArrangedSubview(menuButton("Entra LAN", action: #selector(joinGame), width: 190))
        stack.addArrangedSubview(onlineStack)

        let internetStack = NSStackView()
        internetStack.orientation = .horizontal
        internetStack.spacing = 10
        internetStack.addArrangedSubview(menuButton("Ospita Internet", action: #selector(hostInternetGame), width: 190))
        internetStack.addArrangedSubview(menuButton("Entra Internet", action: #selector(joinInternetGame), width: 190))
        stack.addArrangedSubview(internetStack)

        let secondaryStack = NSStackView()
        secondaryStack.orientation = .horizontal
        secondaryStack.spacing = 10
        secondaryStack.addArrangedSubview(menuButton("Opzioni", action: #selector(options), width: 140, height: 34))
        secondaryStack.addArrangedSubview(menuButton("Esci", action: #selector(quit), width: 140, height: 34))
        stack.addArrangedSubview(secondaryStack)
        refreshFactionButtons()
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 330),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -26)
        ])
    }

    func sectionLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title.uppercased())
        label.font = .systemFont(ofSize: 10, weight: .bold)
        label.textColor = GUIAtlas.bronze
        label.alignment = .center
        return label
    }

    func menuButton(_ title: String, action: Selector, width: CGFloat, height: CGFloat = 42, primary: Bool = false) -> MenuButton {
        let button = MenuButton(title: title, target: self, action: action)
        button.isBordered = false
        button.isPrimary = primary
        button.font = .systemFont(ofSize: primary ? 16 : 14, weight: .semibold)
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.heightAnchor.constraint(equalToConstant: height).isActive = true
        return button
    }

    func chooseFaction(_ index: Int) {
        selectedFaction = Renderer.clampedFactionChoice(index)
        refreshFactionButtons()
        needsDisplay = true
    }

    func factionButtonTitle(_ index: Int) -> String {
        Renderer.factionProfiles[index].name
    }

    func refreshFactionButtons() {
        for button in factionButtons {
            button.title = factionButtonTitle(button.tag)
            button.state = button.tag == selectedFaction ? .on : .off
            (button as? MenuButton)?.isChosen = button.tag == selectedFaction
        }
    }

    func difficultyButtonTitle(_ diff: AIDifficulty) -> String {
        diff.label
    }

    func refreshDifficultyButtons() {
        for button in difficultyButtons {
            guard let diff = AIDifficulty(rawValue: button.tag) else { continue }
            button.title = difficultyButtonTitle(diff)
            button.state = diff == selectedDifficulty ? .on : .off
            (button as? MenuButton)?.isChosen = diff == selectedDifficulty
        }
    }

    @objc func selectDifficulty(_ sender: NSButton) {
        guard let diff = AIDifficulty(rawValue: sender.tag) else { return }
        selectedDifficulty = diff
        refreshDifficultyButtons()
    }

    func centeredStyle(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    func titleStyle(_ size: CGFloat, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        var style = centeredStyle(size, .bold, color)
        style[.font] = NSFont(name: "Palatino-Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: .bold)
        style[.kern] = 5.5
        return style
    }

    func drawTitleOrnament(y: CGFloat) {
        let width = min(250, bounds.width * 0.28)
        for direction: CGFloat in [-1, 1] {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: bounds.midX + direction * 18, y: y))
            line.line(to: NSPoint(x: bounds.midX + direction * width, y: y))
            GUIAtlas.bronze.withAlphaComponent(0.72).setStroke()
            line.lineWidth = 1
            line.stroke()
        }
        GUIAtlas.gold.setFill()
        let diamond = NSBezierPath()
        diamond.move(to: NSPoint(x: bounds.midX, y: y - 5))
        diamond.line(to: NSPoint(x: bounds.midX + 6, y: y))
        diamond.line(to: NSPoint(x: bounds.midX, y: y + 5))
        diamond.line(to: NSPoint(x: bounds.midX - 6, y: y))
        diamond.close()
        diamond.fill()
    }

    static func assetImage(name: String, subdirectory: String) -> NSImage? {
        guard let url = Renderer.assetURL(name: name, extension: "png", subdirectory: subdirectory) else { return nil }
        return NSImage(contentsOf: url)
    }

    func drawAspectFill(_ image: NSImage, in rect: NSRect) {
        let size = image.size
        guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else { return }
        let imageAspect = size.width / size.height
        let rectAspect = rect.width / rect.height
        let source: NSRect
        if imageAspect > rectAspect {
            let width = size.height * rectAspect
            source = NSRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
        } else {
            let height = size.width / rectAspect
            source = NSRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
        }
        image.draw(
            in: rect,
            from: source,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
    }

    @objc func selectFaction(_ sender: NSButton) { chooseFaction(sender.tag) }
    @objc func newGame() { onNewGame?(selectedFaction, selectedDifficulty) }
    @objc func hostGame() { onHostGame?(selectedFaction, selectedDifficulty) }
    @objc func joinGame() { onJoinGame?(selectedFaction, selectedDifficulty) }
    @objc func hostInternetGame() { onHostInternetGame?(selectedFaction, selectedDifficulty) }
    @objc func joinInternetGame() { onJoinInternetGame?(selectedFaction, selectedDifficulty) }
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
        GUIAtlas.draw(.parchmentPanel, in: rect, alpha: 0.72)
        NSColor.black.withAlphaComponent(0.34).setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: 4, dy: 4), xRadius: 5, yRadius: 5).fill()
        NSColor(white: 0.54, alpha: 0.88).setStroke()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).stroke()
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
        faction == "enemy" ? "Nemico" : "Giocatore"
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
    var cheatConsoleMenuItem: NSMenuItem!
    var showFPSGraphs = false
    let music = MusicPlayer.shared
    var musicVolumeLabel: NSTextField?
    var musicTrackLabel: NSTextField?
    var selectedFaction = 0
    var selectedDifficulty = AIDifficulty.medio

    func applicationDidFinishLaunching(_ notification: Notification) {
        setApplicationIcon()
        makeMenu()
        music.start()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 900), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Diadochi RTS"
        showMainMenu()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if CommandLine.arguments.contains("--render-smoke") {
            startNewGame()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                print("RENDER SMOKE OK frames=\(self.renderer?.frameIndex ?? 0)")
                exit(0)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func setApplicationIcon() {
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        let iconURL = GameAssets.bundle.url(forResource: "DiadochiRTS-AppIcon-macOS-v2", withExtension: "png") ??
            GameAssets.bundle.url(forResource: "DiadochiRTS-AppIcon-macOS-v2", withExtension: "png", subdirectory: "Assets/Generated/AppIcon")
        if let iconURL, let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
    }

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
        cheatConsoleMenuItem.isEnabled = false
        fpsMenuItem.isEnabled = false
        let menu = StartMenuView(frame: window.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 900, height: 900))
        menu.chooseFaction(selectedFaction)
        menu.selectedDifficulty = selectedDifficulty
        menu.refreshDifficultyButtons()
        menu.onNewGame = { [weak self] faction, difficulty in self?.startNewGame(faction: faction, difficulty: difficulty) }
        menu.onHostGame = { [weak self] faction, difficulty in self?.startHostedGame(faction: faction, difficulty: difficulty) }
        menu.onJoinGame = { [weak self] faction, difficulty in self?.joinOnlineGame(faction: faction, difficulty: difficulty) }
        menu.onHostInternetGame = { [weak self] faction, difficulty in self?.startInternetHostedGame(faction: faction, difficulty: difficulty) }
        menu.onJoinInternetGame = { [weak self] faction, difficulty in self?.joinInternetGame(faction: faction, difficulty: difficulty) }
        menu.onOptions = { [weak self] in self?.showOptions() }
        menu.onQuit = { NSApp.terminate(nil) }
        window.contentView = menu
        window.title = "Diadochi RTS"
    }

    func startNewGame(faction: Int? = nil, difficulty: AIDifficulty = .medio) {
        if let faction { selectedFaction = Renderer.clampedFactionChoice(faction) }
        selectedDifficulty = difficulty
        startGame(multiplayer: nil, faction: selectedFaction, difficulty: selectedDifficulty)
    }

    func startHostedGame(faction: Int? = nil, difficulty: AIDifficulty = .medio) {
        if let faction { selectedFaction = Renderer.clampedFactionChoice(faction) }
        selectedDifficulty = difficulty
        guard let session = MultiplayerSession.host() else {
            showNetworkError("Non riesco ad aprire la porta \(MultiplayerSession.defaultPort).")
            return
        }
        startGame(multiplayer: session, faction: selectedFaction, difficulty: selectedDifficulty)
    }

    func joinOnlineGame(faction: Int? = nil, difficulty: AIDifficulty = .medio) {
        if let faction { selectedFaction = Renderer.clampedFactionChoice(faction) }
        selectedDifficulty = difficulty
        let alert = NSAlert()
        alert.messageText = "Entra in LAN"
        alert.informativeText = "Inserisci IP o nome del computer che ospita la partita nella rete locale."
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
        startGame(multiplayer: session, faction: selectedFaction, difficulty: selectedDifficulty)
    }

    func startInternetHostedGame(faction: Int? = nil, difficulty: AIDifficulty = .medio) {
        if let faction { selectedFaction = Renderer.clampedFactionChoice(faction) }
        selectedDifficulty = difficulty
        guard let settings = internetRelaySettings(requiresRoomCode: false) else { return }
        guard let session = MultiplayerSession.relayHost(
                server: settings.server,
                port: settings.port,
                roomCode: settings.roomCode
              ) else {
            showNetworkError("Server relay, porta o codice stanza non validi.")
            return
        }
        startGame(multiplayer: session, faction: selectedFaction, difficulty: selectedDifficulty)
    }

    func joinInternetGame(faction: Int? = nil, difficulty: AIDifficulty = .medio) {
        if let faction { selectedFaction = Renderer.clampedFactionChoice(faction) }
        selectedDifficulty = difficulty
        guard let settings = internetRelaySettings(requiresRoomCode: true) else { return }
        guard let session = MultiplayerSession.relayClient(
                server: settings.server,
                port: settings.port,
                roomCode: settings.roomCode
              ) else {
            showNetworkError("Server relay, porta o codice stanza non validi.")
            return
        }
        startGame(multiplayer: session, faction: selectedFaction, difficulty: selectedDifficulty)
    }

    func internetRelaySettings(requiresRoomCode: Bool) -> (server: String, port: UInt16, roomCode: String)? {
        let defaults = UserDefaults.standard
        let alert = NSAlert()
        alert.messageText = requiresRoomCode ? "Entra via Internet" : "Ospita via Internet"
        alert.informativeText = requiresRoomCode
            ? "Inserisci il relay pubblico e il codice comunicato dall'host."
            : "Il relay genererà un codice stanza se lasci il campo codice vuoto."

        let serverField = NSTextField(string: defaults.string(forKey: "relayServer") ?? "127.0.0.1")
        let portField = NSTextField(string: defaults.string(forKey: "relayPort") ?? String(RelayProtocol.defaultPort))
        let roomField = NSTextField(string: requiresRoomCode ? (defaults.string(forKey: "relayRoom") ?? "") : "")
        serverField.placeholderString = "relay.example.com"
        roomField.placeholderString = requiresRoomCode ? "CODICE STANZA" : "automatico"
        for field in [serverField, portField, roomField] {
            field.widthAnchor.constraint(equalToConstant: 280).isActive = true
        }

        let form = NSStackView(views: [
            NSTextField(labelWithString: "Server relay"), serverField,
            NSTextField(labelWithString: "Porta UDP"), portField,
            NSTextField(labelWithString: "Codice stanza"), roomField
        ])
        form.orientation = .vertical
        form.spacing = 5
        alert.accessoryView = form
        alert.addButton(withTitle: requiresRoomCode ? "Entra" : "Ospita")
        alert.addButton(withTitle: "Annulla")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }

        let server = serverField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let roomCode = RelayProtocol.normalizedRoomCode(roomField.stringValue)
        guard !server.isEmpty, let port = UInt16(portField.stringValue), port > 0,
              (!requiresRoomCode || RelayProtocol.isValidRoomCode(roomCode)),
              (roomCode.isEmpty || RelayProtocol.isValidRoomCode(roomCode)) else { return nil }
        defaults.set(server, forKey: "relayServer")
        defaults.set(String(port), forKey: "relayPort")
        if !roomCode.isEmpty { defaults.set(roomCode, forKey: "relayRoom") }
        return (server, port, roomCode)
    }

    func showNetworkError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Multigiocatore"
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func startGame(multiplayer: MultiplayerSession?, faction: Int, difficulty: AIDifficulty = .medio) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not supported on this Mac")
        }
        let view = makeGameView(device: device)
        let renderer = Renderer(view: view, playerFactionChoice: faction)
        renderer.aiDifficulty = difficulty
        renderer.factionResourceStock[Renderer.firstEnemyFaction] = Renderer.enemyStartingResources.map { Int(Float($0) * difficulty.startingResourcesMultiplier) }
        renderer.factionPopulationCaps[Renderer.firstEnemyFaction] = difficulty.startingPopulationCap
        renderer.enemyAttackTimer = difficulty.attackDelay
        renderer.enemyAI.thinkTimer = difficulty.thinkInterval
        renderer.multiplayer = multiplayer
        if multiplayer?.role == .host {
            let simulation = GameSimulation(
                initialUnitCount: Renderer.unitCount,
                aiDifficulty: difficulty
            )
            renderer.sharedSimulation = simulation
            renderer.applyMultiplayerSnapshot(simulation.makeSnapshot())
        }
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
        cheatConsoleMenuItem.isEnabled = true
        fpsMenuItem.isEnabled = true
        window.contentView = view
        if multiplayer?.role == .host {
            window.title = "Diadochi RTS - \(renderer.playerFactionProfile.name) - Host online"
        } else if multiplayer?.role == .client {
            window.title = "Diadochi RTS - \(renderer.playerFactionProfile.name) - Client online"
        } else {
            window.title = "Diadochi RTS - \(renderer.playerFactionProfile.name)"
        }
        window.makeFirstResponder(view)
    }

    func makeGameView(device: MTLDevice) -> GameView {
        let view = GameView(frame: NSRect(x: 0, y: 0, width: 900, height: 900), device: device)
        view.clearColor = MTLClearColor(red: 0.025, green: 0.028, blue: 0.035, alpha: 1)
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.depthStencilStorageMode = device.supportsFamily(.apple7) ? .memoryless : .private
        view.sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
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
        fpsGraph?.profiler = renderer.profiler
        fpsGraph?.isHidden = !showFPSGraphs
        addFPSGraph(fpsGraph!, to: view)
        renderer.fpsGraph = fpsGraph
        unitSummary = UnitSummaryView(frame: .zero)
        unitSummary?.renderer = renderer
        addUnitSummary(unitSummary!, to: view)
        renderer.unitSummary = unitSummary
        minimap = MiniMapView(frame: .zero)
        minimap?.renderer = renderer
        minimap?.isHidden = false
        addMinimap(minimap!, to: view)
        renderer.minimap = minimap
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
    }

    func addFullOverlay(_ overlay: NSView, to view: NSView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(overlay)
        NSLayoutConstraint.activate([overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor), overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor), overlay.topAnchor.constraint(equalTo: view.topAnchor), overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
    }

    func addResourceBar(_ overlay: NSView, to view: NSView) {
        view.addSubview(overlay)
    }

    func addFPSGraph(_ overlay: NSView, to view: NSView) {
        view.addSubview(overlay)
    }

    func addUnitSummary(_ overlay: NSView, to view: NSView) {
        view.addSubview(overlay)
    }

    func addMinimap(_ overlay: NSView, to view: NSView) {
        view.addSubview(overlay)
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
        cheatConsoleMenuItem.isEnabled = false
        fpsMenuItem.isEnabled = false
        let summaryView = MatchSummaryView(summary: summary)
        summaryView.onNewGame = { [weak self] in self?.startNewGame(difficulty: self?.selectedDifficulty ?? .medio) }
        summaryView.onMainMenu = { [weak self] in self?.showMainMenu() }
        window.contentView = summaryView
        window.title = "Diadochi RTS - Fine partita"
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
        appMenu.addItem(withTitle: "Quit Diadochi RTS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        cheatConsoleMenuItem = NSMenuItem(title: "Console cheat", action: #selector(toggleCheatConsoleFromMenu), keyEquivalent: "")
        cheatConsoleMenuItem.target = self
        cheatConsoleMenuItem.isEnabled = false
        gameMenu.addItem(cheatConsoleMenuItem)
        gameItem.title = "Partita"
        gameItem.submenu = gameMenu
        let viewMenu = NSMenu(title: "View")
        fpsMenuItem = NSMenuItem(title: "FPS Graphs", action: #selector(toggleFPSGraphs(_:)), keyEquivalent: "f")
        fpsMenuItem.target = self
        fpsMenuItem.state = .off
        fpsMenuItem.isEnabled = false
        viewMenu.addItem(fpsMenuItem)
        viewItem.title = "View"
        viewItem.submenu = viewMenu
        NSApp.mainMenu = mainMenu
    }

    func showOptions() {
        let alert = NSAlert()
        alert.messageText = "Opzioni"
        alert.informativeText = ""
        alert.accessoryView = makeMusicOptionsView()
        alert.addButton(withTitle: "OK")
        alert.runModal()
        musicVolumeLabel = nil
        musicTrackLabel = nil
    }

    func makeMusicOptionsView() -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: music.hasPlaylist ? 120 : 58))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        let label = NSTextField(labelWithString: musicVolumeText())
        label.alignment = .center
        musicVolumeLabel = label

        let slider = NSSlider(value: Double(music.volume), minValue: 0, maxValue: 1, target: self, action: #selector(musicVolumeChanged(_:)))
        slider.isContinuous = true
        slider.numberOfTickMarks = 6
        slider.widthAnchor.constraint(equalToConstant: 300).isActive = true

        stack.addArrangedSubview(label)
        stack.addArrangedSubview(slider)

        if music.hasPlaylist {
            let trackLabel = NSTextField(labelWithString: music.currentTrackName)
            trackLabel.alignment = .center
            trackLabel.font = .systemFont(ofSize: 11, weight: .medium)
            trackLabel.textColor = NSColor(white: 0.7, alpha: 1)
            musicTrackLabel = trackLabel
            stack.addArrangedSubview(trackLabel)

            let buttonStack = NSStackView()
            buttonStack.orientation = .horizontal
            buttonStack.spacing = 12
            buttonStack.alignment = .centerY
            buttonStack.distribution = .equalCentering

            let prev = NSButton(title: "⏮ Precedente", target: self, action: #selector(musicPrevTrack))
            prev.bezelStyle = .rounded
            prev.font = .systemFont(ofSize: 11)
            let next = NSButton(title: "Successiva ⏭", target: self, action: #selector(musicNextTrack))
            next.bezelStyle = .rounded
            next.font = .systemFont(ofSize: 11)
            buttonStack.addArrangedSubview(prev)
            buttonStack.addArrangedSubview(next)
            stack.addArrangedSubview(buttonStack)
        }

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    func musicVolumeText() -> String {
        "Musica \(Int(round(music.volume * 100)))%"
    }

    @objc func newGameFromMenu() {
        guard let renderer, !renderer.matchFinished else {
            startNewGame(difficulty: selectedDifficulty)
            return
        }
        renderer.finishMatch(reason: "player_exit")
    }
    @objc func optionsFromMenu() { showOptions() }
    @objc func exitMatch() { renderer?.finishMatch(reason: "player_exit") }
    @objc func toggleCheatConsoleFromMenu() {
        guard let gameView = window.contentView as? GameView else { return }
        gameView.toggleCheatConsole()
    }
    @objc func musicVolumeChanged(_ sender: NSSlider) {
        music.setVolume(sender.floatValue)
        musicVolumeLabel?.stringValue = musicVolumeText()
    }
    @objc func musicNextTrack() {
        music.skipToNext()
        musicTrackLabel?.stringValue = music.currentTrackName
    }
    @objc func musicPrevTrack() {
        music.skipToPrevious()
        musicTrackLabel?.stringValue = music.currentTrackName
    }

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
    view.sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
    let renderer = Renderer(view: view)
    renderer.enemyAIEnabled = false
    return renderer
}

func stressPrint(_ text: String) {
    print(text)
    fflush(stdout)
}

func stressElapsedMS(_ body: () -> Void) -> Double {
    let start = CACurrentMediaTime()
    body()
    return (CACurrentMediaTime() - start) * 1000
}

func selectStressUnits(_ renderer: Renderer, indices: [Int]) {
    let selected = Set(indices)
    for i in renderer.units.indices { renderer.units[i].selected = selected.contains(i) }
}

func stressWorkers(_ renderer: Renderer, limit: Int) -> [Int] {
    var workers: [Int] = []
    for i in renderer.units.indices where renderer.isFriendlyAlive(i) && renderer.units[i].kind == Renderer.workerKind {
        workers.append(i)
        if workers.count == limit { break }
    }
    return workers
}

func issueStressOrder(_ renderer: Renderer, indices: Range<Int>, target: Int) {
    selectStressUnits(renderer, indices: Array(indices))
    renderer.setGroupPath(to: Renderer.cellCenter(target))
}

func issueKindStressOrder(_ renderer: Renderer, kind: Int, target: Int) {
    let indices = renderer.units.indices.filter { renderer.units[$0].kind == kind && renderer.isFriendlyAlive($0) }
    selectStressUnits(renderer, indices: indices)
    renderer.setGroupPath(to: Renderer.cellCenter(target))
}

func issueWorkerGatherStressOrder(_ renderer: Renderer, resource: Int, workerLimit: Int) -> Double {
    selectStressUnits(renderer, indices: stressWorkers(renderer, limit: workerLimit))
    return stressElapsedMS { _ = renderer.assignSelectedWorkers(to: resource) }
}

func freeStressCells(near center: Int, count: Int, renderer: Renderer, reserved: inout Set<Int>) -> [Int] {
    let cx = Renderer.cellX(center)
    let cz = Renderer.cellZ(center)
    var cells: [Int] = []
    for radius in 3...36 {
        for z in max(0, cz - radius)...min(Renderer.gridSize - 1, cz + radius) {
            for x in max(0, cx - radius)...min(Renderer.gridSize - 1, cx + radius) where abs(x - cx) == radius || abs(z - cz) == radius {
                let cell = Renderer.index(x: x, z: z)
                guard !reserved.contains(cell), !renderer.blockedCells.contains(cell) else { continue }
                reserved.insert(cell)
                cells.append(cell)
                if cells.count == count { return cells }
            }
        }
    }
    return cells
}

func issueLoadedWorkerReturnStressOrder(_ renderer: Renderer, resource: Int, workerLimit: Int) -> Double {
    guard renderer.resourceNodes.indices.contains(resource) else { return 0 }
    let workers = stressWorkers(renderer, limit: workerLimit)
    let workerSet = Set(workers)
    var reserved = renderer.occupiedCells(excluding: workerSet)
    let resourceCell = Renderer.cellFor(renderer.resourceNodes[resource].position)
    let cells = freeStressCells(near: resourceCell, count: workers.count, renderer: renderer, reserved: &reserved)
    for (worker, cell) in zip(workers, cells) {
        renderer.units[worker].position = Renderer.cellCenter(cell)
        renderer.units[worker].path = []
        renderer.units[worker].goal = -1
        renderer.units[worker].carrying = renderer.workerCapacity(for: worker)
        renderer.units[worker].carryingKind = renderer.resourceNodes[resource].kind
        renderer.units[worker].resourceTarget = resource
        renderer.units[worker].returningResource = true
        renderer.units[worker].harvestTimer = 0
    }
    renderer.rebuildUnitGrid()
    selectStressUnits(renderer, indices: workers)
    return stressElapsedMS { _ = renderer.assignSelectedWorkers(to: resource) }
}

struct StressResult {
    var name: String
    var minFPS: Float
    var avgMS: Double
    var worstMS: Double
    var waiting: Int
    var active: Int
    var carrying: Int
    var maxWait: Int
    var orderMS: Double
    var minimapAvgMS: Double
    var hotspots: [FrameProfilerRow]
}

func runStressScenario(_ name: String, frames: Int, minimapEvery: Int = 0, setup: (Renderer) -> Double) -> StressResult {
    stressPrint("RUN \(name)")
    let renderer = makeStressRenderer()
    let orderMS = setup(renderer)
    var minFPS = Float.greatestFiniteMagnitude
    var totalFPS: Float = 0
    var totalMS: Double = 0
    var worstMS: Double = 0
    var maxWait = 0
    var minimapTotalMS: Double = 0
    var minimapFrames = 0
    for frame in 0..<frames {
        renderer.profiler.beginFrame()
        let start = CACurrentMediaTime()
        renderer.updateGame(dt: 1 / 60)
        if renderer.terrainBufferDirty {
            let section = renderer.profiler.start()
            renderer.updateTerrainBuffer()
            renderer.profiler.stop("terrain", section)
        }
        var section = renderer.profiler.start()
        renderer.updateResourceBuffer()
        renderer.updateUnitBuffers()
        renderer.profiler.stop("units", section)
        section = renderer.profiler.start()
        renderer.updateHealthBarBuffer()
        renderer.updateCarryIndicatorBuffer()
        renderer.profiler.stop("bars", section)
        var fogUpdatedThisFrame = false
        if renderer.fogBufferDirty || renderer.frameIndex.isMultiple(of: Renderer.fogRefreshFrames) {
            section = renderer.profiler.start()
            renderer.updateFogBuffer()
            renderer.profiler.stop("fog", section)
            fogUpdatedThisFrame = true
        }
        if minimapEvery > 0, frame.isMultiple(of: minimapEvery) {
            renderer.minimapTextureDirty = true
        }
        if renderer.minimapTextureDirty && !fogUpdatedThisFrame {
            section = renderer.profiler.start()
            renderer.updateMinimapTexture()
            let elapsed = (CACurrentMediaTime() - section) * 1000
            minimapTotalMS += elapsed
            minimapFrames += 1
            renderer.profiler.stop("minimap", section)
        }
        renderer.profiler.endFrame()
        maxWait = max(maxWait, renderer.units.map(\.waitFrames).max() ?? 0)
        let elapsed = CACurrentMediaTime() - start
        worstMS = max(worstMS, elapsed * 1000)
        totalMS += elapsed * 1000
        let fps = Float(1 / max(elapsed, 0.000001))
        minFPS = min(minFPS, fps)
        totalFPS += fps
    }
    let active = renderer.units.filter { $0.goal >= 0 }.count
    let waiting = renderer.units.filter { $0.goal >= 0 && $0.path.isEmpty }.count
    let carrying = renderer.units.filter { $0.carrying > 0 }.count
    let hotspots = renderer.profiler.rows()
        .filter { $0.name != "frame" }
        .sorted {
            if $0.maxMs != $1.maxMs { return $0.maxMs > $1.maxMs }
            return $0.avgMs > $1.avgMs
        }
    let result = StressResult(
        name: name,
        minFPS: minFPS,
        avgMS: totalMS / Double(max(1, frames)),
        worstMS: worstMS,
        waiting: waiting,
        active: active,
        carrying: carrying,
        maxWait: maxWait,
        orderMS: orderMS,
        minimapAvgMS: minimapFrames > 0 ? minimapTotalMS / Double(minimapFrames) : 0,
        hotspots: Array(hotspots.prefix(5))
    )
    printStressResult(result, avgFPS: totalFPS / Float(max(1, frames)))
    return result
}

func printStressResult(_ result: StressResult, avgFPS: Float) {
    let padded = result.name.padding(toLength: 24, withPad: " ", startingAt: 0)
    stressPrint(String(
        format: "%@ order %6.2f ms  min %6.1f fps  avg %6.1f fps  avg %6.2f ms  worst %6.2f ms  active %3d  waiting %3d  carrying %3d  maxWait %3d  minimapAvg %5.2f ms",
        padded,
        result.orderMS,
        result.minFPS,
        avgFPS,
        result.avgMS,
        result.worstMS,
        result.active,
        result.waiting,
        result.carrying,
        result.maxWait,
        result.minimapAvgMS
    ))
    let hot = result.hotspots.map { String(format: "%@ max %.2f avg %.2f", $0.name, $0.maxMs, $0.avgMs) }.joined(separator: " | ")
    if !hot.isEmpty { stressPrint("  hot: \(hot)") }
}

func runStressTests() {
    let targetA = Renderer.index(x: 150, z: 150)
    let targetB = Renderer.index(x: 34, z: 150)
    let targetC = Renderer.index(x: 152, z: 38)
    let west = Renderer.index(x: 18, z: 96)
    let east = Renderer.index(x: 174, z: 96)
    let north = Renderer.index(x: 96, z: 174)
    let south = Renderer.index(x: 96, z: 18)
    stressPrint("Diadochi RTS stress test: CPU simulation + texture fog + Metal minimap texture")
    let results = [
        runStressScenario("gather-food-120", frames: 180, minimapEvery: 12) {
            issueWorkerGatherStressOrder($0, resource: 0, workerLimit: 120)
        },
        runStressScenario("carry-return-120", frames: 180, minimapEvery: 12) {
            issueLoadedWorkerReturnStressOrder($0, resource: 0, workerLimit: 120)
        },
        runStressScenario("fog-minimap-redraw", frames: 24, minimapEvery: 1) { renderer in
            stressElapsedMS {
                renderer.updateFogBuffer()
                renderer.updateTerrainBuffer()
            }
        },
        runStressScenario("dense-240", frames: 120) { issueStressOrder($0, indices: 0..<240, target: targetA); return 0 },
        runStressScenario("split-orders", frames: 120) {
            issueStressOrder($0, indices: 0..<120, target: targetB)
            issueStressOrder($0, indices: 120..<240, target: targetC)
            return 0
        },
        runStressScenario("four-groups-sides", frames: 120) {
            issueKindStressOrder($0, kind: 0, target: west)
            issueKindStressOrder($0, kind: 1, target: east)
            issueKindStressOrder($0, kind: 2, target: north)
            issueKindStressOrder($0, kind: 3, target: south)
            return 0
        },
        runStressScenario("all-480-move", frames: 120) { issueStressOrder($0, indices: 0..<480, target: targetA); return 0 }
    ]
    let worstFrame = results.map(\.worstMS).max() ?? 0
    let worstAvg = results.map(\.avgMS).max() ?? 0
    let requiredFPS = results.map(\.minFPS).min() ?? 0
    let strict = CommandLine.arguments.contains("--stress-test-strict")
    let frameBudgetMS = 1000.0 / 60.0
    let severeBudgetMS = 1000.0 / 30.0
    if worstFrame <= frameBudgetMS {
        stressPrint(String(format: "PASS target 60 fps: worst frame %.2f ms", worstFrame))
    } else {
        stressPrint(String(format: "WARN target 60 fps missed: worst frame %.2f ms, worst avg %.2f ms", worstFrame, worstAvg))
    }
    if worstFrame > severeBudgetMS {
        stressPrint(String(format: "WARN severe CPU frame budget missed: worst frame %.2f ms", worstFrame))
    }
    if results[5].waiting > 40 {
        stressPrint("WARN four-groups-sides leaves \(results[5].waiting) units waiting")
    }
    if strict {
        guard worstFrame <= severeBudgetMS else { fatalError("FAIL severe CPU frame budget > 33.3 ms") }
        guard results[5].waiting <= 40 else { fatalError("FAIL four-groups-sides leaves too many units waiting") }
        guard requiredFPS >= 60 else { fatalError("FAIL strict min target < 60 fps") }
    }
    stressPrint("DONE stress test")
}
if CommandLine.arguments.contains("--stress-test") || CommandLine.arguments.contains("--stress-test-strict") {
    runStressTests()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}

// MiniHex — local push-to-talk dictation for macOS 13+ (Intel and Apple silicon).
// Hold the dictation key, speak, release: whisper.cpp transcribes on this Mac and the
// text is pasted where the cursor is. This program contains no networking code.

import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement
import QuartzCore

// MARK: - Settings

enum Key: String, CaseIterable {
    case rightOption, leftOption, rightCommand, fn
    var label: String {
        switch self {
        case .rightOption: return "Option droite ⌥"
        case .leftOption: return "Option gauche ⌥"
        case .rightCommand: return "Commande droite ⌘"
        case .fn: return "Fn / 🌐"
        }
    }
    var keyCode: UInt16 {
        switch self {
        case .rightOption: return 61
        case .leftOption: return 58
        case .rightCommand: return 54
        case .fn: return 63
        }
    }
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .rightOption, .leftOption: return .option
        case .rightCommand: return .command
        case .fn: return .function
        }
    }
}

struct Settings {
    static let d = UserDefaults.standard
    static var model: String {
        get { d.string(forKey: "model") ?? "ggml-small-q5_1.bin" }
        set { d.set(newValue, forKey: "model") }
    }
    static var language: String {
        get { d.string(forKey: "language") ?? "fr" }
        set { d.set(newValue, forKey: "language") }
    }
    static var key: Key {
        get { Key(rawValue: d.string(forKey: "key") ?? "") ?? .rightOption }
        set { d.set(newValue.rawValue, forKey: "key") }
    }
    static var sounds: Bool {
        get { d.object(forKey: "sounds") as? Bool ?? true }
        set { d.set(newValue, forKey: "sounds") }
    }
    static var restoreClipboard: Bool {
        get { d.object(forKey: "restoreClipboard") as? Bool ?? true }
        set { d.set(newValue, forKey: "restoreClipboard") }
    }
}

let modelsDir: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("MiniHex/models", isDirectory: true)
}()

/// Models shipped inside the app bundle (Contents/Resources/models), for the ready-to-use downloads.
let bundledModelsDir: URL? = Bundle.main.resourceURL?.appendingPathComponent("models", isDirectory: true)

/// Full path of a model: the user's folder first, then the app bundle.
func modelPath(_ file: String) -> String? {
    for dir in [modelsDir, bundledModelsDir].compactMap({ $0 }) {
        let p = dir.appendingPathComponent(file).path
        if FileManager.default.fileExists(atPath: p) { return p }
    }
    return nil
}

/// All available models (user folder + bundle), without duplicates.
func availableModels() -> [String] {
    let names = [modelsDir, bundledModelsDir].compactMap { $0 }.flatMap {
        (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? []
    }
    return Array(Set(names.filter { $0.hasSuffix(".bin") })).sorted()
}

func modelLabel(_ file: String) -> String {
    switch file {
    case "ggml-base.bin": return "Rapide (base)"
    case "ggml-small-q5_1.bin": return "Précis (small)"
    case "ggml-large-v3-turbo-q5_0.bin": return "Max (large-v3-turbo)"
    default: return file.replacingOccurrences(of: "ggml-", with: "").replacingOccurrences(of: ".bin", with: "")
    }
}

// MARK: - Diagnostic log (steps and sizes only, never audio or transcript text)

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MiniHex.log")
func dlog(_ msg: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(msg)\n"
    if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
}

// MARK: - Audio capture (16 kHz mono float, only while the key is held)

final class Recorder {
    private let engine = AVAudioEngine()
    private var samples: [Float] = []
    private let lock = NSLock()
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private(set) var running = false
    /// Called on the main thread with the loudness of each captured chunk (0…1).
    var onLevel: ((Float) -> Void)?

    func start() throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "MiniHex", code: 1, userInfo: [NSLocalizedDescriptionKey: "Aucun micro disponible"])
        }
        guard let converter = AVAudioConverter(from: format, to: target) else {
            throw NSError(domain: "MiniHex", code: 2, userInfo: [NSLocalizedDescriptionKey: "Format audio non pris en charge"])
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let ratio = self.target.sampleRate / format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: self.target, frameCapacity: capacity) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            if let error { dlog("convert error: \(error)") }
            guard error == nil, let ch = out.floatChannelData, out.frameLength > 0 else { return }
            let chunk = UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength))
            self.lock.lock(); self.samples.append(contentsOf: chunk); self.lock.unlock()
            let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1)))
            DispatchQueue.main.async { self.onLevel?(min(1, rms * 12)) }
        }
        engine.prepare()
        try engine.start()
        running = true
        dlog("record start: input \(format.sampleRate) Hz, \(format.channelCount) ch, mic auth=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
    }

    func stop() -> [Float] {
        if running {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
        }
        lock.lock(); defer { lock.unlock() }
        return samples
    }
}

// MARK: - Transcription (whisper.cpp, CPU, in-process)

final class Transcriber {
    private var ctx: OpaquePointer?
    private var loadedModel: String?
    let queue = DispatchQueue(label: "minihex.whisper", qos: .userInitiated)

    init() {
        whisper_log_set({ _, _, _ in }, nil)
    }

    /// Runs on `queue`.
    func ensureLoaded(_ model: String) -> Bool {
        if loadedModel == model, ctx != nil { return true }
        if let ctx { whisper_free(ctx) }
        ctx = nil; loadedModel = nil
        guard let path = modelPath(model) else { return false }
        var cp = whisper_context_default_params()
        cp.use_gpu = false
        ctx = whisper_init_from_file_with_params(path, cp)
        if ctx != nil { loadedModel = model }
        return ctx != nil
    }

    /// Runs on `queue`.
    /// Runs on `queue`. Long recordings are cut at pauses into windows of 18 to 28 s,
    /// each decoded on its own: Whisper skips and repeats passages when it has to walk
    /// through several 30 s windows by itself without timestamps.
    func transcribe(_ pcm: [Float], model: String, language: String,
                    progress: ((Int, Int) -> Void)? = nil) -> String? {
        guard ensureLoaded(model) else { return nil }
        let chunks = Transcriber.split(pcm)
        dlog("split \(pcm.count) samples into \(chunks.count) chunk(s): " + chunks.map { String(format: "%.1fs", Double($0.count) / 16_000) }.joined(separator: " "))
        var parts: [String] = []
        for (i, chunk) in chunks.enumerated() {
            progress?(i + 1, chunks.count)
            var audio = chunk
            if audio.count < 17_600 { audio += [Float](repeating: 0, count: 17_600 - audio.count) }
            guard let t = transcribeWindow(audio, language: language) else { return nil }
            if !t.isEmpty { parts.append(t) }
        }
        return parts.joined(separator: " ")
    }

    /// Cuts 16 kHz audio at pauses into pieces of at most `maxLen` seconds and drops
    /// pieces without speech (Whisper invents text on silence).
    static func split(_ pcm: [Float], maxLen: Double = 28, minLen: Double = 18) -> [[Float]] {
        let frame = 480 // 30 ms
        let n = pcm.count / frame
        guard n > 0 else { return [] }
        var energy = [Float](repeating: 0, count: n)
        for f in 0..<n {
            var sum: Float = 0
            for i in (f * frame)..<((f + 1) * frame) { sum += pcm[i] * pcm[i] }
            energy[f] = sqrt(sum / Float(frame))
        }
        let sorted = energy.sorted()
        let floor = sorted[min(n - 1, n / 10)]
        let speech = max(floor * 3, 0.006)
        let quiet = max(floor * 1.8, 0.004)
        let maxF = Int(maxLen * 1000 / 30), minF = Int(minLen * 1000 / 30), pauseF = 13 // ~0.4 s

        var cuts: [Int] = [0]
        var start = 0, silentRun = 0, f = 0
        while f < n {
            silentRun = energy[f] < quiet ? silentRun + 1 : 0
            let len = f - start
            if len >= minF && silentRun >= pauseF {
                let cut = f - silentRun / 2
                cuts.append(cut); start = cut; silentRun = 0
            } else if len >= maxF {
                // No pause long enough: cut at the quietest frame of the last 5 s.
                let from = max(start + minF, f - 166)
                var best = f
                for g in from...f where energy[g] < energy[best] { best = g }
                cuts.append(best); start = best; silentRun = 0
            }
            f += 1
        }
        cuts.append(n)
        var chunks: [[Float]] = []
        for k in 0..<(cuts.count - 1) {
            let a = cuts[k], b = cuts[k + 1]
            guard b > a else { continue }
            let voiced = energy[a..<b].filter { $0 >= speech }.count
            if voiced < 8 { continue } // under ~0.25 s of speech
            let lo = a * frame, hi = (k == cuts.count - 2) ? pcm.count : b * frame
            chunks.append(Array(pcm[lo..<hi]))
        }
        return chunks
    }

    /// Runs on `queue`: one window of at most 30 s.
    private func transcribeWindow(_ pcm: [Float], language: String) -> String? {
        guard let ctx else { return nil }
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        p.n_threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount)))
        p.no_context = true
        p.single_segment = false
        p.max_len = 0
        p.print_progress = false
        p.print_realtime = false
        p.print_timestamps = false
        p.print_special = false
        p.suppress_blank = true
        p.suppress_nst = true
        p.no_timestamps = true
        let rc: Int32 = language.withCString { lang in
            p.language = lang
            return pcm.withUnsafeBufferPointer { buf in
                whisper_full(ctx, p, buf.baseAddress, Int32(buf.count))
            }
        }
        guard rc == 0 else { dlog("whisper_full rc=\(rc)"); return nil }
        var text = ""
        for i in 0..<whisper_full_n_segments(ctx) {
            if let s = whisper_full_get_segment_text(ctx, i) { text += String(cString: s) }
        }
        return clean(text)
    }

    private func clean(_ raw: String) -> String {
        var t = raw
        // Drop non-speech annotations such as [Musique] or (rires).
        t = t.replacingOccurrences(of: "\\[[^\\]]*\\]|\\([^)]*\\)|\\*[^*]*\\*", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        // Whisper's well-known hallucinations on silence.
        let junk = ["sous-titres réalisés par", "sous-titrage st'", "amara.org", "merci d'avoir regardé",
                    "thanks for watching", "thank you for watching", "sous-titrage société radio-canada"]
        let lower = t.lowercased()
        if junk.contains(where: { lower.contains($0) }) && t.count < 80 { return "" }
        if t == "." || t == "..." || t == "…" { return "" }
        return t
    }
}

// MARK: - Output (paste at the cursor)

enum Paster {
    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        var saved: [NSPasteboardItem] = []
        if Settings.restoreClipboard {
            for item in pb.pasteboardItems ?? [] {
                let copy = NSPasteboardItem()
                for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
                saved.append(copy)
            }
        }
        pb.clearContents()
        pb.setString(text, forType: .string)
        let changeAfterOurs = pb.changeCount

        let src = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9 // the V key position, same on AZERTY and QWERTY
        let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        dlog("paste: \(text.count) chars, AX trusted=\(AXIsProcessTrusted()), events ok=\(down != nil && up != nil), front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        if Settings.restoreClipboard {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                // Restore only if nobody else touched the clipboard meanwhile.
                guard pb.changeCount == changeAfterOurs else { return }
                pb.clearContents()
                if !saved.isEmpty { pb.writeObjects(saved) }
            }
        }
    }
}

// MARK: - Recording window (floats above everything, never takes the focus)

final class LevelBar: NSView {
    var level: CGFloat = 0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let bars = 14
        let gap: CGFloat = 3
        let w = (bounds.width - gap * CGFloat(bars - 1)) / CGFloat(bars)
        for i in 0..<bars {
            // A small symmetric "waveform": centre bars react most.
            let centre = 1 - abs(CGFloat(i) - CGFloat(bars - 1) / 2) / (CGFloat(bars) / 2)
            let h = max(4, bounds.height * min(1, level * (0.45 + 0.75 * centre)))
            let r = NSRect(x: CGFloat(i) * (w + gap), y: (bounds.height - h) / 2, width: w, height: h)
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: r, xRadius: w / 2, yRadius: w / 2).fill()
        }
    }
}

final class RecordingPanel: NSPanel {
    enum Phase { case recording, transcribing, done(String) }
    func setProgress(_ i: Int, _ n: Int) {
        titleLabel.stringValue = n > 1 ? "Transcription… \(i)/\(n)" : "Transcription…"
    }
    private let dot = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "0:00")
    private let bar = LevelBar()
    private let stopButton = NSButton()
    private var timer: Timer?
    private var started = Date()
    private var shownLevel: CGFloat = 0
    var onStop: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 340, height: 64),
                   styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true

        let bg = NSVisualEffectView(frame: contentRect(forFrameRect: frame))
        bg.material = .hudWindow
        bg.appearance = NSAppearance(named: .vibrantDark)
        bg.state = .active
        bg.blendingMode = .behindWindow
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 32
        bg.layer?.masksToBounds = true
        contentView = bg

        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 7
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .white
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        timeLabel.textColor = NSColor.white.withAlphaComponent(0.7)
        stopButton.bezelStyle = .regularSquare
        stopButton.isBordered = false
        stopButton.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Arrêter")?
            .withSymbolConfiguration(.init(pointSize: 26, weight: .regular))
        stopButton.contentTintColor = .white
        stopButton.target = self
        stopButton.action = #selector(stopPressed)
        stopButton.toolTip = "Arrêter et transcrire"

        for v in [dot, titleLabel, bar, timeLabel, stopButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bg.addSubview(v)
        }
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 22),
            dot.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 14), dot.heightAnchor.constraint(equalToConstant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            bar.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 14),
            bar.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 90), bar.heightAnchor.constraint(equalToConstant: 26),
            timeLabel.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 12),
            timeLabel.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            stopButton.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -16),
            stopButton.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            stopButton.widthAnchor.constraint(equalToConstant: 30), stopButton.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @objc private func stopPressed() { onStop?() }

    func setLevel(_ l: Float) {
        // Rise fast, fall slowly, so the bars feel alive.
        let v = CGFloat(l)
        shownLevel = v > shownLevel ? v : shownLevel * 0.85 + v * 0.15
        bar.level = shownLevel
    }

    func show(_ phase: Phase) {
        timer?.invalidate(); timer = nil
        dot.layer?.removeAllAnimations()
        switch phase {
        case .recording:
            started = Date()
            titleLabel.stringValue = "J'écoute…"
            dot.layer?.backgroundColor = NSColor.systemRed.cgColor
            bar.isHidden = false; timeLabel.isHidden = false; stopButton.isHidden = false
            timeLabel.stringValue = "0:00"
            shownLevel = 0; bar.level = 0
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1; pulse.toValue = 0.25; pulse.duration = 0.7
            pulse.autoreverses = true; pulse.repeatCount = .infinity
            dot.layer?.add(pulse, forKey: "pulse")
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self else { return }
                let t = Int(Date().timeIntervalSince(self.started))
                self.timeLabel.stringValue = String(format: "%d:%02d", t / 60, t % 60)
            }
        case .transcribing:
            titleLabel.stringValue = "Transcription…"
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            bar.isHidden = true; stopButton.isHidden = true
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1; pulse.toValue = 0.3; pulse.duration = 0.4
            pulse.autoreverses = true; pulse.repeatCount = .infinity
            dot.layer?.add(pulse, forKey: "pulse")
        case .done(let message):
            titleLabel.stringValue = message
            dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            bar.isHidden = true; timeLabel.isHidden = true; stopButton.isHidden = true
        }
        place()
        alphaValue = 1
        orderFrontRegardless()
    }

    func hide(after delay: TimeInterval = 0) {
        timer?.invalidate(); timer = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                self.animator().alphaValue = 0
            }, completionHandler: { self.orderOut(nil); self.alphaValue = 1 })
        }
    }

    /// Bottom centre of the screen with the mouse, just above the Dock.
    private func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: vf.midX - frame.width / 2, y: vf.minY + 24))
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let recorder = Recorder()
    private let transcriber = Transcriber()
    private let panel = RecordingPanel()
    private enum Mode { case none, hold, click }
    private var mode: Mode = .none
    private var keyDown = false
    private var cancelled = false
    private var pressStart = Date()
    private var busy = false
    private var monitors: [Any] = []
    private var lastInfo = "Prêt"
    /// The last app other than MiniHex that was in front: where the text goes after a Dock click.
    private var previousApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ note: Notification) {
        try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        // If the chosen model is missing (first launch of a ready-to-use download), use the best one present.
        if modelPath(Settings.model) == nil {
            let avail = availableModels()
            let order = ["ggml-large-v3-turbo-q5_0.bin", "ggml-small-q5_1.bin", "ggml-base.bin"]
            if let best = order.first(where: avail.contains) ?? avail.first { Settings.model = best }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        setIcon(.idle)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        installMainMenu()

        recorder.onLevel = { [weak self] l in self?.panel.setLevel(l) }
        panel.onStop = { [weak self] in self?.finish() }

        let ws = NSWorkspace.shared
        if let front = ws.frontmostApplication, front != NSRunningApplication.current { previousApp = front }
        ws.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app != NSRunningApplication.current else { return }
            self?.previousApp = app
        }

        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        AVCaptureDevice.requestAccess(for: .audio) { _ in }

        installMonitors()
        dlog("launch: AX trusted=\(AXIsProcessTrusted()), mic auth=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue), monitors=\(monitors.count)")
        let model = Settings.model
        transcriber.queue.async { _ = self.transcriber.ensureLoaded(model) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.hide(nil) }
    }

    /// A click on the Dock icon starts a recording; the next click (or the stop button,
    /// or the dictation key) stops it and pastes into the app that was in front before.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dlog("dock click (mode=\(mode))")
        switch mode {
        case .none: begin(.click)
        case .click: finish()
        case .hold: break
        }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let m = NSMenu()
        m.addItem(item(mode == .none ? "Démarrer la dictée" : "Arrêter et transcrire", #selector(toggleFromMenu)))
        // Model choice right from the Dock icon (right-click): one line per model, current one ticked.
        let models = availableModels()
        if !models.isEmpty {
            m.addItem(.separator())
            for file in models {
                let i = item("Version " + modelLabel(file), #selector(pickModel(_:)))
                i.representedObject = file
                i.state = file == Settings.model ? .on : .off
                m.addItem(i)
            }
        }
        return m
    }

    @objc private func toggleFromMenu() {
        if mode == .none { begin(.click) } else { finish() }
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Masquer MiniHex", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quitter MiniHex", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = main
    }

    // Hotkey: hold the chosen modifier alone. Any other key pressed while it is held
    // cancels (so Option+letter for accents keeps working).
    private func installMonitors() {
        let flags: (NSEvent) -> Void = { [weak self] e in self?.handleFlags(e) }
        let keys: (NSEvent) -> Void = { [weak self] _ in self?.handleOtherKey() }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keys) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { keys($0); return $0 }) { monitors.append(m) }
    }

    private func handleFlags(_ e: NSEvent) {
        let key = Settings.key
        let all: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]
        let others = all.subtracting(key.flag)
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if e.keyCode == key.keyCode {
            let pressed = mods.contains(key.flag)
            if pressed && !keyDown {
                keyDown = true
                if mode == .click { finish(); return }          // key stops a Dock-started recording
                if mods.intersection(others).isEmpty { begin(.hold) } else { cancelled = true }
            } else if !pressed && keyDown {
                keyDown = false
                if mode == .hold { finish() }
            }
        } else if keyDown && mode == .hold && !mods.intersection(others).isEmpty {
            cancel()
        }
    }

    private func handleOtherKey() {
        if keyDown && mode == .hold { cancel() }
    }

    private func begin(_ m: Mode) {
        cancelled = false
        guard !busy, mode == .none else { return }
        guard AXIsProcessTrusted() else {
            lastInfo = "Autorisez MiniHex dans Accessibilité"
            dlog("begin refused: not AX trusted")
            panel.show(.done("Autorisez MiniHex dans Accessibilité"))
            panel.hide(after: 2.5)
            NSSound.beep()
            return
        }
        do {
            try recorder.start()
            mode = m
            pressStart = Date()
            setIcon(.recording)
            panel.show(.recording)
            NSApp.dockTile.badgeLabel = "●"
            if Settings.sounds { NSSound(named: "Tink")?.play() }
        } catch {
            lastInfo = "Micro : \(error.localizedDescription)"
            dlog("record start failed: \(error)")
            panel.show(.done("Micro indisponible"))
            panel.hide(after: 2)
            setIcon(.idle)
        }
    }

    private func cancel() {
        guard !cancelled else { return }
        cancelled = true
        if recorder.running { _ = recorder.stop() }
        mode = .none
        NSApp.dockTile.badgeLabel = nil
        setIcon(.idle)
        panel.hide()
    }

    private func finish() {
        guard recorder.running else { mode = .none; return }
        let wasClick = mode == .click
        mode = .none
        NSApp.dockTile.badgeLabel = nil
        let pcm = recorder.stop()
        let held = Date().timeIntervalSince(pressStart)
        dlog(String(format: "record stop: held %.2fs, %d samples, click=%d", held, pcm.count, wasClick ? 1 : 0))
        if cancelled || held < 0.3 { setIcon(.idle); panel.hide(); return }
        if Settings.sounds { NSSound(named: "Pop")?.play() }
        let rms = sqrt(pcm.reduce(0) { $0 + $1 * $1 } / Float(max(pcm.count, 1)))
        dlog(String(format: "rms=%.5f", rms))
        if rms < 0.002 { nothingHeard(); return }

        var audio = pcm
        if audio.count < 17_600 { audio += [Float](repeating: 0, count: 17_600 - audio.count) }

        busy = true
        setIcon(.working)
        panel.show(.transcribing)
        let model = Settings.model, lang = Settings.language
        let t0 = Date()
        transcriber.queue.async {
            let text = self.transcriber.transcribe(audio, model: model, language: lang) { i, n in
                DispatchQueue.main.async { self.panel.setProgress(i, n) }
            }
            let dt = Date().timeIntervalSince(t0)
            dlog(String(format: "transcribed in %.2fs -> %@", dt, text == nil ? "nil" : "\(text!.count) chars"))
            DispatchQueue.main.async {
                self.busy = false
                self.setIcon(.idle)
                guard let text else {
                    self.lastInfo = "Modèle introuvable : \(modelLabel(model))"
                    self.panel.show(.done("Modèle introuvable")); self.panel.hide(after: 2)
                    NSSound.beep(); return
                }
                if text.isEmpty { self.nothingHeard(); return }
                self.lastInfo = String(format: "%.1f s d'audio → %.1f s", Double(pcm.count) / 16_000, dt)
                self.deliver(text)
            }
        }
    }

    private func nothingHeard() {
        lastInfo = "Rien entendu"
        setIcon(.idle)
        panel.show(.done("Rien entendu"))
        panel.hide(after: 1.2)
    }

    /// Pastes into the app the user was working in. After a Dock click MiniHex is in
    /// front, so that app is brought back first.
    private func deliver(_ text: String) {
        lastText = text
        let me = NSRunningApplication.current
        let frontIsMe = { NSWorkspace.shared.frontmostApplication == me }
        let paste = {
            if frontIsMe() {
                // Nowhere to paste: keep the text on the clipboard instead of losing it.
                dlog("paste target is MiniHex itself: text left on the clipboard")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self.panel.show(.done("Texte copié — ⌘V pour le coller"))
                self.panel.hide(after: 3)
                return
            }
            Paster.paste(text)
            self.panel.show(.done("Texte collé"))
            self.panel.hide(after: 0.8)
        }
        guard frontIsMe(), let target = previousApp, !target.isTerminated else { paste(); return }
        // MiniHex is in front (Dock click, or just launched): bring back the app the user
        // was in, and wait until it really is in front before pasting.
        target.activate(options: [])
        var tries = 0
        func waitThenPaste() {
            if !frontIsMe() || tries >= 20 { paste(); return }
            tries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { waitThenPaste() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { waitThenPaste() }
    }

    /// The last transcript, kept in memory only (lost when MiniHex quits).
    private var lastText: String?

    @objc private func copyLast() {
        guard let t = lastText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
    }

    // MARK: Icon

    enum State { case idle, recording, working }
    private func setIcon(_ s: State) {
        let name: String
        switch s {
        case .idle: name = "mic"
        case .recording: name = "mic.fill"
        case .working: name = "ellipsis.circle"
        }
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "MiniHex")
        img?.isTemplate = s != .recording
        if s == .recording, let base = img {
            let cfg = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
            statusItem.button?.image = base.withSymbolConfiguration(cfg)
        } else {
            statusItem.button?.image = img
        }
    }

    // MARK: Menu (rebuilt each time it opens)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let trusted = AXIsProcessTrusted()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        menu.addItem(withTitle: "MiniHex — maintenez \(Settings.key.label)", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: lastInfo, action: nil, keyEquivalent: "")
        if lastText != nil { menu.addItem(item("Copier la dernière dictée", #selector(copyLast))) }
        if !trusted { menu.addItem(item("⚠︎ Autoriser dans Accessibilité…", #selector(openAccessibility))) }
        if mic == .denied || mic == .restricted { menu.addItem(item("⚠︎ Autoriser le micro…", #selector(openMicrophone))) }
        menu.addItem(.separator())

        let models = availableModels()
        menu.addItem(submenu("Modèle", models.map { (modelLabel($0), $0, $0 == Settings.model) }, #selector(pickModel(_:))))
        let langs = [("Français", "fr"), ("Anglais", "en"), ("Détection automatique", "auto")]
        menu.addItem(submenu("Langue", langs.map { ($0.0, $0.1, $0.1 == Settings.language) }, #selector(pickLanguage(_:))))
        menu.addItem(submenu("Touche", Key.allCases.map { ($0.label, $0.rawValue, $0 == Settings.key) }, #selector(pickKey(_:))))
        menu.addItem(.separator())
        let s = item("Sons", #selector(toggleSounds)); s.state = Settings.sounds ? .on : .off; menu.addItem(s)
        let c = item("Restaurer le presse-papiers", #selector(toggleClipboard)); c.state = Settings.restoreClipboard ? .on : .off; menu.addItem(c)
        let l = item("Ouvrir au démarrage", #selector(toggleLogin)); l.state = SMAppService.mainApp.status == .enabled ? .on : .off; menu.addItem(l)
        menu.addItem(item("Afficher le dossier des modèles", #selector(showModels)))
        menu.addItem(.separator())
        menu.addItem(item("Quitter MiniHex", #selector(quit), "q"))
    }

    private func item(_ title: String, _ sel: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    private func submenu(_ title: String, _ entries: [(String, String, Bool)], _ sel: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (label, value, on) in entries {
            let i = item(label, sel)
            i.representedObject = value
            i.state = on ? .on : .off
            sub.addItem(i)
        }
        parent.submenu = sub
        return parent
    }

    @objc private func pickModel(_ i: NSMenuItem) {
        guard let m = i.representedObject as? String else { return }
        Settings.model = m
        lastInfo = "Chargement de \(modelLabel(m))…"
        transcriber.queue.async {
            let ok = self.transcriber.ensureLoaded(m)
            DispatchQueue.main.async { self.lastInfo = ok ? "Prêt" : "Modèle illisible" }
        }
    }
    @objc private func pickLanguage(_ i: NSMenuItem) { if let v = i.representedObject as? String { Settings.language = v } }
    @objc private func pickKey(_ i: NSMenuItem) { if let v = i.representedObject as? String, let k = Key(rawValue: v) { Settings.key = k } }
    @objc private func toggleSounds() { Settings.sounds.toggle() }
    @objc private func toggleClipboard() { Settings.restoreClipboard.toggle() }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { lastInfo = "Démarrage : \(error.localizedDescription)" }
    }
    @objc private func showModels() { NSWorkspace.shared.open(modelsDir) }
    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func openMicrophone() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

// MARK: - Entry point (also a CLI test: MiniHex --transcribe file.wav)

let args = CommandLine.arguments
if args.count >= 3, args[1] == "--transcribe" {
    // Offline self-test: reads a 16 kHz mono 16-bit WAV and prints the transcript.
    let url = URL(fileURLWithPath: args[2])
    guard let file = try? AVAudioFile(forReading: url),
          let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
          (try? file.read(into: buf)) != nil, let ch = buf.floatChannelData else {
        FileHandle.standardError.write("cannot read \(url.path)\n".data(using: .utf8)!); exit(1)
    }
    let pcm = Array(UnsafeBufferPointer(start: ch[0], count: Int(buf.frameLength)))
    let model = args.count >= 4 ? args[3] : Settings.model
    let t = Transcriber()
    let t0 = Date()
    let text = t.transcribe(pcm, model: model, language: Settings.language) ?? "<model missing>"
    print(String(format: "[%.2fs] ", Date().timeIntervalSince(t0)) + text)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

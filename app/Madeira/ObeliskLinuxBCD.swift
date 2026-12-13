// Portions copyright 2026 the Madeira and Obelisk contributors: code taken from
// https://github.com/User-8753102/madeira-linux (0.2.181-eac, app/Madeira/ObeliskLinux.swift and
// ObeliskLinuxDisplay.swift) under GPL-3.0-or-later and modified for a fork of BCD
// (MrBouza/bcd-games) on 2026-12-12. Not the official BCD.
//
// Wine Linux (Obelisk's engine: LKD, FEX and Linux Wine), first step in BCD: the two probes
// Madeira shipped before its game route. "Test Wine Linux" runs wine --version and cmd /c ver;
// "Notepad" opens a window through the WSD display. Both use the small runtime bundled with
// the build (obelisk-guestfiles) and ObeliskCore.framework, taken from Madeira 0.2.181-eac's
// IPA by the fork's build workflow. Without them, nothing here is offered.

import Foundation
import SwiftUI
import UIKit
import Darwin
import QuartzCore

final class ObeliskLinuxSession: ObservableObject {
    enum Mode: String { case diagnostic, notepad }
    static let shared = ObeliskLinuxSession()

    /// Both the core and its guest files are in this build.
    static var bundled: Bool {
        guard let folder = Bundle.main.privateFrameworksURL else { return false }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("ObeliskCore.framework/ObeliskCore").path)
            && Bundle.main.url(forResource: "obelisk-guestfiles", withExtension: nil) != nil
    }

    @Published private(set) var status = "Not started"
    @Published private(set) var output = ""
    @Published private(set) var running = false
    /// Once a Linux session started, Wine iOS cannot run in this app process (and the reverse).
    @Published private(set) var requiresRestart = false
    @Published var showDesktop = false
    @Published var showDiagnostics = false
    @Published private(set) var mode: Mode = .diagnostic
    @Published private(set) var windowsCreated: UInt32 = 0
    @Published private(set) var presentations: UInt32 = 0
    @Published private(set) var buffersAttached: UInt32 = 0
    let desktopSize = CGSize(width: 1280, height: 720)

    private var core: Core?
    private var logURL: URL?
    private var timer: Timer?

    private typealias Done = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
    private struct Core {
        typealias Version = @convention(c) () -> UInt32
        typealias Arena = @convention(c) (UnsafeMutableRawPointer?, Int, UnsafeMutablePointer<CChar>?, Int) -> UnsafePointer<CChar>?
        typealias Run = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<UnsafePointer<CChar>?>?, Int32, Done?, UnsafeMutableRawPointer?) -> Int32
        typealias Probe = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Int32
        typealias DisplayStart = @convention(c) (UnsafePointer<CChar>?, Int32, Int32) -> Int32
        typealias Layer = @convention(c) () -> UnsafeMutableRawPointer?
        typealias Touch = @convention(c) (Int32, Double, Double) -> Void
        typealias Scroll = @convention(c) (Int32, Double, Double, Double, Double) -> Void
        typealias TypeText = @convention(c) (UInt32, Int32, UnsafePointer<CChar>?) -> Void
        typealias Key = @convention(c) (UInt32, Int32, UInt32) -> Void
        typealias Release = @convention(c) () -> Void
        typealias Stats = @convention(c) (UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?) -> Void
        let handle: UnsafeMutableRawPointer
        let arena: Arena
        let run: Run
        let probe: Probe
        let displayStart: DisplayStart
        let layer: Layer
        let touch: Touch
        let scroll: Scroll
        let typeText: TypeText
        let key: Key
        let release: Release
        let stats: Stats

        init() throws {
            guard let path = Bundle.main.privateFrameworksURL?.appendingPathComponent("ObeliskCore.framework/ObeliskCore").path,
                  let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
                let reason = dlerror().map { String(cString: $0) } ?? "not bundled"
                throw Failure.message("The Obelisk core could not be loaded: \(reason)")
            }
            func symbol<T>(_ name: String, _: T.Type) throws -> T {
                guard let p = dlsym(handle, name) else { throw Failure.message("Missing Obelisk API: \(name)") }
                return unsafeBitCast(p, to: T.self)
            }
            // The image stays loaded for the life of the app, also after the session ends.
            self.handle = handle
            let version = try symbol("md_obelisk_abi_version", Version.self)
            // Madeira 0.2.181-eac's core reports ABI 5.
            guard version() == 5 else { throw Failure.message("Unsupported Obelisk core ABI (\(version()), expected 5).") }
            arena = try symbol("md_obelisk_arena_open", Arena.self)
            run = try symbol("md_obelisk_run", Run.self)
            probe = try symbol("md_obelisk_jit_probe", Probe.self)
            displayStart = try symbol("md_obelisk_display_start", DisplayStart.self)
            layer = try symbol("md_obelisk_display_layer", Layer.self)
            touch = try symbol("md_obelisk_display_touch", Touch.self)
            scroll = try symbol("md_obelisk_display_scroll", Scroll.self)
            typeText = try symbol("md_obelisk_display_type", TypeText.self)
            key = try symbol("md_obelisk_display_key", Key.self)
            release = try symbol("md_obelisk_display_release_keys", Release.self)
            stats = try symbol("md_obelisk_display_stats", Stats.self)
        }
    }

    private enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
    }

    func start(mode: Mode = .diagnostic) {
        guard !running, !requiresRestart else { return }
        guard LibraryModel.shared.current == nil, LibraryModel.sessionsThisRun == 0,
              !StikJITHelper.poolTaken, wine_process_is_running() == 0, wineserver_is_running() == 0 else {
            status = "Close BCD fully and open it again before testing Wine Linux: Wine iOS has already run in this app process."
            return
        }
        guard jit_check_debugged() else {
            status = "Enable JIT for BCD, then run this test again."
            return
        }
        let loaded: Core
        do { loaded = try Core() } catch { status = error.localizedDescription; return }
        core = loaded
        self.mode = mode
        running = true
        output = ""
        status = "Preparing the Linux environment…"
        // Lock out every Wine iOS launch before any background work begins.
        requiresRestart = true
        LogStore.shared.log("[obelisk-linux] \(mode.rawValue) starting")
        let socketDirectory: String?
        do {
            if mode == .notepad {
                let directory = try Self.prepareSocketDirectory()
                let result = directory.withCString { loaded.displayStart($0, 1280, 720) }
                guard result == 0 else { throw Failure.message("The Linux window server failed to start (\(result)).") }
                socketDirectory = directory
                showDesktop = true
            } else { socketDirectory = nil }
        } catch {
            running = false
            status = error.localizedDescription + " Restart BCD before another session."
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let paths = try Self.prepareRootfs()
                DispatchQueue.main.async {
                    self.logURL = paths.log
                    self.status = "Preparing Linux JIT memory…"
                    self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in self.refreshOutput() }
                }
                // As in Madeira: allocate the pool, open the arena, then detach before FEX/Linux starts.
                guard let pool = StikJITHelper.allocatePool(poolSize: 256 * 1024 * 1024) else {
                    throw Failure.message(StikJITHelper.poolFailure ?? "Linux JIT pool allocation failed.")
                }
                guard StikJITHelper.poolHole == nil, StikJITHelper.poolHole2 == nil else {
                    throw Failure.message("Wine Linux needs a contiguous JIT pool. Turn off split-pool options and restart BCD.")
                }
                // Madeira/ObeliskHello: a pool at or above 64 GiB faulted on its first instruction.
                guard UInt(bitPattern: pool.rx) < 0x10_0000_0000 else {
                    throw Failure.message(String(format: "The Linux JIT pool landed at 0x%lx, above 64 GiB, where JIT code does not run. Restart BCD.", UInt(bitPattern: pool.rx)))
                }
                var details = [CChar](repeating: 0, count: 1024)
                if let error = loaded.arena(pool.rx, pool.size, &details, details.count) {
                    throw Failure.message(String(cString: error) + ": " + String(cString: details))
                }
                LogStore.shared.log(String(format: "[obelisk-linux] arena ready at 0x%lx (%d MiB); detaching", UInt(bitPattern: pool.rx), pool.size >> 20))
                StikJITHelper.detachDebugger()
                guard loaded.probe(pool.rx, pool.rw) == 42 else {
                    throw Failure.message("The Linux JIT execution probe did not return 42.")
                }
                LogStore.shared.log("[obelisk-linux] JIT execution verified (42); starting Linux")
                // Only Linux's own home is mounted: no Wine iOS prefix, game or account file.
                guard !paths.home.path.contains(":"), !paths.home.path.contains(";") else {
                    throw Failure.message("The Linux home path contains a mount separator.")
                }
                var mounts = "/home/user=\(paths.home.path)"
                if let socketDirectory { mounts += ";/run/obelisk=\(socketDirectory)" }
                setenv("FEXDARWIN_BIND", mounts, 1)
                for key in ["FEXDARWIN_ROOT_RO", "OBH_NO_ARENA", "OBH_TRACE_SIGNALS", "OBH_FEX_CONFIG"] { unsetenv(key) }
                setenv("FEXDARWIN_TRACE", mode == .diagnostic ? "1" : "0", 1)
                let command = mode == .diagnostic
                    ? "/opt/wine/bin/wine --version && /opt/wine/bin/wine cmd /c ver; rc=$?; /opt/wine/bin/wineserver -k; exit $rc"
                    : "/opt/wine/bin/wine notepad; rc=$?; /opt/wine/bin/wineserver -k; exit $rc"
                let args = ["/bin/sh", "-c", "export USER=user LOGNAME=user WSD_SOCKET=/run/obelisk/wsd.sock WINEDLLOVERRIDES='mscoree,mshtml=;winemenubuilder.exe=d'; " + command]
                let strings = args.map { strdup($0)! }
                defer { strings.forEach { free($0) } }
                var argv: [UnsafePointer<CChar>?] = strings.map { UnsafePointer($0) }
                argv.append(nil)
                DispatchQueue.main.async {
                    self.status = mode == .diagnostic ? "Running Wine Linux: version and Windows cmd…" : "Starting Notepad through Wine Linux…"
                }
                let result = paths.root.path.withCString { root in
                    paths.log.path.withCString { log in
                        argv.withUnsafeBufferPointer { buffer in
                            loaded.run(root, log, buffer.baseAddress, 0, { _, status in
                                DispatchQueue.main.async { ObeliskLinuxSession.shared.finished(status) }
                            }, nil)
                        }
                    }
                }
                guard result == 0 else { throw Failure.message("The Linux engine refused to start (\(result)).") }
            } catch {
                DispatchQueue.main.async {
                    self.running = false
                    self.timer?.invalidate(); self.timer = nil
                    self.status = error.localizedDescription + " Restart BCD before another session."
                    LogStore.shared.log("[obelisk-linux] failed: \(error.localizedDescription)", level: .error)
                    self.refreshOutput()
                    self.writeResult(exitCode: nil, verified: false)
                }
            }
        }
    }

    private func finished(_ code: Int32) {
        running = false
        timer?.invalidate(); timer = nil
        refreshOutput()
        let passed = code == 0 && (mode == .diagnostic ? commandMarkersFound() : windowsCreated > 0 && presentations > 0)
        switch mode {
        case .notepad:
            status = "Linux Notepad ended with status \(code). Restart BCD before another session."
        case .diagnostic:
            status = passed ? "Wine Linux passed: version and Windows cmd returned successfully. Restart BCD before another session."
                : "The Linux test ended with status \(code). Check the output below. Restart BCD before another session."
        }
        LogStore.shared.log("[obelisk-linux] \(mode.rawValue) exit=\(code) verified=\(passed)")
        writeResult(exitCode: code, verified: passed)
    }

    private func commandMarkersFound() -> Bool {
        guard let url = logURL, let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        var carry = Data(), version = false, windows = false
        while let chunk = try? file.read(upToCount: 32 * 1024), !chunk.isEmpty {
            carry.append(chunk)
            version = version || carry.range(of: Data("wine-".utf8)) != nil
            windows = windows || carry.range(of: Data("Microsoft Windows".utf8)) != nil
            if version && windows { return true }
            carry = Data(carry.suffix(64))
        }
        return false
    }

    private func writeResult(exitCode: Int32?, verified: Bool) {
        var result: [String: Any] = ["backend": "wine-linux", "app": "bcd-fork", "mode": mode.rawValue, "verified": verified,
                                     "wsd_windows_created": windowsCreated, "wsd_presentations": presentations,
                                     "wsd_buffers_attached": buffersAttached, "status": status]
        result["state"] = running ? "running" : (exitCode == nil ? "failed" : "finished")
        if let exitCode { result["exit_code"] = Int(exitCode) }
        if let logURL { result["log_file"] = logURL.lastPathComponent }
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: LibraryModel.documents.appendingPathComponent("obelisk-linux-result.json"), options: .atomic)
        }
    }

    func refreshOutput() {
        if mode == .notepad, let core {
            var windows: UInt32 = 0, presents: UInt32 = 0, buffers: UInt32 = 0
            core.stats(&windows, &presents, &buffers)
            if windows != windowsCreated || presents != presentations || buffers != buffersAttached {
                if running && presentations == 0 && presents > 0 {
                    status = "Wine Linux is showing windows. Close Notepad to finish."
                }
                windowsCreated = windows; presentations = presents; buffersAttached = buffers
            }
        }
        guard let url = logURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
        output = String(decoding: data.suffix(64 * 1024), as: UTF8.self).components(separatedBy: .newlines)
            .filter { !$0.uppercased().contains("AUTH_" + "PASSWORD") }.joined(separator: "\n")
    }

    func desktopLayer() -> CAMetalLayer? {
        guard let pointer = core?.layer() else { return nil }
        return Unmanaged<CAMetalLayer>.fromOpaque(pointer).takeUnretainedValue()
    }
    func touch(_ phase: Int32, _ point: CGPoint) { core?.touch(phase, Double(point.x), Double(point.y)) }
    func scroll(_ phase: Int32, _ point: CGPoint, _ delta: CGPoint) { core?.scroll(phase, Double(point.x), Double(point.y), Double(delta.x), Double(delta.y)) }
    func typeText(code: UInt32, shift: Bool = false, text: String? = nil) {
        if let text { text.withCString { core?.typeText(code, shift ? 1 : 0, $0) } }
        else { core?.typeText(code, shift ? 1 : 0, nil) }
    }
    func key(code: UInt32, down: Bool, modifiers: UInt32) { core?.key(code, down ? 1 : 0, modifiers) }
    func releaseKeys() { core?.release() }

    private static func prepareSocketDirectory() throws -> String {
        var path = NSTemporaryDirectory()
        if path.hasPrefix("/private/var/") { path.removeFirst(8) }
        let directory = URL(fileURLWithPath: path).appendingPathComponent("ol", isDirectory: true)
        guard (directory.path + "/wsd.sock").utf8.count < 104 else { throw Failure.message("The Linux window socket path is too long.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return directory.path
    }

    /// Builds the small Linux root from the bundled guest files once per runtime id
    /// (Application Support/ObeliskLinux/rootfs). The Linux home next to it is kept.
    private static func prepareRootfs() throws -> (root: URL, home: URL, log: URL) {
        let fm = FileManager.default
        guard let source = Bundle.main.url(forResource: "obelisk-guestfiles", withExtension: nil),
              let version = try? String(contentsOf: source.appendingPathComponent("runtime-id.txt"), encoding: .utf8) else {
            throw Failure.message("The Linux guest runtime is missing from this build.")
        }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ObeliskLinux", isDirectory: true)
        let root = base.appendingPathComponent("rootfs", isDirectory: true)
        let home = base.appendingPathComponent("home", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let stamp = root.appendingPathComponent(".runtime-id")
        if (try? String(contentsOf: stamp, encoding: .utf8)) != version {
            if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
            for folder in ["usr/bin", "usr/lib/x86_64-linux-gnu", "usr/lib64", "tmp", "etc", "proc", "dev", "home/user", "opt"] {
                try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            for (path, target) in ["bin": "usr/bin", "lib": "usr/lib", "lib64": "usr/lib64",
                                    "usr/bin/sh": "dash", "usr/lib64/ld-linux-x86-64.so.2": "../lib/x86_64-linux-gnu/ld-linux-x86-64.so.2"] {
                try fm.createSymbolicLink(atPath: root.appendingPathComponent(path).path, withDestinationPath: target)
            }
            let binaries = ["dash", "true", "uname", "cat"]
            let libraries = ["libc.so.6", "ld-linux-x86-64.so.2", "libm.so.6", "libgcc_s.so.1", "libfreetype.so.6", "libz.so.1",
                             "libbz2.so.1.0", "libpng16.so.16", "libbrotlidec.so.1", "libbrotlicommon.so.1"]
            for name in binaries + libraries {
                let target = root.appendingPathComponent((binaries.contains(name) ? "usr/bin/" : "usr/lib/x86_64-linux-gnu/") + name)
                try fm.copyItem(at: source.appendingPathComponent(name), to: target)
            }
            try fm.copyItem(at: source.appendingPathComponent("wine"), to: root.appendingPathComponent("opt/wine"))
            try "root:x:0:0:root:/root:/bin/sh\nuser:x:1000:1000:user:/home/user:/bin/sh\n"
                .write(to: root.appendingPathComponent("etc/passwd"), atomically: true, encoding: .utf8)
            // iOS strips executable bits from bundled files that are not Mach-O.
            if let items = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
                for case let url as URL in items where (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true {
                    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            }
            try version.write(to: stamp, atomically: true, encoding: .utf8)
        }
        try fm.createDirectory(at: root.appendingPathComponent("run/obelisk"), withIntermediateDirectories: true)
        let logs = LibraryModel.documents.appendingPathComponent("logs", isDirectory: true)
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        return (root, home, logs.appendingPathComponent("obelisk-linux-\(UUID().uuidString).log"))
    }

    /// Opens the diagnostics page over whatever is on screen (Settings › Graphics › Experimental).
    static func presentDiagnostics() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene),
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene.windows.first?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let host = UIHostingController(rootView: NavigationStack { ObeliskLinuxDiagnosticsView() })
        host.modalPresentationStyle = .pageSheet
        top.present(host, animated: true)
    }
}

/// The two probes, as in Madeira's Settings › Runtimes › Wine Linux › Diagnostics.
struct ObeliskLinuxDiagnosticsView: View {
    @ObservedObject private var session = ObeliskLinuxSession.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            Section {
                Button("Test Wine Linux") { session.start() }
                    .disabled(session.running || session.requiresRestart)
                Button("Notepad · Wine Linux") { session.start(mode: .notepad) }
                    .disabled(session.running || session.requiresRestart)
                if session.mode == .notepad && session.requiresRestart {
                    Button("Show Linux desktop") { session.showDesktop = true }
                }
                if session.running { ProgressView() }
                Text(session.status).font(.footnote)
                if !session.output.isEmpty {
                    NavigationLink("Linux test output") {
                        ScrollView {
                            Text(session.output).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding()
                        }.navigationTitle("Wine Linux output")
                    }
                }
            } footer: {
                Text("Obelisk's Linux engine (LKD, FEX and Linux Wine), in a separate Linux environment. Each test uses the small runtime bundled with this build. JIT must be on. BCD has to be closed and opened again after a test, before any game. The log is in Documents/logs, the result in Documents/obelisk-linux-result.json.")
            }
        }
        .navigationTitle("Wine Linux (experimental)")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .fullScreenCover(isPresented: $session.showDesktop) { ObeliskLinuxDesktopView() }
    }
}

/// The WSD surface for Notepad, aspect-fit with BCD's GameSurfaceLayout.
struct ObeliskLinuxDesktopView: View {
    @ObservedObject private var session = ObeliskLinuxSession.shared
    @State private var keyboardVisible = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Wine Linux · Notepad").font(.headline)
                Spacer()
                Button(keyboardVisible ? "Hide keyboard" : "Keyboard") { keyboardVisible.toggle() }
                Button("Back") { session.showDesktop = false }
            }.padding(.horizontal).padding(.vertical, 10)
            ObeliskDesktopSurface(keyboardVisible: keyboardVisible)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.status)
                Text("WSD: \(session.windowsCreated) windows created · \(session.presentations) presentations · \(session.buffersAttached) buffers attached")
                    .monospacedDigit()
            }.font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .onDisappear { session.releaseKeys() }
    }
}

private struct ObeliskDesktopSurface: UIViewRepresentable {
    let keyboardVisible: Bool
    func makeUIView(context: Context) -> ObeliskDesktopUIView { ObeliskDesktopUIView(frame: .zero) }
    func updateUIView(_ view: ObeliskDesktopUIView, context: Context) {
        view.setNeedsLayout()
        if keyboardVisible && !view.isFirstResponder { view.becomeFirstResponder() }
        if !keyboardVisible && view.isFirstResponder { view.resignFirstResponder() }
    }
    static func dismantleUIView(_ view: ObeliskDesktopUIView, coordinator: ()) { view.releaseAllInput() }
}

private final class ObeliskDesktopUIView: UIView, UIKeyInput {
    private let session = ObeliskLinuxSession.shared
    private var guest: CGSize { session.desktopSize }
    private var activeTouch: UITouch?
    private var lastPoint = CGPoint.zero
    private var scrolling = false
    private var heldKeys = Set<Int>()
    private weak var desktopLayer: CAMetalLayer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2
        scroll.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(releaseAllInput), name: UIApplication.willResignActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let desktop = session.desktopLayer() else { return }
        desktopLayer = desktop
        if desktop.superlayer !== layer { layer.addSublayer(desktop) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        desktop.frame = desktopRect
        desktop.contentsScale = window?.screen.scale ?? 2
        CATransaction.commit()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The WSD layer is shared: detach it only if it is still ours.
        if window == nil {
            releaseAllInput()
            if let desktop = desktopLayer, desktop.superlayer === layer { desktop.removeFromSuperlayer() }
        } else {
            setNeedsLayout()
        }
    }
    private var desktopRect: CGRect { GameSurfaceLayout.rect(guest: guest, bounds: bounds, mode: .fit) }
    private func map(_ point: CGPoint) -> CGPoint { GameSurfaceLayout.map(point: point, guest: guest, bounds: bounds, mode: .fit) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard event?.allTouches?.count == 1, activeTouch == nil, let touch = touches.first,
              desktopRect.contains(touch.location(in: self)) else {
            releasePointer(); return
        }
        activeTouch = touch
        lastPoint = map(touch.location(in: self))
        session.touch(0, lastPoint)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        lastPoint = map(touch.location(in: self))
        session.touch(1, lastPoint)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        lastPoint = map(touch.location(in: self))
        releasePointer()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { releasePointer() }
    private func releasePointer() {
        if activeTouch != nil { session.touch(2, lastPoint) }
        activeTouch = nil
    }
    @objc func releaseAllInput() {
        releasePointer()
        if scrolling { session.scroll(2, .zero, .zero) }
        scrolling = false
        heldKeys.removeAll()
        session.releaseKeys()
    }
    @objc private func scroll(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        let delta = gesture.translation(in: self)
        switch gesture.state {
        case .began:
            releasePointer()
            guard desktopRect.contains(point) else { return }
            scrolling = true
            session.scroll(0, map(point), delta)
        case .changed:
            if scrolling { session.scroll(1, .zero, delta) }
        case .ended, .cancelled, .failed:
            if scrolling { session.scroll(2, .zero, .zero) }
            scrolling = false
        default: break
        }
        gesture.setTranslation(.zero, in: self)
    }

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType { get { .no } set {} }
    var autocapitalizationType: UITextAutocapitalizationType { get { .none } set {} }
    var spellCheckingType: UITextSpellCheckingType { get { .no } set {} }
    var smartQuotesType: UITextSmartQuotesType { get { .no } set {} }
    var smartDashesType: UITextSmartDashesType { get { .no } set {} }
    var keyboardType: UIKeyboardType { get { .asciiCapable } set {} }
    func insertText(_ text: String) {
        for character in text {
            guard let key = ObeliskKeyMap.key(for: character) else { continue }
            session.typeText(code: key.code, shift: key.shift, text: String(character))
        }
    }
    func deleteBackward() { session.typeText(code: 0x33) }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, let code = ObeliskKeyMap.key(forHIDUsage: key.keyCode.rawValue) else { unhandled.insert(press); continue }
            if heldKeys.insert(key.keyCode.rawValue).inserted {
                session.key(code: code, down: true, modifiers: modifiers(key.modifierFlags))
            }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            guard let key = press.key, let code = ObeliskKeyMap.key(forHIDUsage: key.keyCode.rawValue) else { continue }
            if heldKeys.remove(key.keyCode.rawValue) != nil { session.key(code: code, down: false, modifiers: modifiers(key.modifierFlags)) }
        }
    }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { releaseAllInput() }
    private func modifiers(_ flags: UIKeyModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.shift) { result |= 2 }
        if flags.contains(.control) { result |= 4 }
        if flags.contains(.alternate) { result |= 8 }
        if flags.contains(.command) { result |= 16 }
        return result
    }
}

// Key mapping from Madeira 0.2.181-eac ObeliskLinuxDisplay.swift (adapted there from ObeliskHello/Madeira
// HardwareInput.swift, GPL-3.0-or-later). WSD expects Mac kVK codes.
enum ObeliskKeyMap {
    private static let letters: [UInt32] = [
        0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E,
        0x2D, 0x1F, 0x23, 0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06,
    ]
    private static let digits: [UInt32] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D]
    private static let functionKeys: [UInt32] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
    private static let modifierKeys: [UInt32] = [0x3B, 0x38, 0x3A, 0x37, 0x3E, 0x3C, 0x3D, 0x36]

    static func key(forHIDUsage usage: Int) -> UInt32? {
        switch usage {
        case 0x04...0x1D: return letters[usage - 0x04]
        case 0x1E...0x27: return digits[usage - 0x1E]
        case 0x28: return 0x24
        case 0x29: return 0x35
        case 0x2A: return 0x33
        case 0x2B: return 0x30
        case 0x2C: return 0x31
        case 0x2D: return 0x1B
        case 0x2E: return 0x18
        case 0x2F: return 0x21
        case 0x30: return 0x1E
        case 0x31, 0x32: return 0x2A
        case 0x33: return 0x29
        case 0x34: return 0x27
        case 0x35: return 0x32
        case 0x36: return 0x2B
        case 0x37: return 0x2F
        case 0x38: return 0x2C
        case 0x39: return 0x39
        case 0x3A...0x45: return functionKeys[usage - 0x3A]
        case 0x46: return 0x69
        case 0x47: return 0x6B
        case 0x48: return 0x71
        case 0x49: return 0x72
        case 0x4A: return 0x73
        case 0x4B: return 0x74
        case 0x4C: return 0x75
        case 0x4D: return 0x77
        case 0x4E: return 0x79
        case 0x4F: return 0x7C
        case 0x50: return 0x7B
        case 0x51: return 0x7D
        case 0x52: return 0x7E
        case 0x53: return 0x47
        case 0x54: return 0x4B
        case 0x55: return 0x43
        case 0x56: return 0x4E
        case 0x57: return 0x45
        case 0x58: return 0x4C
        case 0x59...0x5F: return UInt32(0x53 + usage - 0x59)
        case 0x60...0x61: return UInt32(0x5B + usage - 0x60)
        case 0x62: return 0x52
        case 0x63: return 0x41
        case 0x64: return 0x0A
        case 0x67: return 0x51
        case 0x68: return 0x69
        case 0x69: return 0x6B
        case 0x6A: return 0x71
        case 0x6B: return 0x6A
        case 0x6C: return 0x40
        case 0x6D: return 0x4F
        case 0x6E: return 0x50
        case 0x6F: return 0x5A
        case 0xE0...0xE7: return modifierKeys[usage - 0xE0]
        default: return nil
        }
    }

    static func key(for ch: Character) -> (code: UInt32, shift: Bool)? {
        if ch == "\r\n" { return (0x24, false) }
        guard let a = ch.asciiValue else { return nil }
        switch a {
        case 10, 13: return (0x24, false)
        case 9: return (0x30, false)
        case 32: return (0x31, false)
        case 65...90: return (letters[Int(a - 65)], true)
        case 97...122: return (letters[Int(a - 97)], false)
        case 48...57: return (digits[Int((a - 48 + 9) % 10)], false)
        default: break
        }
        let plain = "-=[]\\;',./`"
        let shifted = "_+{}|:\"<>?~"
        let keys: [UInt32] = [0x1B, 0x18, 0x21, 0x1E, 0x2A, 0x29, 0x27, 0x2B, 0x2F, 0x2C, 0x32]
        if let i = Array(plain).firstIndex(of: ch) { return (keys[i], false) }
        if let i = Array(shifted).firstIndex(of: ch) { return (keys[i], true) }
        if let i = Array("!@#$%^&*()").firstIndex(of: ch) { return (digits[i], true) }
        return nil
    }
}

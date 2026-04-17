import AVFoundation
import AppKit
import Darwin
import Foundation
import QuartzCore

@MainActor private var standardError = StandardErrorStream()

@main
struct fullplay {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments

        guard arguments.count == 2 else {
            print("usage: fullplay /path/to/video", to: &standardError)
            exit(EX_USAGE)
        }

        let videoURL = URL(fileURLWithPath: arguments[1]).standardizedFileURL
        var isDirectory: ObjCBool = false

        guard FileManager.default.fileExists(atPath: videoURL.path, isDirectory: &isDirectory)
        else {
            print("error: file not found: \(videoURL.path)", to: &standardError)
            exit(EX_NOINPUT)
        }

        guard !isDirectory.boolValue else {
            print("error: path is a directory, not a file: \(videoURL.path)", to: &standardError)
            exit(EX_NOINPUT)
        }

        let application = NSApplication.shared
        let delegate = PlayerAppDelegate(videoURL: videoURL)
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        application.run()
    }
}

@MainActor
private final class PlayerAppDelegate: NSObject, NSApplicationDelegate {
    private let videoURL: URL
    private var window: NSWindow?
    private var player: AVPlayer?
    private var playerLayer: AVPlayerLayer?
    private var statusObservation: NSKeyValueObservation?

    init(videoURL: URL) {
        self.videoURL = videoURL
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            failAndTerminate(message: "error: no screen available", code: EX_UNAVAILABLE)
            return
        }

        let asset = AVURLAsset(url: videoURL)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        let window = PlayerWindow(contentRect: screen.frame)
        let contentView = PlayerContentView(frame: screen.frame)
        let playerLayer = AVPlayerLayer(player: player)

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                if item.status == .failed {
                    let message = item.error?.localizedDescription ?? "failed to load video"
                    self?.failAndTerminate(message: "error: \(message)", code: EX_DATAERR)
                }
            }
        }

        player.actionAtItemEnd = .pause
        playerLayer.videoGravity = .resizeAspect
        playerLayer.frame = contentView.bounds
        contentView.layer?.addSublayer(playerLayer)

        window.contentView = contentView
        window.orderFrontRegardless()

        self.window = window
        self.player = player
        self.playerLayer = playerLayer

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePlaybackEnded(_:)),
            name: .AVPlayerItemDidPlayToEndTime,
            object: item
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePlaybackFailure(_:)),
            name: .AVPlayerItemFailedToPlayToEndTime,
            object: item
        )

        player.play()
    }

    func applicationWillTerminate(_ notification: Notification) {
        player?.pause()
        statusObservation?.invalidate()
    }

    @objc
    private func handlePlaybackEnded(_ notification: Notification) {
        terminate()
    }

    @objc
    private func handlePlaybackFailure(_ notification: Notification) {
        let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
        let message = error?.localizedDescription ?? "failed to play video"
        failAndTerminate(message: "error: \(message)", code: EX_DATAERR)
    }

    private func terminate() {
        NSApplication.shared.terminate(nil)
    }

    private func failAndTerminate(message: String, code: Int32) {
        print(message, to: &standardError)
        NSApplication.shared.reply(toApplicationShouldTerminate: true)
        exit(code)
    }
}

private final class PlayerWindow: NSWindow {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        ignoresMouseEvents = true
    }
}

private final class PlayerContentView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layer?.sublayers?.forEach { $0.frame = bounds }
    }
}

private struct StandardErrorStream: TextOutputStream {
    func write(_ string: String) {
        if let data = string.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }
}

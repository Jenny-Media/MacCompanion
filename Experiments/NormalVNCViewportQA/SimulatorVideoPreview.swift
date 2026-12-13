#if os(iOS) && targetEnvironment(simulator) && MACCOMPANION_PROTECTED_TRANSPORT_QA
import CoreImage
import UIKit
@testable import Mac_Companion

/// An opt-in observer in the hosted XCTest bundle. Never calls a presentation
/// handler, reveals the real surface, approves input or alters a deadline.
@MainActor final class SimulatorVideoPreview: UIView {
    private let picture = UIImageView()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private weak var observed: HighPerformanceVideo?
    private var current: (() -> Bool)?
    private var pending: CIImage?
    private var work: Task<Void, Never>?
    private var timer: Timer?
    private(set) var decoded = 0
    private(set) var painted = 0
    private(set) var stopped = false
    var image: UIImage? { picture.image }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        accessibilityViewIsModal = true
        let notice = UILabel()
        notice.text = "Simulator preview · Read only"
        notice.font = .preferredFont(forTextStyle: .subheadline)
        notice.adjustsFontForContentSizeCategory = true
        notice.numberOfLines = 0
        notice.textColor = .white
        notice.textAlignment = .center
        picture.contentMode = .scaleAspectFit
        picture.accessibilityIdentifier = "qa.protected.preview"
        for view in [notice, picture] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let guide = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            notice.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6),
            notice.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12),
            notice.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
            picture.topAnchor.constraint(equalTo: notice.bottomAnchor, constant: 8),
            picture.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            picture.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
        for event in [UIApplication.willResignActiveNotification, UIScene.willDeactivateNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(deactivate(_:)), name: event, object: nil)
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Install after SSH selection, before the first complete update. A preview
    /// belongs to exactly one attempt and one immutable surface generation.
    func observe(_ startup: HighPerformanceStartup, in viewer: CompanionVNCViewer) {
        let video = startup.video
        precondition(video.observeComplete == nil && video.observeRetirement == nil && observed == nil && !stopped)
        observed = video
        video.observeRetirement = { [weak self] in self?.stop() }
        video.observeComplete = { [weak self, weak startup, weak viewer] update, binding in
            guard let self, !self.stopped, let startup, let viewer,
                  let surface = startup.video.surface, let window = viewer.viewIfLoaded?.window,
                  let session = viewer.session as? any CompanionDesktopVideoSession else { return }
            if self.current == nil {
                self.current = { [weak startup, weak session, weak viewer, weak surface, weak window] in
                    guard let startup, let session, let viewer, let surface, let window,
                          viewer.viewIfLoaded?.window === window, window.isKeyWindow, !window.isHidden,
                          startup.awaitingPresentation, startup.video.surface === surface,
                          !startup.video.frameReady, viewer.canRender(surface, for: session) else { return false }
                    return startup.acceptsVideo(binding.source)
                }
            }
            guard self.current?() == true else { self.stop(); return }
            let bands = update.buffers.map { binding.band(buffer: $0.buffer, origin: $0.origin, update: update.number) }
            guard let frame = surface.compose(bands) else { return }
            self.decoded += 1
            self.pending = frame
            if self.timer == nil {
                self.frame = window.bounds
                window.addSubview(self)
                let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] timer in
                    guard let self else { timer.invalidate(); return }
                    MainActor.assumeIsolated { self.drawLatest() }
                }
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
                self.drawLatest()
            }
        }
    }

    /// One background render and one replaceable pending picture. Core Image
    /// holds immutable decoder buffers until the render has finished.
    private func drawLatest() {
        guard !stopped, window != nil, current?() == true else { stop(); return }
        guard work == nil, let frame = pending else { return }
        pending = nil
        let context = context
        work = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                autoreleasepool { context.createCGImage(frame, from: frame.extent) }
            }.value
            guard let self, !Task.isCancelled, !self.stopped else { return }
            self.work = nil
            guard self.window != nil, self.current?() == true else { self.stop(); return }
            guard let image else { return }
            self.picture.image = UIImage(cgImage: image)
            self.painted += 1
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
    }

    @objc private func deactivate(_ notification: Notification) {
        if let scene = notification.object as? UIScene, scene !== window?.windowScene { return }
        stop()
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        observed?.observeComplete = nil
        observed?.observeRetirement = nil
        observed = nil
        timer?.invalidate()
        timer = nil
        work?.cancel()
        work = nil
        pending = nil
        picture.image = nil
        current = nil
        removeFromSuperview()
        NotificationCenter.default.removeObserver(self)
    }
}
#endif

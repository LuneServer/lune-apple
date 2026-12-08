import AVKit
import AetherEngine
import Combine
import SwiftUI

/// Picture in Picture for the Aether player, on whichever route the engine picked:
/// - native AVPlayer route: an `AVPictureInPictureController` on `engine.nativePlayerLayer`;
/// - software route (Dolby Vision FEL, exotic codecs): `engine.softwarePiPSource`'s sample-buffer
///   controller, rebuilt on every source change (the content source holds its delegate weakly).
/// The engine must know PiP is up (`pictureInPictureActive`: true in will-start, false in
/// did-stop and on a failed start) for its keepalive policy and in-place item handover.
@MainActor
@Observable
final class PlayerPictureInPicture: NSObject {
    private(set) var isPossible = false
    private(set) var isActive = false

    @ObservationIgnored private weak var engine: AetherEngine?
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    @ObservationIgnored private var sourceSubscription: AnyCancellable?
    @ObservationIgnored private weak var attachedLayer: AVPlayerLayer?
    @ObservationIgnored private var attachedSoftwareSource: ObjectIdentifier?

    /// Called when the user taps "restore" in the PiP window.
    @ObservationIgnored var onRestore: (() -> Void)?

    func attach(to engine: AetherEngine) {
        self.engine = engine
        sourceSubscription = engine.$softwarePiPSource
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        refresh()
    }

    /// Re-reads the engine's route after a load. `nativePlayerLayer` is not published, so the
    /// player calls this once `load()` returns.
    func refresh() {
        guard let engine, AVPictureInPictureController.isPictureInPictureSupported() else {
            setController(nil)
            return
        }
        if let layer = engine.nativePlayerLayer {
            guard layer !== attachedLayer || controller == nil else { return }
            attachedLayer = layer
            attachedSoftwareSource = nil
            setController(AVPictureInPictureController(playerLayer: layer))
        } else if let source = engine.softwarePiPSource {
            let id = ObjectIdentifier(source)
            guard id != attachedSoftwareSource || controller == nil else { return }
            attachedSoftwareSource = id
            attachedLayer = nil
            setController(source.makePictureInPictureController())
        } else {
            attachedLayer = nil
            attachedSoftwareSource = nil
            setController(nil)
        }
    }

    private func setController(_ newController: AVPictureInPictureController?) {
        // Keep a running PiP window; its controller is replaced once it closes.
        if isActive, newController != nil, controller != nil { return }
        possibleObservation = nil
        controller?.delegate = nil
        controller = newController
        guard let newController else {
            isPossible = false
            return
        }
        newController.delegate = self
        // Swiping home while playing continues in PiP, like the TV app.
        newController.canStartPictureInPictureAutomaticallyFromInline = true
        possibleObservation = newController.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            let possible = controller.isPictureInPicturePossible
            Task { @MainActor in self?.isPossible = possible }
        }
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    func stop() {
        controller?.stopPictureInPicture()
    }

    func detach() {
        sourceSubscription = nil
        possibleObservation = nil
        controller?.delegate = nil
        controller = nil
        attachedLayer = nil
        attachedSoftwareSource = nil
        isPossible = false
        if isActive {
            isActive = false
            engine?.pictureInPictureActive = false
        }
        engine = nil
    }
}

extension PlayerPictureInPicture: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = true
            engine?.pictureInPictureActive = true
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = false
            engine?.pictureInPictureActive = false
            // A source that changed while the window was up gets its controller now.
            refresh()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        MainActor.assumeIsolated {
            isActive = false
            engine?.pictureInPictureActive = false
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated {
            onRestore?()
        }
        completionHandler(true)
    }
}

/// The system AirPlay / audio route button.
struct AirPlayRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = .white
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

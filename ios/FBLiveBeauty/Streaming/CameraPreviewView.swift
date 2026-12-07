import AVFoundation
import HaishinKit
import SwiftUI
import UIKit

/// SwiftUI preview toàn màn hình bọc `MTHKView` của HaishinKit 1.9.1, hỗ trợ chạm để lấy nét.
public struct CameraPreviewView: UIViewRepresentable {
    public let rtmpStream: RTMPStream
    public var onTapFocus: ((CGPoint) -> Void)?

    public init(
        rtmpStream: RTMPStream,
        onTapFocus: ((CGPoint) -> Void)? = nil
    ) {
        self.rtmpStream = rtmpStream
        self.onTapFocus = onTapFocus
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIView(context: Context) -> MTHKView {
        let hkView = MTHKView(frame: .zero)
        hkView.videoGravity = .resizeAspectFill
        hkView.backgroundColor = .black
        hkView.attachStream(rtmpStream)

        let tapGesture = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        hkView.addGestureRecognizer(tapGesture)
        return hkView
    }

    public func updateUIView(_ uiView: MTHKView, context: Context) {
        context.coordinator.parent = self
        if uiView.videoGravity != .resizeAspectFill {
            uiView.videoGravity = .resizeAspectFill
        }
    }

    public static func dismantleUIView(_ uiView: MTHKView, coordinator: Coordinator) {
        uiView.attachStream(nil)
    }

    public final class Coordinator: NSObject {
        public var parent: CameraPreviewView

        public init(parent: CameraPreviewView) {
            self.parent = parent
        }

        @objc
        public func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended,
                  let view = gesture.view,
                  view.bounds.width > 0,
                  view.bounds.height > 0 else {
                return
            }
            let location = gesture.location(in: view)
            let normalizedPoint = CGPoint(
                x: max(0, min(1, location.x / view.bounds.width)),
                y: max(0, min(1, location.y / view.bounds.height))
            )
            parent.onTapFocus?(normalizedPoint)
        }
    }
}

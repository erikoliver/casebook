// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
@preconcurrency import AVFoundation
import SwiftUI

// Keep preview and shutter in the same scene as the open book. A fold can
// change the available space without changing the orientation of the sensor.
struct PageCamera: View {
  let done: (Data?) -> Void
  @StateObject private var camera = PageCapture()

  var body: some View {
    GeometryReader { bounds in
      let sideways = bounds.size.width > bounds.size.height
      let layout = sideways ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
      let controls = sideways ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
      layout {
        ZStack {
          CameraPreview(camera: camera)
          if let photo = camera.photo, let image = UIImage(data: photo) {
            Color.black
            Image(uiImage: image).resizable().scaledToFit()
          } else if let problem = camera.problem {
            Text(problem).multilineTextAlignment(.center).padding()
          } else if !camera.ready {
            ProgressView().tint(.white)
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        controls {
          Button("Cancel") { done(nil) }.frame(maxWidth: .infinity, maxHeight: .infinity)
          if let photo = camera.photo {
            Button("Retake") { camera.photo = nil }
            Button("Use Photo") { done(photo) }.bold().frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            Button { camera.takePhoto() } label: {
              Circle().fill(.white).padding(5).overlay(Circle().stroke(.white, lineWidth: 3))
                .frame(width: 66, height: 66).opacity(camera.busy ? 0.4 : 1)
            }.accessibilityLabel("Take photo").disabled(!camera.ready || camera.busy)
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
        .frame(width: sideways ? 102 : nil, height: sideways ? nil : 88)
      }
    }
    .foregroundStyle(.white).tint(.white).background(Color.black.ignoresSafeArea())
    .task { await camera.start() }
    .onDisappear { camera.stop() }
  }
}

private final class PreviewView: UIView {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
  var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
  var adjusted: (() -> Void)?
  override func layoutSubviews() {
    super.layoutSubviews()
    adjusted?()
  }
}

private struct CameraPreview: UIViewRepresentable {
  let camera: PageCapture
  func makeUIView(context: Context) -> PreviewView {
    let view = PreviewView()
    view.preview.videoGravity = .resizeAspect
    camera.preview = view.preview
    view.adjusted = { [weak camera] in camera?.rotate() }
    return view
  }
  func updateUIView(_ view: PreviewView, context: Context) {}
}

@MainActor private final class PageCapture: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
  @Published var ready = false
  @Published var busy = false
  @Published var problem: String?
  @Published var photo: Data?
  weak var preview: AVCaptureVideoPreviewLayer?
  private let session = AVCaptureSession()
  private let output = AVCapturePhotoOutput()
  private let queue = DispatchQueue(label: "Casebook.PageCamera")
  private var rotation: AVCaptureDevice.RotationCoordinator?
  private var observation: NSKeyValueObservation?

  func start() async {
    guard await AVCaptureDevice.requestAccess(for: .video) else {
      problem = "Allow camera access for Casebook in Settings to photograph a page."
      return
    }
    guard !Task.isCancelled else { return }
    guard let preview, let device = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
    else { problem = "The camera is unavailable."; return }
    session.sessionPreset = .photo
    session.addInput(input)
    guard session.canAddOutput(output) else { problem = "Couldn’t start photo capture."; return }
    session.addOutput(output)
    preview.session = session
    let angles = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
    rotation = angles
    observation = angles.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) {
      [weak self] _, _ in Task { @MainActor in self?.rotate() }
    }
    queue.async { [session, weak self] in
      session.startRunning()
      let running = session.isRunning
      Task { @MainActor in
        self?.ready = running
        if !running { self?.problem = "Couldn’t start the camera. Close it and try again." }
      }
    }
  }

  func rotate() {
    guard let angle = rotation?.videoRotationAngleForHorizonLevelPreview,
      let connection = preview?.connection, connection.isVideoRotationAngleSupported(angle),
      angle != connection.videoRotationAngle else { return }
    connection.videoRotationAngle = angle
  }

  func stop() {
    observation = nil
    queue.async { [session] in session.stopRunning() }
  }

  func takePhoto() {
    guard ready, !busy, let connection = output.connection(with: .video),
      let angle = rotation?.videoRotationAngleForHorizonLevelCapture else { return }
    if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    busy = true
    problem = nil
    output.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]),
                        delegate: self)
  }

  nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                               error: Error?) {
    let data = error == nil ? photo.fileDataRepresentation() : nil
    Task { @MainActor in
      self.busy = false
      self.photo = data
      if data == nil { self.problem = "Couldn’t take the photo. Try again." }
    }
  }
}
#endif

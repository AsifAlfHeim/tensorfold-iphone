import AVFoundation
import AVKit
import AlenaCore
import SwiftUI
import UIKit

struct AlenaArtifactCard: View {
  let block: AlenaArtifactBlock
  let remoteAllowed: Bool
  @State private var image: UIImage?
  @State private var video: AVPlayer?
  @State private var audio: AVAudioPlayer?
  @State private var playing = false
  @State private var expanded = false
  @State private var duration = ""
  @State private var failed = false

  private var source: URL? {
    let raw =
      block.kind == .image && block.progress < 1
      ? block.previewUrl ?? block.sourceNodeUrl
      : block.hlsUrl ?? block.sourceNodeUrl ?? block.previewUrl
    guard let raw, let url = URL(string: raw) else { return nil }
    if url.isFileURL {
      return url.standardizedFileURL.path.hasPrefix(Bundle.main.bundlePath + "/") ? url : nil
    }
    return remoteAllowed && ["https", "http"].contains(url.scheme) ? url : nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text(block.sourceNodeId ?? "Media").badge()
        Spacer()
        Text(duration).monospacedDigit()
      }
      if source == nil || failed {
        Label("Media unavailable", systemImage: "exclamationmark.circle")
      } else if block.kind == .image, let image {
        Button {
          expanded = true
        } label: {
          Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 240)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topTrailing) {
              Image(systemName: "arrow.up.left.and.arrow.down.right").badge(.white).padding(6)
            }
        }.buttonStyle(.plain).accessibilityLabel("Expand image")
          .sheet(isPresented: $expanded) {
            ZStack(alignment: .topTrailing) {
              Color.black.ignoresSafeArea()
              Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: .infinity)
              Button("Done") { expanded = false }.badge().padding()
            }
          }
      } else if block.kind == .video, let video {
        VideoPlayer(player: video).aspectRatio(16.0 / 9.0, contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: 12))
      } else if block.kind == .audio, let audio {
        waveform(audio)
        Text("Voice · " + (block.text ?? "alena_warm"))
      } else {
        ProgressView()
      }
    }.font(.caption).copper()
      .overlay(alignment: .bottom) {
        if block.progress < 1 { ProgressView(value: block.progress).padding(8) }
      }
      .groupID("artifact." + block.kind.rawValue)
      .task(id: source) { await load(source) }
      .onDisappear { stop() }
  }

  private func waveform(_ player: AVAudioPlayer) -> some View {
    HStack {
      Button {
        if playing {
          player.pause()
          playing = false
        } else {
          playing = player.play()
        }
      } label: {
        Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill").font(.title)
      }.accessibilityLabel(playing ? "Pause audio" : "Play audio")
      TimelineView(.animation(minimumInterval: 0.1, paused: !playing)) { _ in
        let fraction = player.currentTime / max(0.01, player.duration)
        HStack(spacing: 2) {
          ForEach(0..<32, id: \.self) { i in
            Capsule().fill(AlenaTheme.orange.opacity(Double(i) / 32 < fraction ? 1 : 0.45))
              .frame(height: CGFloat(7 + (i * 17 + i * i) % 26))
          }
        }.accessibilityHidden(true)
      }
    }.task(id: playing) {
      while playing && !Task.isCancelled {
        if !player.isPlaying {
          playing = false
          player.currentTime = 0
          break
        }
        try? await Task.sleep(for: .milliseconds(150))
      }
    }
  }

  private func stop() {
    video?.pause()
    audio?.pause()
    playing = false
  }

  private func load(_ url: URL?) async {
    stop()
    video = nil
    audio = nil
    image = nil
    duration = ""
    failed = false
    guard let url else { return }
    do {
      if block.kind == .video {
        let player = AVPlayer(url: url)
        video = player
        if let time = try? await player.currentItem?.asset.load(.duration),
          !Task.isCancelled, time.seconds.isFinite
        {
          duration = String(format: "%.1f s", time.seconds)
        }
      } else {
        let bytes: Data
        if url.isFileURL {
          bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        } else {
          bytes = try await URLSession.shared.data(from: url).0
        }
        try Task.checkCancellation()
        if block.kind == .image {
          image = UIImage(data: bytes)
          failed = image == nil
        } else {
          let player = try AVAudioPlayer(data: bytes)
          audio = player
          duration = String(format: "%.1f s", player.duration)
        }
      }
    } catch {
      if !Task.isCancelled { failed = true }
    }
  }
}

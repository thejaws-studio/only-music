#if !APP_STORE // App Store 版不带音量键
import AppKit
import SwiftUI

/// 用键盘调音箱音量时，在屏幕右上角显示一下。系统自己的提示只认 Mac 的音量。
@MainActor
final class VolumeHUD {
    static let shared = VolumeHUD()

    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(name: String, volume: Float, isMuted: Bool) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let content = NSHostingView(rootView: VolumeHUDView(name: name, volume: volume, isMuted: isMuted))
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        if let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(
                x: area.maxX - panel.frame.width - 14,
                y: area.maxY - panel.frame.height - 10
            ))
        }
        // 直接设透明度停不掉正在进行的淡出，要用时长为 0 的动画顶掉它。
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFrontRegardless()

        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            self?.fadeOut()
        }
    }

    private func fadeOut() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panel?.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // 淡出途中又按了一下，就不收。
                guard let panel = self?.panel, panel.alphaValue == 0 else { return }
                panel.orderOut(nil)
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // 只是给人看的：不抢焦点，不挡鼠标，全屏看视频时也能显示。
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        return panel
    }
}

private struct VolumeHUDView: View {
    let name: String
    let volume: Float
    let isMuted: Bool

    private var level: Double { isMuted ? 0 : Double(volume) }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: level == 0 ? "speaker.slash.fill" : "hifispeaker.fill")
                .font(.title2)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 7) {
                Text(name).font(.callout.weight(.medium)).lineLimit(1)
                Capsule()
                    .fill(.primary.opacity(0.15))
                    .overlay(alignment: .leading) {
                        GeometryReader { area in
                            Capsule().fill(.primary).frame(width: area.size.width * level)
                        }
                    }
                    .clipShape(.capsule)
                    .frame(height: 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(width: 270)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}
#endif

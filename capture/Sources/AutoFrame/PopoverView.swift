import SwiftUI

/// The menu-bar popover: recording controls, fps/codec, permissions and recent
/// recordings. Pure SwiftUI on system colours, so it follows light/dark mode.
@MainActor
struct PopoverView: View {
    @ObservedObject var model: RecordingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            recordButton.padding(.top, 15)
            shortcutHint.padding(.top, 8)
            rule.padding(.top, 14)
            options.padding(.top, 12)
            rule.padding(.top, 14)
            permissions.padding(.top, 12)
            if !model.recent.isEmpty {
                rule.padding(.top, 14)
                recents.padding(.top, 12)
            }
            rule.padding(.top, 14)
            footer.padding(.top, 12)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(width: 348, alignment: .leading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 11) {
            AppMark()
            VStack(alignment: .leading, spacing: 1) {
                Text("AutoFrame")
                    .font(.system(size: 15.5, weight: .semibold))
                Text(model.isRecording ? "Recording this display" : "v0.3.0 · local · offline")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if model.isRecording {
                recordingBadge
            } else {
                readyBadge
            }
        }
    }

    private var readyBadge: some View {
        HStack(spacing: 5) {
            Circle().fill(Palette.green).frame(width: 6, height: 6)
            Text("Ready")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
    }

    private var recordingBadge: some View {
        HStack(spacing: 5) {
            PulsingDot()
            Text("REC")
                .font(.system(size: 10.5, weight: .bold))
                .kerning(0.6)
            Text(model.formattedElapsed)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(LinearGradient(colors: [Palette.red, Palette.redDeep], startPoint: .top, endPoint: .bottom)))
        .shadow(color: Palette.red.opacity(0.35), radius: 6, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recording, \(model.formattedElapsed) elapsed")
    }

    // MARK: - Record button

    private var recordButton: some View {
        Button {
            model.toggle()
        } label: {
            HStack(spacing: 8) {
                if model.busy {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: model.isRecording ? "stop.fill" : "record.circle")
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(model.isRecording ? "Stop Recording" : "Start Recording")
                    .font(.system(size: 14.5, weight: .semibold))
                if model.isRecording {
                    Spacer(minLength: 0)
                    Text(model.formattedElapsed)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(
                        colors: model.isRecording ? [Palette.red, Palette.redDeep] : [Palette.indigo, Palette.violet],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing))
            )
            .shadow(color: (model.isRecording ? Palette.red : Palette.indigo).opacity(0.32), radius: 10, y: 4)
            .opacity(model.busy ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(model.busy)
        .accessibilityLabel(model.isRecording ? "Stop recording" : "Start recording")
        .accessibilityHint(model.isRecording ? "Stops and saves the recording" : "Starts capturing this display")
    }

    private var shortcutHint: some View {
        HStack(spacing: 6) {
            KeyCap(text: "⌘⇧R")
            Text("start / stop from any app")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text("\(model.fps) fps · \(model.codec.shortName)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Options

    private var options: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                OptionLabel("Frame rate")
                SegmentedControl(
                    options: RecordingModel.fpsOptions.map { (value: $0, label: "\($0)") },
                    selection: $model.fps,
                    isEnabled: !model.isRecording
                )
            }
            HStack(spacing: 10) {
                OptionLabel("Codec")
                SegmentedControl(
                    options: Recorder.Codec.allCases.map { (value: $0, label: $0.shortName) },
                    selection: $model.codec,
                    isEnabled: !model.isRecording
                )
            }
            HStack(spacing: 5) {
                if model.isRecording {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Locked while recording")
                } else {
                    Text(model.codec.detail)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.leading, OptionLabel.width + 10)
        }
    }

    // MARK: - Permissions

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionLabel("Permissions")
                .padding(.bottom, 2)
            PermissionRow(
                ok: model.screenGranted,
                title: "Screen Recording",
                detail: model.screenGranted ? "Granted" : "Required — allow it, then reopen AutoFrame",
                action: model.openScreenRecordingSettings
            )
            PermissionRow(
                ok: model.axGranted,
                title: "Accessibility",
                detail: model.axGranted ? "Click + scroll telemetry on" : "Optional — adds click zooms",
                action: model.openAccessibilitySettings
            )
        }
    }

    // MARK: - Recent recordings

    private var recents: some View {
        VStack(alignment: .leading, spacing: 3) {
            SectionLabel("Recent recordings")
                .padding(.bottom, 3)
            ForEach(model.recent) { item in
                RecentRow(item: item) {
                    model.reveal(item.url)
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            FooterButton(icon: "folder", title: "Recordings Folder") {
                model.openRecordingsFolder()
            }
            Spacer(minLength: 0)
            FooterButton(icon: "power", title: "Quit") {
                model.quit()
            }
        }
    }

    private var rule: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

// MARK: - Palette

enum Palette {
    static let indigo = Color(red: 0.44, green: 0.45, blue: 0.98)
    static let violet = Color(red: 0.70, green: 0.48, blue: 0.96)
    static let red = Color(red: 0.96, green: 0.25, blue: 0.30)
    static let redDeep = Color(red: 0.80, green: 0.14, blue: 0.21)
    static let green = Color(red: 0.16, green: 0.72, blue: 0.45)
    static let amber = Color(red: 0.95, green: 0.60, blue: 0.14)
}

// MARK: - Components

/// 36 pt app mark: indigo→violet tile with a viewfinder and centre dot,
/// echoing the website favicon.
struct AppMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Palette.indigo, Palette.violet],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "viewfinder")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
            Circle()
                .fill(.white)
                .frame(width: 5.5, height: 5.5)
        }
        .frame(width: 36, height: 36)
        .shadow(color: Palette.indigo.opacity(0.35), radius: 8, y: 3)
        .accessibilityHidden(true)
    }
}

struct PulsingDot: View {
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(.white)
            .frame(width: 7, height: 7)
            .opacity(dim ? 0.35 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                    dim = true
                }
            }
    }
}

struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

struct SectionLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .kerning(0.8)
            .foregroundStyle(.secondary)
    }
}

struct OptionLabel: View {
    static let width: CGFloat = 72

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: Self.width, alignment: .leading)
    }
}

/// Capsule segmented picker drawn from primitives so it looks the same in the
/// popover and in offscreen snapshots.
struct SegmentedControl<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    var isEnabled: Bool = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.72))
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(LinearGradient(colors: [Palette.indigo, Palette.violet],
                                                         startPoint: .top, endPoint: .bottom))
                                    .shadow(color: Palette.indigo.opacity(0.35), radius: 4, y: 1.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9.5, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 9.5, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5))
        .opacity(isEnabled ? 1 : 0.5)
        .animation(.easeOut(duration: 0.14), value: selection)
    }
}

struct PermissionRow: View {
    let ok: Bool
    let title: String
    let detail: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    var body: some View {
        if ok {
            row
        } else {
            Button(action: action) {
                row
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .accessibilityLabel("\(title): \(detail). Open settings")
        }
    }

    private var accentText: Color {
        colorScheme == .dark
            ? Color(red: 0.63, green: 0.65, blue: 1.0)
            : Color(red: 0.32, green: 0.33, blue: 0.86)
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ok ? Palette.green : Palette.amber)
                .frame(width: 16)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if !ok {
                HStack(spacing: 3) {
                    Text("Open Settings")
                        .font(.system(size: 11.5, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .foregroundStyle(accentText)
                .padding(.top, 1)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(!ok && hovered ? 0.07 : 0))
        )
        .contentShape(Rectangle())
    }
}

struct RecentRow: View {
    let item: RecentRecording
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    private var accentText: Color {
        colorScheme == .dark
            ? Color(red: 0.63, green: 0.65, blue: 1.0)
            : Color(red: 0.32, green: 0.33, blue: 0.86)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: "film")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    Text(item.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovered ? accentText : Color.secondary.opacity(0.65))
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovered ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("Reveal \(item.name) in Finder")
    }
}

struct FooterButton: View {
    let icon: String
    let title: String
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(Color.primary.opacity(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(hovered ? 0.10 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// Slight press feedback for the primary button.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

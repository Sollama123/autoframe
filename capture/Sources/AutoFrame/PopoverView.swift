import SwiftUI

/// The menu-bar popover, styled after the AutoFrame website (site/styles.css):
/// near-black backdrop with soft indigo/violet/sky glows and a faint dot grid,
/// the site's logo mark, mono uppercase eyebrow labels, accent-tinted pills and
/// the indigo→violet gradient pill button — plus the site's warm paper light
/// theme when macOS is in light mode. Pure SwiftUI, no third-party packages.
@MainActor
struct PopoverView: View {
    @ObservedObject var model: RecordingModel
    @Environment(\.colorScheme) private var colorScheme

    private var theme: Theme { .of(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            recordButton.padding(.top, 15)
            shortcutHint.padding(.top, 9)
            rule.padding(.top, 14)
            options.padding(.top, 13)
            rule.padding(.top, 14)
            permissions.padding(.top, 13)
            if !model.recent.isEmpty {
                rule.padding(.top, 14)
                recents.padding(.top, 13)
            }
            rule.padding(.top, 14)
            footer.padding(.top, 12)
        }
        .padding(.horizontal, 18)
        .padding(.top, 17)
        .padding(.bottom, 14)
        .frame(width: 348, alignment: .leading)
        .background(ThemeBackground(theme: theme))
    }

    // MARK: - Header

    private var idleSubtitle: String {
        guard Bundle.main.bundleIdentifier == "com.sollama.autoframe",
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return "LOCAL · OFFLINE"
        }
        return "V\(version) · LOCAL · OFFLINE"
    }

    private var header: some View {
        HStack(spacing: 11) {
            AppMark()
            VStack(alignment: .leading, spacing: 2.5) {
                Text("AutoFrame")
                    .font(.system(size: 16.5, weight: .bold))
                    .kerning(-0.3)
                    .foregroundStyle(theme.text)
                Text(model.isRecording ? "RECORDING THIS DISPLAY" : idleSubtitle)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .kerning(0.85)
                    .foregroundStyle(model.isRecording ? theme.accent2 : theme.muted)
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
            PulsingDot(color: theme.green, size: 6)
            Text("READY")
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .kerning(0.8)
                .foregroundStyle(theme.text2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(theme.surface))
        .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ready")
    }

    private var recordingBadge: some View {
        HStack(spacing: 5) {
            PulsingDot(color: .white, size: 6)
            Text("REC")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .kerning(0.8)
            Text(model.formattedElapsed)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(LinearGradient(colors: [theme.recordStart, theme.recordEnd],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing)))
        .shadow(color: theme.recordEnd.opacity(0.45), radius: 7, y: 2)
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
                    .font(.system(size: 15, weight: .semibold))
                    .kerning(-0.1)
                if model.isRecording {
                    Spacer(minLength: 0)
                    Text(model.formattedElapsed)
                        .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.2)))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                Capsule().fill(
                    LinearGradient(
                        colors: model.isRecording ? [theme.recordStart, theme.recordEnd] : Palette.ctaColors,
                        startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                Capsule().strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.04)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            )
            .shadow(color: (model.isRecording ? theme.recordEnd : Palette.ctaColors[0]).opacity(0.5), radius: 14, y: 6)
            .opacity(model.busy ? 0.8 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(model.busy)
        .accessibilityLabel(model.isRecording ? "Stop recording" : "Start recording")
        .accessibilityHint(model.isRecording ? "Stops and saves the recording" : "Starts capturing this display")
    }

    private var shortcutHint: some View {
        HStack(spacing: 7) {
            KeyCap(text: "⌘⇧R")
            Text("start / stop from any app")
                .font(.system(size: 11))
                .foregroundStyle(theme.muted)
            Spacer(minLength: 6)
            Text("\(model.fps) fps · \(model.codec.shortName)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.text2)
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
            .foregroundStyle(theme.muted)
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
            .disabled(model.busy)
        }
    }

    private var rule: some View {
        Rectangle()
            .fill(theme.border)
            .frame(height: 1)
    }
}

// MARK: - Theme

/// Colours lifted from site/styles.css: the dark site theme by default, the
/// site's warm paper light theme in light mode.
struct Theme {
    let background: Color
    let surface: Color
    let surface2: Color
    let border: Color
    let borderStrong: Color
    let text: Color
    let text2: Color
    let muted: Color
    let accent: Color
    let accent2: Color
    let ring: Color
    let green: Color
    let amber: Color
    let recordStart: Color
    let recordEnd: Color
    let blobOpacity: (Double, Double, Double)
    let gridDot: Color

    static func of(_ scheme: ColorScheme) -> Theme { scheme == .dark ? .dark : .light }

    static let dark = Theme(
        background: Color(hex: 0x06060A),
        surface: Color.white.opacity(0.035),
        surface2: Color.white.opacity(0.06),
        border: Color.white.opacity(0.085),
        borderStrong: Color.white.opacity(0.17),
        text: Color(hex: 0xF5F5F8),
        text2: Color(hex: 0xC8CAD6),
        muted: Color(hex: 0x8D90A2),
        accent: Color(hex: 0x8F90FF),
        accent2: Color(hex: 0xF472B6),
        ring: Color(hex: 0x8F90FF).opacity(0.55),
        green: Color(hex: 0x34D399),
        amber: Color(hex: 0xFBBF24),
        recordStart: Color(hex: 0xFB7185),
        recordEnd: Color(hex: 0xE11D48),
        blobOpacity: (0.50, 0.36, 0.20),
        gridDot: Color.white.opacity(0.075)
    )

    static let light = Theme(
        background: Color(hex: 0xFAF9F6),
        surface: Color(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 35.0 / 255.0).opacity(0.035),
        surface2: Color(red: 20.0 / 255.0, green: 22.0 / 255.0, blue: 35.0 / 255.0).opacity(0.065),
        border: Color(red: 18.0 / 255.0, green: 21.0 / 255.0, blue: 35.0 / 255.0).opacity(0.10),
        borderStrong: Color(red: 18.0 / 255.0, green: 21.0 / 255.0, blue: 35.0 / 255.0).opacity(0.20),
        text: Color(hex: 0x15161D),
        text2: Color(hex: 0x3D4050),
        muted: Color(hex: 0x626678),
        accent: Color(hex: 0x5A5CF0),
        accent2: Color(hex: 0xDB2777),
        ring: Color(hex: 0x5A5CF0).opacity(0.45),
        green: Color(hex: 0x059669),
        amber: Color(hex: 0xB45309),
        recordStart: Color(hex: 0xE11D48),
        recordEnd: Color(hex: 0xBE123C),
        blobOpacity: (0.30, 0.22, 0.14),
        gridDot: Color(red: 18.0 / 255.0, green: 21.0 / 255.0, blue: 35.0 / 255.0).opacity(0.10)
    )
}

/// Fixed brand colours: identical in both themes, as on the site.
enum Palette {
    static let markStart = Color(hex: 0x6D6EF7)
    static let markEnd = Color(hex: 0xD084FC)
    /// The site's `.btn-primary`: linear-gradient(135deg, #6d6ef7, #8b5cf6 55%, #c084fc).
    static let ctaColors: [Color] = [Color(hex: 0x6D6EF7), Color(hex: 0x8B5CF6), Color(hex: 0xC084FC)]
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1
        )
    }
}

// MARK: - Backdrop

/// The site's hero backdrop in miniature: theme base colour, soft indigo,
/// violet and sky glows, and the faint dotted grid fading out from the top.
struct ThemeBackground: View {
    let theme: Theme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                theme.background
                glow(color: Color(hex: 0x6366F1), opacity: theme.blobOpacity.0, size: w * 1.25)
                    .position(x: w * 0.18, y: 0)
                glow(color: Color(hex: 0xC084FC), opacity: theme.blobOpacity.1, size: w * 1.1)
                    .position(x: w * 1.0, y: h * 0.18)
                glow(color: Color(hex: 0x0EA5E9), opacity: theme.blobOpacity.2, size: w * 1.3)
                    .position(x: w * 0.55, y: h * 1.05)
                DotGridShape()
                    .fill(theme.gridDot)
                    .mask(
                        EllipticalGradient(
                            colors: [.black, .black.opacity(0.75), .black.opacity(0)],
                            center: .init(x: 0.5, y: 0.12),
                            startRadiusFraction: 0.08,
                            endRadiusFraction: 0.9
                        )
                    )
            }
            .frame(width: w, height: h)
        }
    }

    private func glow(color: Color, opacity: Double, size: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(opacity * 0.45), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size * 0.5
                )
            )
            .frame(width: size, height: size)
    }
}

/// 1 pt dots every 24 pt, matching the site's hero-grid (26 px pitch).
struct DotGridShape: Shape {
    var spacing: CGFloat = 24
    var radius: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var y = spacing / 2
        while y < rect.height {
            var x = spacing / 2
            while x < rect.width {
                path.addEllipse(in: CGRect(x: rect.minX + x - radius, y: rect.minY + y - radius,
                                           width: radius * 2, height: radius * 2))
                x += spacing
            }
            y += spacing
        }
        return path
    }
}

// MARK: - Components

/// The website's logo mark: indigo→violet rounded square with white viewfinder
/// brackets and a centre dot — same geometry as site/favicon.svg.
struct AppMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Palette.markStart, Palette.markEnd],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            BrandGlyph()
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.25, lineCap: .round))
            Circle()
                .fill(.white)
                .frame(width: 5.4, height: 5.4)
        }
        .frame(width: 36, height: 36)
        .shadow(color: Palette.markStart.opacity(0.55), radius: 9, y: 4)
        .accessibilityHidden(true)
    }
}

/// Viewfinder corner brackets, authored in the favicon's 32-unit space and
/// scaled to the view's size.
struct BrandGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 32
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var p = Path()
        // top-left bracket
        p.move(to: pt(10, 13.5)); p.addLine(to: pt(10, 11.3))
        p.addQuadCurve(to: pt(11.3, 10), control: pt(10, 10)); p.addLine(to: pt(13.5, 10))
        // top-right
        p.move(to: pt(18.5, 10)); p.addLine(to: pt(20.7, 10))
        p.addQuadCurve(to: pt(22, 11.3), control: pt(22, 10)); p.addLine(to: pt(22, 13.5))
        // bottom-right
        p.move(to: pt(22, 18.5)); p.addLine(to: pt(22, 20.7))
        p.addQuadCurve(to: pt(20.7, 22), control: pt(22, 22)); p.addLine(to: pt(18.5, 22))
        // bottom-left
        p.move(to: pt(13.5, 22)); p.addLine(to: pt(11.3, 22))
        p.addQuadCurve(to: pt(10, 20.7), control: pt(10, 22)); p.addLine(to: pt(10, 18.5))
        return p
    }
}

struct PulsingDot: View {
    var color: Color = .white
    var size: CGFloat = 7
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(dim ? 0.4 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    dim = true
                }
            }
    }
}

struct KeyCap: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = Theme.of(colorScheme)
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(theme.text2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.borderStrong, lineWidth: 1))
    }
}

struct SectionLabel: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .kerning(1.5)
            .foregroundStyle(Theme.of(colorScheme).accent)
    }
}

struct OptionLabel: View {
    static let width: CGFloat = 72

    let text: String
    @Environment(\.colorScheme) private var colorScheme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.of(colorScheme).text2)
            .frame(width: Self.width, alignment: .leading)
    }
}

/// Capsule segmented picker styled like the site's current chip: accent tint,
/// accent ring, bright text; unselected options sit in muted text on a glassy
/// track. Drawn from primitives so it looks the same in the popover and in
/// offscreen snapshots.
struct SegmentedControl<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    var isEnabled: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = Theme.of(colorScheme)
        HStack(spacing: 3) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? theme.text : theme.text2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(theme.accent.opacity(0.16))
                                    .overlay(Capsule().strokeBorder(theme.ring, lineWidth: 1))
                                    .shadow(color: theme.accent.opacity(0.18), radius: 5, y: 1)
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
        .background(Capsule().fill(theme.surface))
        .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
        .opacity(isEnabled ? 1 : 0.45)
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

    private var row: some View {
        let theme = Theme.of(colorScheme)
        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ok ? theme.green : theme.amber)
                .frame(width: 16)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.muted)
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
                .foregroundStyle(theme.accent)
                .padding(.top, 1)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(!ok && hovered ? theme.surface2 : Color.clear)
        )
        .contentShape(Rectangle())
    }
}

struct RecentRow: View {
    let item: RecentRecording
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    var body: some View {
        let theme = Theme.of(colorScheme)
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: "film")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.muted)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.text)
                    Text(item.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovered ? theme.accent : theme.muted.opacity(0.7))
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovered ? theme.surface2 : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("Reveal \(item.name) in Finder")
    }
}

/// Ghost pill button, after the site's `.btn-ghost`: glassy surface, strong
/// border, hover brightens the surface and tints the border with the accent.
struct FooterButton: View {
    let icon: String
    let title: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    var body: some View {
        let theme = Theme.of(colorScheme)
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(theme.text)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(hovered ? theme.surface2 : theme.surface))
            .overlay(Capsule().strokeBorder(hovered ? theme.accent.opacity(0.8) : theme.borderStrong, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// Slight press feedback for the primary button; the site's `.btn:active` is
/// `translateY(0) scale(0.99)`.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

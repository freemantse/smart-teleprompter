import SwiftUI
import TeleprompterCore

struct PrompterScreen: View {
    @StateObject private var model = PrompterModel()
    @State private var editing = false
    @AppStorage("promptFontSize") private var fontSize = 30.0
    @AppStorage("scriptCollapsed") private var scriptCollapsed = false
    @AppStorage("statusCollapsed") private var statusCollapsed = false

    static let fontRange = 14.0...44.0
    static let fontStep = 2.0
    /// A red that stays readable on the dark panel.
    static let warning = Color(red: 1, green: 0.42, blue: 0.4)

    var body: some View {
        GeometryReader { geo in
            let promptHeight = geo.size.height * 0.42
            ZStack {
                Color.black.ignoresSafeArea()
                CameraPreview(layer: model.preview)
                    .ignoresSafeArea()
                VStack(spacing: 10) {
                    // Grows only while paused, to fit the PAUSED badge under the timer, so the
                    // script stays close to the lens while recording.
                    DurationPill(seconds: model.elapsedSeconds, phase: model.phase)
                        .frame(height: model.phase == .paused ? 68 : 34, alignment: .top)
                    if scriptCollapsed {
                        chipRow {
                            CollapsedChip(title: "Script", systemImage: "text.alignleft") {
                                scriptCollapsed = false
                            }
                        }
                    } else {
                        PromptOverlay(
                            script: model.script,
                            cursor: model.cursor,
                            onTapLine: model.jump(toLine:),
                            fontSize: CGFloat(fontSize),
                            height: promptHeight
                        )
                        .frame(height: promptHeight)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(alignment: .topTrailing) {
                            CollapseButton(label: "Collapse script") { scriptCollapsed = true }
                                .padding(8)
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    if statusCollapsed {
                        chipRow {
                            CollapsedChip(title: "Status", systemImage: nil, dot: PhaseBadge.color(model.phase)) {
                                statusCollapsed = false
                            }
                        }
                    } else {
                        statusPanel
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    Spacer(minLength: 0)
                    RecordControls(model: model)
                        .padding(.bottom, 8)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(.white)
                .animation(.easeInOut(duration: 0.25), value: scriptCollapsed)
                .animation(.easeInOut(duration: 0.25), value: statusCollapsed)
                .animation(.easeInOut(duration: 0.25), value: model.phase == .paused)
            }
            .overlay(alignment: .top) {
                if let busy = model.busy {
                    BusyToast(busy: busy)
                        .padding(.top, 52)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if let saved = model.lastSaved {
                    SavedToast(saved: saved) {
                        model.openInFiles(saved.folderURL)
                        model.dismissSaved()
                    }
                    .padding(.top, 52)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: saved) {
                        try? await Task.sleep(for: .seconds(3.5))
                        if model.lastSaved == saved {
                            model.dismissSaved()
                        }
                    }
                }
            }
            .animation(.spring(duration: 0.35), value: model.lastSaved)
            .animation(.spring(duration: 0.35), value: model.busy)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(model.phase != .idle)
        .task {
            fontSize = min(max(fontSize, Self.fontRange.lowerBound), Self.fontRange.upperBound)
            await model.prepare()
        }
        .sheet(isPresented: $editing) {
            ScriptEditor(text: model.script.text) { model.setScript($0) }
        }
    }

    private func chipRow(@ViewBuilder _ chip: () -> some View) -> some View {
        HStack {
            Spacer(minLength: 0)
            chip()
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }

    private var statusPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                PhaseBadge(phase: model.phase)
                Text(model.status)
                    .font(.footnote)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                CollapseButton(label: "Collapse status") { statusCollapsed = true }
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            }
            if case .pace(let reason, true) = model.mode {
                // The language is not installed: show the whole fix, in red, so it is not missed.
                Label {
                    Text("Fixed pace. \(reason)")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Self.warning)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Self.warning.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Self.warning.opacity(0.6), lineWidth: 1))
            } else if let followText {
                Text(followText)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 8) {
                MicLabel(input: model.input)
                Menu {
                    Picker("Language", selection: Binding(
                        get: { model.language },
                        set: { model.setLanguage($0) }
                    )) {
                        ForEach(SpeechLanguage.allCases) { language in
                            Text(language.title).tag(language)
                        }
                    }
                } label: {
                    Label(model.language.short, systemImage: "globe")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.15), in: Capsule())
                }
                .disabled(model.phase != .idle)
                .accessibilityLabel("Speech language: \(model.language.title)")
            }
            HStack(spacing: 8) {
                Button {
                    fontSize = max(Self.fontRange.lowerBound, fontSize - Self.fontStep)
                } label: {
                    Image(systemName: "textformat.size.smaller")
                }
                .buttonStyle(.bordered)
                .disabled(fontSize <= Self.fontRange.lowerBound)
                .accessibilityLabel("Smaller text")
                Button {
                    fontSize = min(Self.fontRange.upperBound, fontSize + Self.fontStep)
                } label: {
                    Image(systemName: "textformat.size.larger")
                }
                .buttonStyle(.bordered)
                .disabled(fontSize >= Self.fontRange.upperBound)
                .accessibilityLabel("Larger text")
                Spacer(minLength: 8)
                Button {
                    model.openTodayFolder()
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Open today's takes in Files")
                Button("Script") {
                    editing = true
                }
                .buttonStyle(.bordered)
                .disabled(model.phase != .idle)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }
}

extension PrompterScreen {
    /// Only what you would not already know: a fixed-pace fallback, or a hold while rolling.
    fileprivate var followText: String? {
        switch model.mode {
        case .voice:
            if model.phase == .recording, model.holding {
                return "Holding until you speak"
            }
            return nil
        case .pace(let reason, _):
            return "Fixed pace. \(reason)"
        }
    }
}

/// A small round button in a panel's corner that folds the panel away.
struct CollapseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.up")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 28, height: 28)
                .background(.white.opacity(0.18), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// What a folded panel becomes: a capsule on the right edge that opens it again.
struct CollapsedChip: View {
    let title: String
    let systemImage: String?
    var dot: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot {
                    Circle().fill(dot).frame(width: 8, height: 8)
                }
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.6), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(title.lowercased())")
    }
}

/// The red time readout at the top while recording, like the Camera app.
struct DurationPill: View {
    let seconds: Int
    let phase: SessionPhase

    static let red = Color(red: 1, green: 0.23, blue: 0.19)

    var body: some View {
        if phase != .idle {
            let paused = phase == .paused
            Text(Self.format(seconds))
                .font(.system(size: 22, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    paused ? Color(white: 0.45).opacity(0.85) : Self.red,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                // Floats under the timer so nothing below moves when you pause.
                .overlay(alignment: .top) {
                    if paused {
                        Text("PAUSED")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Self.red, in: RoundedRectangle(cornerRadius: 6))
                            .fixedSize()
                            .offset(y: 42)
                            .transition(.opacity)
                    }
                }
                .accessibilityLabel(paused ? "Paused at \(seconds) seconds" : "Recorded \(seconds) seconds")
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: paused)
        }
    }

    static func format(_ seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

/// Camera-style transport. Idle: a red circle to start. Recording: a big red square to stop,
/// pause on the left, bin on the right. Paused: a big red circle on the left to resume,
/// a smaller stop in the centre, as the Camera app does.
struct RecordControls: View {
    @ObservedObject var model: PrompterModel
    @State private var confirmingDelete = false

    private static let red = DurationPill.red

    var body: some View {
        let rolling = model.phase != .idle
        let paused = model.phase == .paused
        let main: SessionCommand = rolling ? .stop : .start
        ZStack {
            Button {
                model.send(main)
            } label: {
                if paused {
                    Self.face(circle: false, size: 66, ring: false, mark: 0.34)
                } else {
                    Self.face(circle: !rolling, size: 82, ring: true)
                }
            }
            .buttonStyle(.plain)
            .disabled(!model.canSend(main))
            .opacity(model.canSend(main) ? 1 : 0.45)
            .accessibilityLabel(rolling ? "Stop" : "Start recording")

            if rolling {
                HStack {
                    pauseButton
                    Spacer()
                    binButton
                }
                .padding(.horizontal, 20)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 82)
        .animation(.spring(duration: 0.28), value: model.phase)
        .sensoryFeedback(.impact(weight: .medium), trigger: model.phase)
    }

    /// The round record face: a red circle (record, resume) or a red rounded square (stop)
    /// on a dark disc. `ring` adds the light outline of the main button; `mark` overrides
    /// how much of the disc the red shape fills.
    static func face(circle: Bool, size: CGFloat, ring: Bool, mark: CGFloat? = nil) -> some View {
        let shape = size * (mark ?? (circle ? 0.8 : 0.46))
        return ZStack {
            Circle()
                .fill(.black.opacity(0.45))
            if ring {
                Circle()
                    .strokeBorder(.white.opacity(circle ? 0.9 : 0.2), lineWidth: 4)
            }
            RoundedRectangle(cornerRadius: circle ? shape / 2 : shape * 0.24, style: .continuous)
                .fill(red)
                .frame(width: shape, height: shape)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }

    private var binButton: some View {
        Button {
            confirmingDelete = true
        } label: {
            Image(systemName: "trash.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(.black.opacity(0.45), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete this take")
        .confirmationDialog("Delete this take?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Take", role: .destructive) {
                model.discardTake()
            }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text("The video and its JSON are deleted. This cannot be undone.")
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .idle {
                confirmingDelete = false
            }
        }
    }

    private var pauseButton: some View {
        let paused = model.phase == .paused
        let command: SessionCommand = paused ? .resume : .pause
        return Button {
            model.send(command)
        } label: {
            if paused {
                Self.face(circle: true, size: 82, ring: false)
            } else {
                Image(systemName: "pause.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(.black.opacity(0.45), in: Circle())
                    .contentShape(Circle())
            }
        }
        .buttonStyle(.plain)
        .disabled(!model.canSend(command))
        .accessibilityLabel(paused ? "Resume" : "Pause")
    }
}

/// Shown from Stop until the take is saved or deleted. Record stays off meanwhile.
struct BusyToast: View {
    let busy: Busy

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(.white)
            Text(busy == .saving ? "Saving take…" : "Deleting take…")
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

/// Shown for a few seconds after a take is saved: which take and where. Tap to open the folder.
struct SavedToast: View {
    let saved: SavedTake
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: saved.sidecarSaved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(saved.sidecarSaved ? .green : .yellow)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved as \(saved.take) in \(saved.folderName)")
                        .font(.subheadline.weight(.semibold))
                    Text(saved.sidecarSaved ? "Tap to open the folder" : "The take log could not be written")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
                Image(systemName: "folder")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Saved as \(saved.take) in \(saved.folderName). Open the folder.")
    }
}

/// The script over the camera. Read words dim, the next word amber, and the current line a little above the middle.
struct PromptOverlay: View {
    let script: Script
    let cursor: Int
    let onTapLine: (Int) -> Void
    var fontSize: CGFloat = 30
    /// The visible height, so the last line can still scroll up to the reading spot.
    var height: CGFloat = 300

    /// Where the current line sits: a little above the middle, close to the lens, with
    /// earlier lines still readable above it.
    private let readingSpot = UnitPoint(x: 0, y: 0.38)

    static let accent = Color(red: 1, green: 0.71, blue: 0.28)

    var body: some View {
        let current = script.line(at: cursor)
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: fontSize * 0.45) {
                    if script.isEmpty {
                        Text("Tap Script to write what you will say.")
                            .font(.system(size: fontSize, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    ForEach(script.lines.indices, id: \.self) { index in
                        line(index, current: current)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(index)
                            .contentShape(Rectangle())
                            .onTapGesture { onTapLine(index) }
                    }
                    Color.clear.frame(height: max(fontSize * 3, height * 0.65))
                }
                .padding(.leading, 20)
                .padding(.trailing, 40)
                .padding(.vertical, 16)
            }
            .onAppear {
                proxy.scrollTo(current, anchor: readingSpot)
            }
            .onChange(of: current) { _, line in
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(line, anchor: readingSpot)
                }
            }
            .onChange(of: fontSize) { _, _ in
                proxy.scrollTo(current, anchor: readingSpot)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Script")
    }

    private func line(_ index: Int, current: Int) -> Text {
        var text = AttributedString()
        for (i, shown) in script.lineWords(index) {
            var word = AttributedString(shown)
            let color: Color
            if i < cursor {
                color = Color.white.opacity(0.38)
            } else if i == cursor {
                color = Self.accent
            } else {
                color = index == current ? Color.white : Color.white.opacity(0.72)
            }
            word.swiftUI.foregroundColor = color
            text += word
        }
        return Text(text)
            .font(.system(size: fontSize, weight: index == current ? .bold : .medium))
    }
}

/// Shows which microphone the movie records from. Green when it is external, such as a DJI mic.
struct MicLabel: View {
    let input: AudioInput?

    var body: some View {
        Label(input.map { "Mic: \($0.label)" } ?? "Mic: none", systemImage: "mic.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(input?.isExternal == true ? Color.green : Color.white.opacity(0.75))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(input.map { "Recording from \($0.name)" } ?? "No microphone")
    }
}

struct PhaseBadge: View {
    let phase: SessionPhase

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
            Text(phase.label)
                .font(.footnote.weight(.semibold))
        }
    }

    private var color: Color {
        Self.color(phase)
    }

    static func color(_ phase: SessionPhase) -> Color {
        switch phase {
        case .idle:
            .gray
        case .recording:
            .red
        case .paused:
            .yellow
        }
    }
}

struct ScriptEditor: View {
    @State var text: String
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body)
                .padding(.horizontal, 12)
                .navigationTitle("Script")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            save(text)
                            dismiss()
                        }
                    }
                }
        }
    }
}

import SwiftUI
import TeleprompterCore

struct PrompterScreen: View {
    @StateObject private var model = PrompterModel()
    @State private var editing = false
    @AppStorage("promptFontSize") private var fontSize = 30.0
    /// Not saved: both panels open every time the app launches.
    @State private var scriptCollapsed = false
    @State private var statusCollapsed = false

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
                    if scriptCollapsed {
                        chipRow {
                            CollapsedChip(title: model.text.script, label: model.text.showScript, systemImage: "text.alignleft") {
                                scriptCollapsed = false
                            }
                        }
                    } else {
                        PromptOverlay(
                            script: model.script,
                            cursor: model.cursor,
                            onTapLine: model.jump(toLine:),
                            text: model.text,
                            fontSize: CGFloat(fontSize),
                            height: promptHeight
                        )
                        .frame(height: promptHeight)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(alignment: .topTrailing) {
                            CollapseButton(label: model.text.collapseScript) { scriptCollapsed = true }
                                .padding(8)
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    // Under the script, so the script sits at the top, right by the lens.
                    // Only there while rolling; grows while paused to fit the PAUSED badge
                    // under the timer.
                    if model.phase != .idle {
                        DurationPill(seconds: model.elapsedSeconds, phase: model.phase, text: model.text)
                            .frame(height: model.phase == .paused ? 68 : 34, alignment: .top)
                            .transition(.opacity)
                    }
                    if statusCollapsed {
                        chipRow {
                            CollapsedChip(title: model.text.status, label: model.text.showStatus, systemImage: nil, dot: PhaseBadge.color(model.phase)) {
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
                .animation(.easeInOut(duration: 0.25), value: model.phase == .idle)
            }
            .overlay(alignment: .top) {
                if let busy = model.busy {
                    BusyToast(title: model.text.busy(busy))
                        .padding(.top, 52)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if let saved = model.lastSaved {
                    SavedToast(saved: saved, text: model.text) {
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
                } else if let deleted = model.lastDeleted {
                    DeletedToast(title: model.text.takeDeleted)
                        .padding(.top, 52)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .onTapGesture { model.dismissDeleted() }
                        .task(id: deleted) {
                            try? await Task.sleep(for: .seconds(2))
                            if model.lastDeleted == deleted {
                                model.dismissDeleted()
                            }
                        }
                }
            }
            .animation(.spring(duration: 0.35), value: model.lastSaved)
            .animation(.spring(duration: 0.35), value: model.lastDeleted)
            .animation(.spring(duration: 0.35), value: model.busy)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(model.phase != .idle)
        .task {
            fontSize = min(max(fontSize, Self.fontRange.lowerBound), Self.fontRange.upperBound)
            await model.prepare()
        }
        .sheet(isPresented: $editing) {
            ScriptEditor(text: model.script.text, ui: model.text) { model.setScript($0) }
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
                PhaseBadge(phase: model.phase, title: model.text.phase(model.phase))
                Text(model.text.status(model.status))
                    .font(.footnote)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                CollapseButton(label: model.text.collapseStatus) { statusCollapsed = true }
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            }
            if case .pace(let reason) = model.mode {
                // Voice follow is off: show the whole reason and fix, in red, so it is not missed.
                Label {
                    Text(model.text.pace(reason, language: model.language))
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
            } else if model.phase == .recording, model.holding {
                Text(model.text.holding)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
            HStack(alignment: .top, spacing: 8) {
                MicLabel(input: model.input, text: model.text)
                Menu {
                    Picker(model.text.language, selection: Binding(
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
                .disabled(model.phase != .idle || model.busy != nil)
                .accessibilityLabel(model.text.speechLanguage(model.language.title))
            }
            HStack(spacing: 8) {
                Button {
                    fontSize = max(Self.fontRange.lowerBound, fontSize - Self.fontStep)
                } label: {
                    Image(systemName: "textformat.size.smaller")
                }
                .buttonStyle(.bordered)
                .disabled(fontSize <= Self.fontRange.lowerBound)
                .accessibilityLabel(model.text.smallerText)
                Button {
                    fontSize = min(Self.fontRange.upperBound, fontSize + Self.fontStep)
                } label: {
                    Image(systemName: "textformat.size.larger")
                }
                .buttonStyle(.bordered)
                .disabled(fontSize >= Self.fontRange.upperBound)
                .accessibilityLabel(model.text.largerText)
                Spacer(minLength: 8)
                Button {
                    model.openTodayFolder()
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(model.text.openTodayFolder)
                Button(model.text.script) {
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
    /// The accessibility label, such as "Show script".
    let label: String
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
        .accessibilityLabel(label)
    }
}

/// The red time readout at the top while recording, like the Camera app.
struct DurationPill: View {
    let seconds: Int
    let phase: SessionPhase
    let text: UIText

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
                // Sits under the timer, in the room the caller adds while paused.
                .overlay(alignment: .top) {
                    if paused {
                        Text(text.pausedBadge)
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
                .accessibilityLabel(paused ? text.pausedAt(seconds) : text.recorded(seconds))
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
/// a smaller stop in the centre, as the Camera app does. Pause and resume morph in place:
/// the stop shrinks as a whole to the side-button size while the pause disc grows into
/// the red resume circle, and back again.
struct RecordControls: View {
    @ObservedObject var model: PrompterModel
    @State private var confirmingDelete = false

    private static let red = DurationPill.red
    /// The main button, and the slot every button sits in so centres never move.
    private static let big: CGFloat = 82
    /// The pause and bin discs, and the stop while paused.
    private static let small: CGFloat = 60

    var body: some View {
        let rolling = model.phase != .idle
        let paused = model.phase == .paused
        let main: SessionCommand = rolling ? .stop : .start
        ZStack {
            Button {
                model.send(main)
            } label: {
                // One view in every phase so SwiftUI animates the size rather than cross-fading.
                Self.face(circle: !rolling, size: Self.big, ring: !paused)
                    .scaleEffect(paused ? Self.small / Self.big : 1)
            }
            .buttonStyle(.plain)
            .disabled(!model.canSend(main))
            .opacity(model.canSend(main) ? 1 : 0.45)
            .accessibilityLabel(rolling ? model.text.stop : model.text.startRecording)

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
        .frame(maxWidth: .infinity, minHeight: Self.big)
        .animation(.smooth(duration: 0.4), value: model.phase)
        .sensoryFeedback(.impact(weight: .medium), trigger: model.phase)
    }

    /// The round record face: a red circle (record) or a red rounded square (stop) on a
    /// dark disc. `ring` shows the light outline of the main button.
    static func face(circle: Bool, size: CGFloat, ring: Bool) -> some View {
        let shape = size * (circle ? 0.8 : 0.46)
        return ZStack {
            Circle()
                .fill(.black.opacity(0.45))
            Circle()
                .strokeBorder(.white.opacity(circle ? 0.9 : 0.2), lineWidth: 4)
                .opacity(ring ? 1 : 0)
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
                .frame(width: Self.small, height: Self.small)
                .background(.black.opacity(0.45), in: Circle())
                .contentShape(Circle())
                .frame(width: Self.big, height: Self.big)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.text.deleteThisTake)
        .confirmationDialog(model.text.deleteQuestion, isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(model.text.deleteTake, role: .destructive) {
                model.discardTake()
            }
            Button(model.text.keepRecording, role: .cancel) {}
        } message: {
            Text(model.text.deleteWarning)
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
            // One view that morphs: the disc grows from the pause size to the main size
            // while the red resume circle swells out of it and the pause glyph fades.
            let size = paused ? Self.big : Self.small
            ZStack {
                Circle()
                    .fill(.black.opacity(0.45))
                Circle()
                    .fill(Self.red)
                    .padding(size * 0.1)
                    .scaleEffect(paused ? 1 : 0.4)
                    .opacity(paused ? 1 : 0)
                Image(systemName: "pause.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .scaleEffect(paused ? 0.5 : 1)
                    .opacity(paused ? 0 : 1)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .frame(width: Self.big, height: Self.big)
        }
        .buttonStyle(.plain)
        .disabled(!model.canSend(command))
        .accessibilityLabel(paused ? model.text.resume : model.text.pause)
    }
}

/// Shown from Stop until the take is saved or deleted. Record stays off meanwhile.
struct BusyToast: View {
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(.white)
            Text(title)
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

/// Shown for a moment after the bin deleted a take.
struct DeletedToast: View {
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.fill")
                .font(.title3)
            Text(title)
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
    let text: UIText
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: saved.sidecarSaved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(saved.sidecarSaved ? .green : .yellow)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.savedAs(saved))
                        .font(.subheadline.weight(.semibold))
                    Text(saved.sidecarSaved ? text.tapToOpenFolder : text.logNotWritten)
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
        .accessibilityLabel(text.savedAs(saved) + (text.lang == .english ? ". " : "。") + text.openFolder)
    }
}

/// The script over the camera. Read words dim, the next word amber, and the current line near the top.
struct PromptOverlay: View {
    let script: Script
    let cursor: Int
    let onTapLine: (Int) -> Void
    let text: UIText
    var fontSize: CGFloat = 30
    /// The visible height, so the last line can still scroll up to the reading spot.
    var height: CGFloat = 300

    /// Where the current line sits, as a fraction of the box height from the top (0 = top
    /// edge): near the top, close to the lens, with an earlier line still readable above it.
    private let readingSpot = UnitPoint(x: 0, y: 0.25)

    static let accent = Color(red: 1, green: 0.71, blue: 0.28)

    var body: some View {
        let current = script.line(at: cursor)
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: fontSize * 0.45) {
                    if script.isEmpty {
                        Text(text.emptyScriptHint)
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
                    Color.clear.frame(height: max(fontSize * 3, height * 0.85))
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
        .accessibilityLabel(text.script)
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
    let text: UIText

    var body: some View {
        Label(text.mic(input?.label), systemImage: "mic.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(input?.isExternal == true ? Color.green : Color.white.opacity(0.75))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text.micAccessibility(input?.name))
    }
}

struct PhaseBadge: View {
    let phase: SessionPhase
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
            Text(title)
                .font(.footnote.weight(.semibold))
        }
    }

    private var color: Color {
        Self.color(phase)
    }

    static func color(_ phase: SessionPhase) -> Color {
        switch phase {
        case .idle:
            .green
        case .recording:
            .red
        case .paused:
            .yellow
        }
    }
}

struct ScriptEditor: View {
    @State var text: String
    let ui: UIText
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body)
                .padding(.horizontal, 12)
                .navigationTitle(ui.script)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(ui.cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(ui.done) {
                            save(text)
                            dismiss()
                        }
                    }
                }
        }
    }
}

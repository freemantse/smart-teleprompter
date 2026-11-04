import SwiftUI
import TeleprompterCore

struct PrompterScreen: View {
    @StateObject private var model = PrompterModel()
    @State private var editing = false
    @AppStorage("promptFontSize") private var fontSize = 30.0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                CameraPreview(layer: model.preview)
                    .ignoresSafeArea()
                VStack(spacing: 12) {
                    PromptOverlay(
                        script: model.script,
                        cursor: model.cursor,
                        onTapLine: model.jump(toLine:),
                        fontSize: CGFloat(fontSize)
                    )
                        .frame(height: geo.size.height * 0.42)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
                    statusRow
                    Spacer(minLength: 0)
                    TransportBar(model: model)
                        .padding(12)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(.white)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(model.phase != .idle)
        .task {
            await model.prepare()
        }
        .sheet(isPresented: $editing) {
            ScriptEditor(text: model.script.text) { model.setScript($0) }
        }
    }

    private var statusRow: some View {
        HStack(alignment: .center, spacing: 10) {
            PhaseBadge(phase: model.phase)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status)
                    .font(.footnote)
                    .lineLimit(2)
                Text(followText)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                MicLabel(input: model.input)
            }
            Spacer(minLength: 8)
            Button {
                fontSize = max(20, fontSize - 4)
            } label: {
                Image(systemName: "textformat.size.smaller")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Smaller text")
            Button {
                fontSize = min(64, fontSize + 4)
            } label: {
                Image(systemName: "textformat.size.larger")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Larger text")
            Button("Script") {
                editing = true
            }
            .buttonStyle(.bordered)
            .disabled(model.phase != .idle)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// The script over the camera. Read words dim, the next word amber, and the current line on top.
extension PrompterScreen {
    fileprivate var followText: String {
        switch model.mode {
        case .voice:
            if model.phase == .recording {
                return model.holding ? "Holding until you speak" : "Following your voice"
            }
            return "Voice follow is on"
        case .pace(let reason):
            return "Fixed pace. \(reason)"
        }
    }
}

struct PromptOverlay: View {
    let script: Script
    let cursor: Int
    let onTapLine: (Int) -> Void
    var fontSize: CGFloat = 30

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
                    Color.clear.frame(height: fontSize * 6)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .onAppear {
                proxy.scrollTo(current, anchor: .top)
            }
            .onChange(of: current) { _, line in
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(line, anchor: .top)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Script")
    }

    private func line(_ index: Int, current: Int) -> Text {
        let line = script.lines[index]
        var text = AttributedString()
        for i in line.start..<line.end {
            var word = AttributedString(script.words[i].text + (i + 1 < line.end ? " " : ""))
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
            .lineLimit(1)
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

struct TransportBar: View {
    @ObservedObject var model: PrompterModel

    var body: some View {
        HStack(spacing: 12) {
            ForEach(SessionCommand.allCases, id: \.self) { command in
                Button(command.title) {
                    model.send(command)
                }
                .buttonStyle(.borderedProminent)
                .tint(command == .stop ? .red : .accentColor)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .disabled(!model.canSend(command))
            }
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

import SwiftUI
import TeleprompterCore
import UniformTypeIdentifiers

struct SessionScreen: View {
    @Bindable var recorder: Recorder
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 0) {
            connectionBar
            if let filming = recorder.filming {
                prompter(filming)
            } else {
                editor
            }
            if let status = recorder.status {
                Text(status)
                    .font(.body)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.08))
            }
        }
        .background(Color.black)
        .task {
            recorder.activate()
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText]) { result in
            guard case .success(let url) = result else {
                return
            }
            let access = url.startAccessingSecurityScopedResource()
            defer {
                if access {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                recorder.status = "That file is not UTF-8 text."
                return
            }
            recorder.setDraft(text)
        }
    }

    private var connectionBar: some View {
        HStack {
            Circle()
                .fill(recorder.linkUp ? Color.green : Color.orange)
                .frame(width: 10, height: 10)
            Text(recorder.peerName.map { "iPhone \($0)" } ?? "iPhone not connected")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Script")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(.white)
            TextEditor(text: draftBinding)
                .font(.system(size: 36))
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
                .padding(12)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 12) {
                Button("Load text") {
                    showImporter = true
                }
                .buttonStyle(BarButtonStyle(prominent: false))
                Button("Record") {
                    Task { await recorder.begin() }
                }
                .buttonStyle(BarButtonStyle(prominent: true))
                .disabled(!recorder.canRecord)
            }
            Text("Paste a script here, then record on the iPhone. The words stay still while the recording is paused.")
                .font(.body)
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(24)
        .frame(maxWidth: 860)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var draftBinding: Binding<String> {
        Binding(
            get: { recorder.draft },
            set: { recorder.setDraft($0) }
        )
    }

    private func prompter(_ filming: Recorder.Filming) -> some View {
        VStack(spacing: 0) {
            ScriptScroller(
                text: filming.script.isEmpty ? " " : filming.script,
                fraction: filming.fraction,
                locked: recorder.advanceLocked
            ) { delta, content, viewport in
                guard let starting = try? PromptFraction(filming.fraction) else {
                    return
                }
                let next = PromptLayout.fraction(
                    afterDragFrom: starting,
                    contentOffsetDelta: delta,
                    contentHeight: content,
                    viewportHeight: viewport
                )
                recorder.nudge(to: next.value)
            }
            HStack(spacing: 12) {
                if let marked = filming.markedTime {
                    Text("Paused at \(marked)")
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.white)
                } else if recorder.saving {
                    Text("Saving")
                        .font(.title3)
                        .foregroundStyle(.white)
                } else {
                    Text("Recording")
                        .font(.title3)
                        .foregroundStyle(.white)
                }
                Spacer()
                if filming.phase == .held && !recorder.saving {
                    Button("Resume") {
                        Task { await recorder.resume() }
                    }
                    .buttonStyle(BarButtonStyle(prominent: true))
                    .disabled(!recorder.linkUp)
                } else if !recorder.saving {
                    Button("Pause") {
                        Task { await recorder.pause() }
                    }
                    .buttonStyle(BarButtonStyle(prominent: true))
                    .disabled(!recorder.linkUp)
                }
                Button(recorder.saving ? "Retry save" : "Stop") {
                    Task { await recorder.stop() }
                }
                .buttonStyle(BarButtonStyle(prominent: recorder.saving))
                .disabled(!recorder.linkUp)
            }
            .padding(20)
        }
    }
}

struct BarButtonStyle: ButtonStyle {
    var prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .foregroundStyle(prominent ? Color.black : Color.white)
            .padding(.horizontal, 22)
            .frame(minHeight: 56)
            .background(prominent ? Color.white : Color.white.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

@main
struct PadApp: App {
    @State private var recorder = Recorder()

    var body: some Scene {
        WindowGroup {
            SessionScreen(recorder: recorder)
        }
    }
}

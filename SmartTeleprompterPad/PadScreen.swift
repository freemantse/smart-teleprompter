import Combine
import SwiftUI
import TeleprompterCore
import UIKit

struct PadScreen: View {
    @StateObject private var model = PadModel()
    @State private var offset: CGFloat = 0
    @State private var lastTick: Date?

    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.peerName.map { "Connected to \($0)" } ?? "Not connected")
                        .font(.headline)
                    Text(model.phase.label)
                        .font(.subheadline)
                    if let fault = model.fault {
                        Text(fault)
                            .font(.subheadline)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            script
            TransportBar(phase: model.phase, connected: model.peerName != nil, send: model.send)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
        }
        .background(.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .onReceive(tick) { date in
            guard model.phase.promptRuns else {
                lastTick = nil
                return
            }
            if let lastTick {
                offset += CGFloat(date.timeIntervalSince(lastTick)) * 36
            }
            lastTick = date
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .idle {
                offset = 0
            }
            if !phase.promptRuns {
                lastTick = nil
            }
        }
    }

    private var script: some View {
        GeometryReader { geo in
            Text(Self.placeholder)
                .font(.system(size: 44, weight: .medium))
                .lineSpacing(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .offset(y: geo.size.height * 0.18 - offset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private static let placeholder = """
    Good morning.
    Thanks for being here.
    Today we are going to take this slowly.
    I will start at the top and keep going.
    If I need a second, I will pause.
    Then I will pick up the next line.
    The point is simple.
    Say what you mean.
    Stop when you are done.
    Look up at the lens.
    Breathe.
    Then take the next sentence.
    We can do another take after this one.
    That is the whole job.
    Thank you.
    """
}

@MainActor
final class PadModel: ObservableObject {
    @Published private(set) var phase = SessionPhase.idle
    @Published private(set) var peerName: String?
    @Published private(set) var fault: String?

    private let link: PeerLink

    init() {
        let link = PeerLink(displayName: UIDevice.current.name)
        self.link = link
        link.onCommand { @Sendable [weak self] command in
            Task { @MainActor in
                guard let self else { return }
                self.phase = self.phase.apply(command)
                self.fault = nil
            }
        }
        link.onPeerName { @Sendable [weak self] name in
            Task { @MainActor in
                self?.peerName = name
            }
        }
        link.start()
    }

    func send(_ command: SessionCommand) {
        let delivered = link.send(command)
        let next = PeerDelivery.phase(phase, applying: command, delivered: delivered)
        guard next != phase else {
            if !delivered {
                fault = peerName == nil ? "Not connected." : "The other device did not get \(command.title)."
            }
            return
        }
        fault = nil
        phase = next
    }
}

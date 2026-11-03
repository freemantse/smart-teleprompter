#if canImport(SwiftUI)
import SwiftUI

public struct TransportBar: View {
    private let phase: SessionPhase
    private let connected: Bool
    private let send: (SessionCommand) -> Void

    public init(phase: SessionPhase, connected: Bool, send: @escaping (SessionCommand) -> Void) {
        self.phase = phase
        self.connected = connected
        self.send = send
    }

    public var body: some View {
        HStack(spacing: 12) {
            ForEach(SessionCommand.allCases, id: \.self) { command in
                Button(command.title) {
                    send(command)
                }
                .buttonStyle(.borderedProminent)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .disabled(!connected || phase.apply(command) == phase)
            }
        }
    }
}
#endif

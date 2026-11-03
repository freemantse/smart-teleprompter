import Foundation

public enum SmartPrompt {
    public static let serviceType = "smartprompt"
}

public enum SessionPhase: Equatable, Sendable, CaseIterable {
    case idle
    case recording
    case paused

    public var promptRuns: Bool {
        self == .recording
    }

    public var label: String {
        switch self {
        case .idle:
            "Idle"
        case .recording:
            "Recording"
        case .paused:
            "Paused"
        }
    }

    public func apply(_ command: SessionCommand) -> SessionPhase {
        switch (self, command) {
        case (.idle, .start):
            .recording
        case (.recording, .pause):
            .paused
        case (.paused, .resume):
            .recording
        case (.recording, .stop), (.paused, .stop):
            .idle
        case (.idle, .pause), (.idle, .resume), (.idle, .stop),
             (.recording, .start), (.recording, .resume),
             (.paused, .start), (.paused, .pause):
            self
        }
    }
}

public enum SessionCommand: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case start
    case pause
    case resume
    case stop

    public var title: String {
        switch self {
        case .start:
            "Start"
        case .pause:
            "Pause"
        case .resume:
            "Resume"
        case .stop:
            "Stop"
        }
    }
}

public enum PeerDelivery {
    public static func allowed(peerCount: Int) -> Bool {
        peerCount > 0
    }

    public static func phase(
        _ phase: SessionPhase,
        applying command: SessionCommand,
        delivered: Bool
    ) -> SessionPhase {
        guard delivered else {
            return phase
        }
        return phase.apply(command)
    }
}

public enum Wire {
    public static func encode(_ command: SessionCommand) -> Data {
        Data("{\"command\":\"\(command.rawValue)\"}".utf8)
    }

    public static func decode(_ data: Data) -> SessionCommand? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let raw = object["command"] as? String
        else {
            return nil
        }
        return SessionCommand(rawValue: raw)
    }
}

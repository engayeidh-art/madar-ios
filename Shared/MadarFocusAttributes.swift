import ActivityKit
import Foundation

public struct MadarFocusAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var taskTitle: String
        public var mode: String // "countdown" | "stopwatch"
        public var isRunning: Bool
        public var durationSec: Int
        public var remainingSec: Int
        public var startedAtEpoch: Double
        public var endsAtEpoch: Double
        public var accentHex: String

        public init(
            taskTitle: String,
            mode: String,
            isRunning: Bool,
            durationSec: Int,
            remainingSec: Int,
            startedAtEpoch: Double,
            endsAtEpoch: Double,
            accentHex: String
        ) {
            self.taskTitle = taskTitle
            self.mode = mode
            self.isRunning = isRunning
            self.durationSec = durationSec
            self.remainingSec = remainingSec
            self.startedAtEpoch = startedAtEpoch
            self.endsAtEpoch = endsAtEpoch
            self.accentHex = accentHex
        }

        public var startDate: Date {
            Date(timeIntervalSince1970: startedAtEpoch)
        }

        public var endDate: Date {
            Date(timeIntervalSince1970: max(endsAtEpoch, startedAtEpoch + 1))
        }

        public var progress: Double {
            guard mode == "countdown", durationSec > 0 else { return 0.5 }
            let elapsed = Double(max(0, durationSec - remainingSec))
            return min(1.0, max(0.0, elapsed / Double(durationSec)))
        }
    }

    public var taskId: String

    public init(taskId: String) {
        self.taskId = taskId
    }
}

import Foundation
import Testing
@testable import TidyIntelligence

/// Whether this run may reach Apple Intelligence or Vision at all.
///
/// A hosted CI runner has neither, and the first CI run sat silent in this
/// package until the job was killed. Excusing the whole package hid
/// everything else in it too — grounding, parsing, the categoriser driven by
/// a scripted reader — so a compile error or a hang there would have passed
/// unremarked. Only the tests that reach the system's models are gated now,
/// and the rest run everywhere.
///
/// Read from the environment rather than detected: on a runner the model can
/// report itself unavailable, or simply hang, and only the person setting up
/// the job knows which kind of machine it is. CI sets the variable to `1`.
enum OnDeviceAI {
    static let skipVariable = "SORTBOT_SKIP_ON_DEVICE_AI"

    static var isSkipped: Bool {
        ProcessInfo.processInfo.environment[skipVariable] == "1"
    }

    /// Whether the model can be asked anything here. Only ever asked once the
    /// variable has been read, so a skipped run never reaches
    /// `SystemLanguageModel`.
    static var modelIsAvailable: Bool {
        !isSkipped && ModelAvailability.current(in: Locale(identifier: "en_US")).isAvailable
    }
}

extension Trait where Self == ConditionTrait {
    /// For a test that asks Vision to recognise text, or asks the system
    /// language model anything — its availability included. Such a test
    /// still has to make sense of whatever this Mac answers; it is only
    /// kept off a machine that has said it cannot ask.
    static var touchesOnDeviceAI: Self {
        .enabled(
            if: !OnDeviceAI.isSkipped,
            "\(OnDeviceAI.skipVariable)=1: this run does not reach Apple Intelligence or Vision"
        )
    }

    /// For a test that needs the model to answer. Skipped where it cannot,
    /// rather than passed by returning early: a test that did nothing should
    /// say so in the results.
    static var needsAppleIntelligence: Self {
        .enabled(
            if: OnDeviceAI.modelIsAvailable,
            "Apple Intelligence is not available here, or \(OnDeviceAI.skipVariable)=1"
        )
    }
}

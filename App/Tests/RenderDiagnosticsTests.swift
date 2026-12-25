import SwiftUI
import Testing
@testable import Zclack

extension RenderTests {
    /// The Diagnostics window at its smallest size, with a made-up Mac and every kind of event.
    @Test func diagnostics() throws {
        let date = Date(timeIntervalSince1970: 1_798_000_000)
        let log = ErrorLog(now: { date }, write: { _ in })
        log.started(AppVersion(info: ["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "313"]))
        log.record(NSError(domain: "com.apple.coreaudio.avfaudio", code: -10868), at: .microphoneRestart)
        log.record(LoggedErrorSample.modelMissing, at: .refinement)
        let report = DiagnosticsReport.text(.sample(events: log.entries), timeZone: .gmt)
        try Self.attach("diagnostics", DiagnosticsView(report: report).frame(width: 460, height: 560), margin: 0)
    }
}

private enum LoggedErrorSample: Error {
    case modelMissing
}

import Foundation
import MetricKit

/// Sends MetricKit's hang, crash and CPU-exception diagnostics to `client_logs`
/// as `metrickit_hang`, `metrickit_crash` and `metrickit_cpu_exception`.
///
/// The system delivers them on the launch after the event, so nothing here is
/// on the launch path: payloads are parsed and sent from a utility queue.
final class MetricKitDiagnostics: NSObject, MXMetricManagerSubscriber {
    static let shared = MetricKitDiagnostics()

    /// One event at most this often: the server takes 10 a second per user.
    private static let sendSpacing: TimeInterval = 0.2

    private let queue = DispatchQueue(label: "com.georgenijo.coach.metrickit", qos: .utility)
    private var nextSend: DispatchTime = .now()

    func register() {
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        queue.async { [self] in
            for payload in payloads {
                for report in Self.reports(from: payload) { send(report) }
            }
        }
    }

    // MARK: - Sending

    private func send(_ report: Report) {
        let frames = report.callStackTree.flatMap(DiagnosticStack.frames(fromCallStackTree:))
        var header = report.fields
        let thread = "attributed"
        if report.callStackTree != nil, frames == nil { header["stack_error"] = "unparseable" }
        let events = DiagnosticStack.details(
            header: header,
            frames: frames ?? [],
            thread: thread,
            diagId: String(UUID().uuidString.prefix(8)).lowercased()
        )
        for details in events {
            // Spaced out so a payload with several diagnostics stays under the
            // server's rate limit. Deadlines are only read on this queue.
            let at = max(nextSend, .now())
            nextSend = at + Self.sendSpacing
            queue.asyncAfter(deadline: at) {
                ClientLogger.shared.error(report.message, details: details)
            }
        }
    }

    // MARK: - Reading a payload

    struct Report {
        var message: String
        var fields: [String: Any]
        var callStackTree: Data?
    }

    static func reports(from payload: MXDiagnosticPayload) -> [Report] {
        let window: [String: Any] = [
            "window_start": iso(payload.timeStampBegin),
            "window_end": iso(payload.timeStampEnd),
        ]
        var reports: [Report] = []

        for hang in payload.hangDiagnostics ?? [] {
            var fields = window.merging(metadata(hang.metaData)) { $1 }
            fields["hang_duration_s"] = hang.hangDuration.converted(to: .seconds).value
            reports.append(Report(
                message: "metrickit_hang", fields: fields,
                callStackTree: hang.callStackTree.jsonRepresentation()))
        }
        for crash in payload.crashDiagnostics ?? [] {
            var fields = window.merging(metadata(crash.metaData)) { $1 }
            fields["exception_type"] = crash.exceptionType?.intValue
            fields["exception_code"] = crash.exceptionCode?.intValue
            fields["signal"] = crash.signal?.intValue
            fields["termination_reason"] = crash.terminationReason.map { String($0.prefix(200)) }
            reports.append(Report(
                message: "metrickit_crash", fields: fields.compactMapValues { $0 },
                callStackTree: crash.callStackTree.jsonRepresentation()))
        }
        for cpu in payload.cpuExceptionDiagnostics ?? [] {
            var fields = window.merging(metadata(cpu.metaData)) { $1 }
            fields["total_cpu_time_s"] = cpu.totalCPUTime.converted(to: .seconds).value
            fields["total_sampled_time_s"] = cpu.totalSampledTime.converted(to: .seconds).value
            reports.append(Report(
                message: "metrickit_cpu_exception", fields: fields,
                callStackTree: cpu.callStackTree.jsonRepresentation()))
        }
        return reports
    }

    private static func metadata(_ meta: MXMetaData) -> [String: Any] {
        [
            "app_build": meta.applicationBuildVersion,
            "os_version": meta.osVersion,
            "device_type": meta.deviceType,
        ]
    }

    private static func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}

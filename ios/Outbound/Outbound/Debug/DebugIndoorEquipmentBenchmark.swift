#if DEBUG
import Foundation
import FoundationModels
import SwiftUI
import UIKit

/// Explicit physical-device diagnostic only; never contacts the cloud or mutates
/// product data. Input/output live in Documents and are never bundled or logged.
struct DebugIndoorEquipmentBenchmarkView: View {
    @State private var finished = false
    @State private var wasIdleTimerDisabled = false
    @State private var isVisible = false
    var body: some View {
        VStack {
            if finished { Text("Local model benchmark finished") }
            else { ProgressView("Running local model benchmark…") }
        }
        .onAppear {
            wasIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            isVisible = true; UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            isVisible = false; UIApplication.shared.isIdleTimerDisabled = wasIdleTimerDisabled
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            UIApplication.shared.isIdleTimerDisabled = wasIdleTimerDisabled
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if isVisible { UIApplication.shared.isIdleTimerDisabled = true }
        }
        .task {
            await DebugIndoorEquipmentBenchmark().run()
            finished = true
        }
    }
}

@MainActor private final class DebugIndoorEquipmentBenchmark {
    private var pending: CheckedContinuation<EquipmentScanResponse, Error>?
    private var tasks: [Task<Void, Never>] = []
    private struct Report: Encodable {
        let modelIdentity: String
        let modelVariant: String?
        let availability: String
        let operatingSystem: String
        let elapsedMilliseconds: Double
        let completedWithinFiveSeconds: Bool
        let status: String
        let result: EquipmentScanResponse?
        let errorCategory: String?
        let localAudit: LocalEquipmentScanAudit?
    }
    func run() async {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let started = ContinuousClock.now
        let availability = OnDeviceEquipmentScanner.availability
        var result: EquipmentScanResponse?
        var failure: String?
        do {
            let jpeg = try await Task.detached {
                let data = try Data(contentsOf: directory.appendingPathComponent("indoor-equipment-benchmark.jpg"))
                return try EquipmentImageProcessor.jpeg(EquipmentImageProcessor.load(data), square: false)
            }.value
            result = try await boundedLocal(jpeg)
        } catch { failure = EquipmentScanCoordinator.category(error) }
        let elapsed = started.duration(to: .now)
        let milliseconds = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        let variant: String?
        if #available(iOS 27.0, *) { variant = SystemLanguageModel.default.variant.displayName } else { variant = nil }
        let report = Report(modelIdentity: "Apple FoundationModels SystemLanguageModel.default (on-device)", modelVariant: variant,
            availability: availability, operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            elapsedMilliseconds: milliseconds, completedWithinFiveSeconds: result != nil && milliseconds <= 5000,
            status: result != nil ? "success" : failure == EquipmentScanFailure.deadlineExceeded.rawValue ? "timeout" : "failure",
            result: result, errorCategory: failure, localAudit: await OnDeviceEquipmentScanner.shared.lastAudit)
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: directory.appendingPathComponent("indoor-equipment-benchmark-result.json"), options: .atomic)
        } catch { ActivityDiagnosticLog.error(.lifecycle, "indoor_equipment_benchmark_write_failed category=\(ActivityDiagnosticLog.errorCategory(error))") }
    }
    private func boundedLocal(_ jpeg: Data) async throws -> EquipmentScanResponse {
        try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            tasks.append(Task {
                do { self.finish(.success(try await OnDeviceEquipmentScanner.shared.scan(jpeg: jpeg, type: .treadmill))) }
                catch { self.finish(.failure(error)) }
            })
            tasks.append(Task {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                self.finish(.failure(EquipmentScanFailure.deadlineExceeded))
            })
        }
    }
    private func finish(_ result: Result<EquipmentScanResponse, Error>) {
        guard let pending else { return }
        self.pending = nil; tasks.forEach { $0.cancel() }; tasks.removeAll()
        pending.resume(with: result)
    }
}
#endif

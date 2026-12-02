import Foundation
import Combine
import HealthKit

@MainActor
final class HealthKitSync: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var statusMessage: String?

    private let store = HKHealthStore()

    func refresh(model: UsageModel) async {
        guard !isLoading else { return }
        guard HKHealthStore.isHealthDataAvailable(),
              let type = HKObjectType.quantityType(forIdentifier: .headphoneAudioExposure) else {
            statusMessage = "此设备无法读取 HealthKit 数据。"
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            try await store.requestAuthorization(toShare: nil, read: [type])
            let records = try await query(type)
            guard !records.isEmpty else {
                statusMessage = "没有读到耳机音频暴露记录。可能是 Health 中没有此类数据，或应用没有获得读取权限。"
                return
            }

            let (samples, sources) = makeUsageSamples(records)
            model.mergeHealthKit(samples, sources: sources)
            statusMessage = "已读取并合并 \(samples.count) 条耳机音频记录。"
        } catch {
            statusMessage = "读取失败：\(error.localizedDescription)"
        }
    }

    private func query(_ type: HKQuantityType) async throws -> [HKQuantitySample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: nil,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
            ) { _, results, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: results as? [HKQuantitySample] ?? [])
            }
            store.execute(query)
        }
    }

    private func makeUsageSamples(_ records: [HKQuantitySample]) -> (samples: [Sample], sources: [SourceInfo]) {
        var sources: [SourceInfo] = []
        var sourceIndexes: [String: Int] = [:]
        var samples: [Sample] = []
        let unit = HKUnit.decibelAWeightedSoundPressureLevel()

        for record in records {
            let sourceName = record.sourceRevision.source.name
            let deviceName = record.device?.name ?? ""
            let title = deviceName.isEmpty ? sourceName : "\(sourceName) / \(deviceName)"

            let sourceIndex: Int
            if let existing = sourceIndexes[title] {
                sourceIndex = existing
            } else {
                sourceIndex = sources.count
                sourceIndexes[title] = sourceIndex
                sources.append(SourceInfo(
                    id: sourceIndex,
                    source: sourceName,
                    deviceName: deviceName,
                    deviceRaw: ""
                ))
            }

            samples.append(Sample(
                start: record.startDate,
                end: record.endDate,
                level: record.quantity.doubleValue(for: unit),
                label: sourceIndex
            ))
        }

        return (samples, sources)
    }
}

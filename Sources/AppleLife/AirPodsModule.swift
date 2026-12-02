// AirPodsModule.swift
// AirPods 模块：复用 HealthKit / export.xml 共用的样本模型、分段和统计逻辑。
//
// HealthKit 数据由 HealthKitSync 查询并传给 UsageModel；export.xml 仍作为可选的历史补充来源。
// 入口是 AirPodsRootView，由 ContentView 创建并传入 UsageModel 和文件选择开关。
// 概览页右上角的齿轮进入「AirPods 数据」页（读取 HealthKit、导入 export.xml、文字筛选、两次间隔）。
// 依赖 Shared.swift 里的 Card、SectionCard、InfoRow、StatTile、EmptyState 和格式化函数。

import SwiftUI
import UniformTypeIdentifiers

// MARK: - 数据模型

struct Sample: Codable {
    let start: Date
    let end: Date
    let level: Double            // dBA
    let label: Int               // 指向 sources 数组：来源 / 设备
}

private struct UsageSampleKey: Hashable {
    let start: Date
    let end: Date
    let sourceTitle: String
}

struct ListeningSession: Identifiable {
    let start: Date
    let end: Date
    let averageLevel: Double     // dBA，按能量平均
    var duration: TimeInterval { end.timeIntervalSince(start) }
    var id: Date { start }
}

struct UsageStats {
    var totalDuration: TimeInterval = 0
    var sessionCount = 0
    var averageDuration: TimeInterval = 0
    var longestDuration: TimeInterval = 0
    var averageLevel: Double = 0
}

/// 柱状图里的一根柱子
struct ChartBar: Identifiable {
    let id: Int
    let start: Date             // 这根柱子所在的 天 / 周 / 月 的起点
    let seconds: TimeInterval
}

enum ChartUnit {
    case day, week, month
    
    var title: String {
        switch self {
        case .day: return "1 天"
        case .week: return "1 周"
        case .month: return "1 个月"
        }
    }
    
    var component: Calendar.Component {
        switch self {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        }
    }
}

struct ChartData {
    var bars: [ChartBar] = []
    var unit: ChartUnit = .day
    var first: Date?            // 第一次聆听的时间
    var last: Date?             // 最后一次聆听结束的时间
    
    func label(for bar: ChartBar) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: bar.start)
        let y = c.year ?? 0, m = c.month ?? 0, d = c.day ?? 0
        switch unit {
        case .day: return "\(y)年\(m)月\(d)日"
        case .week: return "\(y)年\(m)月\(d)日起一周"
        case .month: return "\(y)年\(m)月"
        }
    }
}

struct DeviceAttribute: Identifiable {
    let title: String
    let value: String
    var id: String { title }
}

/// 一个数据来源（来源名 + 设备名）
struct SourceInfo: Identifiable, Hashable, Codable {
    let id: Int
    let source: String
    let deviceName: String
    var deviceRaw: String        // export.xml 里 device 属性的原文
    
    var title: String {
        deviceName.isEmpty ? source : "\(source) / \(deviceName)"
    }
    
    private static let attributeTitles: [String: String] = [
        "name": "名称",
        "manufacturer": "制造商",
        "model": "型号",
        "hardware": "硬件版本",
        "software": "软件版本",
        "firmware": "固件版本",
        "localIdentifier": "本地标识",
        "UDIDHash": "UDID 哈希"
    ]
    
    /// 把 device 原文拆成「名称: 值」列表
    var attributes: [DeviceAttribute] {
        guard !deviceRaw.isEmpty else { return [] }
        var parts = deviceRaw.components(separatedBy: ", ")
        if let first = parts.first, first.hasPrefix("<") { parts.removeFirst() }
        
        var result: [DeviceAttribute] = []
        for part in parts {
            guard let colon = part.firstIndex(of: ":") else { continue }
            let key = part[..<colon].trimmingCharacters(in: .whitespaces)
            var value = part[part.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.hasSuffix(">") { value.removeLast() }
            if value.isEmpty { continue }
            result.append(DeviceAttribute(title: Self.attributeTitles[key] ?? key, value: value))
        }
        return result
    }
}

struct SourceRow: Identifiable {
    let info: SourceInfo
    let count: Int
    var id: Int { info.id }
}

struct SourceDetail {
    var sampleCount = 0
    var firstDate: Date?
    var lastDate: Date?
    var maxLevel = 0.0
    var stats = UsageStats()
    var recent: [ListeningSession] = []
}

enum ExportError: LocalizedError {
    case cannotOpen
    var errorDescription: String? { "无法打开这个文件" }
}

// MARK: - 解析 export.xml（流式读取，适合大文件）

final class ExportParser: NSObject, XMLParserDelegate {
    private var samples: [Sample] = []
    private var sources: [SourceInfo] = []
    private var sourceIndex: [String: Int] = [:]
    private let typeID = "HKQuantityTypeIdentifierHeadphoneAudioExposure"
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f
    }()
    
    /// 在后台线程调用。返回按开始时间排序的样本和来源列表。
    static func parse(url: URL) throws -> (samples: [Sample], sources: [SourceInfo]) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        
        guard let stream = InputStream(url: url) else { throw ExportError.cannotOpen }
        let delegate = ExportParser()
        let xml = XMLParser(stream: stream)
        xml.delegate = delegate
        guard xml.parse() else { throw xml.parserError ?? ExportError.cannotOpen }
        
        delegate.samples.sort { $0.start < $1.start }
        return (delegate.samples, delegate.sources)
    }
    
    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes a: [String: String] = [:]) {
        guard elementName == "Record", a["type"] == typeID,
              let start = a["startDate"].flatMap(formatter.date(from:)),
              let end = a["endDate"].flatMap(formatter.date(from:)),
              let value = a["value"].flatMap(Double.init) else { return }
        
        let source = a["sourceName"] ?? ""
        let raw = a["device"] ?? ""
        let device = Self.deviceName(raw)
        let title = device.isEmpty ? source : "\(source) / \(device)"
        
        let index: Int
        if let i = sourceIndex[title] {
            index = i
            // 保留文件里最后出现的设备信息（固件版本会随时间变化）
            if !raw.isEmpty { sources[i].deviceRaw = raw }
        } else {
            index = sources.count
            sources.append(SourceInfo(id: index, source: source, deviceName: device, deviceRaw: raw))
            sourceIndex[title] = index
        }
        samples.append(Sample(start: start, end: end, level: value, label: index))
    }
    
    /// 从 device 属性里取出 name:xxx 部分
    private static func deviceName(_ raw: String?) -> String {
        guard let raw = raw, let r = raw.range(of: "name:") else { return "" }
        let rest = raw[r.upperBound...]
        let stop = rest.firstIndex(where: { $0 == "," || $0 == ">" }) ?? rest.endIndex
        return rest[..<stop].trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - 统计

@MainActor
final class UsageModel: ObservableObject {
    private struct StoredUsage: Codable {
        var samples: [Sample]
        var sources: [SourceInfo]
        var loadedFile: String?
    }
    @Published var stats = UsageStats()
    @Published var sourceRows: [SourceRow] = []
    @Published var loadedFile: String?
    @Published var dataRevision = 0
    @Published var isLoading = false
    @Published var errorMessage: String?
    /// 每个设备的累计聆听时长（概览页设备条用），以及全部设备合并后的累计时长
    @Published var deviceTotals: [Int: TimeInterval] = [:]
    @Published var allTotal: TimeInterval = 0
    /// 当前范围的聆听柱状图数据
    @Published var chart = ChartData()
    
    /// 来源/设备名包含的文字，留空表示不按文字筛选
    @Published var match = "" { didSet { recompute() } }
    /// 两段声音间隔超过这么多分钟，就算新的一次
    @Published var gapMinutes = 3 { didSet { recompute(); recomputeTotals() } }
    /// 点选的设备（SourceInfo.id），为空表示不按设备筛选
    @Published var selected: Set<Int> = [] { didSet { recompute() } }
    
    /// 手动改的显示名称，按「来源 / 设备」原名保存在本机
    @Published var customNames: [String: String] = [:] {
        didSet {
            UserDefaults.standard.set(customNames, forKey: "customNames")
            if !match.isEmpty { recompute() }
        }
    }
    
    private var samples: [Sample] = []
    private var sources: [SourceInfo] = []

    /// 总览使用全部样本生成会话，避免设备筛选影响生命统计。
    func allSessions() -> [ListeningSession] {
        Self.buildSessions(samples, gap: TimeInterval(gapMinutes * 60))
    }

    /// 全部原始声音记录的时间范围；无记录时不制造范围。
    var dataRange: ClosedRange<Date>? {
        guard let first = samples.map(\.start).min(),
              let last = samples.map(\.end).max() else { return nil }
        return first...last
    }

    /// 清除导入数据，保留用户的筛选、间隔和名称偏好。
    func reset() {
        samples = []
        sources = []
        sourceRows = []
        loadedFile = nil
        dataRevision += 1
        isLoading = false
        errorMessage = nil
        recompute()
        recomputeTotals()
        LocalStore.delete(name: "usage")
    }
    
    init() {
        let defaults = UserDefaults.standard
        customNames = defaults.dictionary(forKey: "customNames") as? [String: String] ?? [:]
        defaults.removeObject(forKey: "notes")     // 旧版本的序列号/备注，已不再使用
        if let stored = LocalStore.load(StoredUsage.self, name: "usage") {
            samples = stored.samples
            sources = stored.sources
            loadedFile = stored.loadedFile
            rebuildSourceRows()
            recompute()
            recomputeTotals()
        }
    }
    
    /// 列表里显示的名字：优先用手动改的名称，没有就用文件里的原名
    func displayName(for info: SourceInfo) -> String {
        let name = (customNames[info.title] ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? info.title : name
    }
    
    /// 设备条和标题里用的短名称：优先用手动改的名称，其次设备名，最后是来源名
    func shortName(for info: SourceInfo) -> String {
        let custom = (customNames[info.title] ?? "").trimmingCharacters(in: .whitespaces)
        if !custom.isEmpty { return custom }
        return info.deviceName.isEmpty ? info.source : info.deviceName
    }
    
    /// 当前统计范围的文字说明
    var scopeText: String {
        var parts: [String] = []
        if selected.isEmpty {
            if match.isEmpty { return "全部设备" }
        } else if selected.count == 1, let info = sources.first(where: { selected.contains($0.id) }) {
            parts.append(shortName(for: info))
        } else {
            parts.append("已选 \(selected.count) 个设备")
        }
        if !match.isEmpty { parts.append("名称含“\(match)”") }
        return parts.joined(separator: "，")
    }
    
    func load(_ url: URL) {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try ExportParser.parse(url: url)
                }.value
                
                selected = []
                (samples, sources) = merge(parsed.samples, sources: parsed.sources)
                
                rebuildSourceRows()
                
                loadedFile = url.lastPathComponent
                dataRevision += 1
                recompute()
                recomputeTotals()
                LocalStore.save(StoredUsage(samples: samples, sources: sources, loadedFile: loadedFile), name: "usage")
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// HealthKit 与 export.xml 共用同一套样本、去重、分段和统计逻辑。
    func mergeHealthKit(_ incoming: [Sample], sources incomingSources: [SourceInfo]) {
        guard !incoming.isEmpty else { return }
        selected = []
        (samples, sources) = merge(incoming, sources: incomingSources)
        rebuildSourceRows()
        loadedFile = "HealthKit"
        dataRevision += 1
        recompute()
        recomputeTotals()
        LocalStore.save(StoredUsage(samples: samples, sources: sources, loadedFile: loadedFile), name: "usage")
    }

    /// 新导出可能包含旧记录；保留已有样本，并按来源名称重映射设备索引。
    private func merge(_ incoming: [Sample], sources incomingSources: [SourceInfo])
        -> (samples: [Sample], sources: [SourceInfo]) {
        var mergedSources = sources
        var indexByTitle = Dictionary(uniqueKeysWithValues:
            mergedSources.enumerated().map { ($0.element.title, $0.offset) })
        var remappedIndex: [Int: Int] = [:]

        for info in incomingSources {
            if let index = indexByTitle[info.title] {
                remappedIndex[info.id] = index
                if !info.deviceRaw.isEmpty {
                    mergedSources[index] = SourceInfo(id: index, source: info.source,
                                                      deviceName: info.deviceName, deviceRaw: info.deviceRaw)
                }
            } else {
                let index = mergedSources.count
                mergedSources.append(SourceInfo(id: index, source: info.source,
                                                deviceName: info.deviceName, deviceRaw: info.deviceRaw))
                indexByTitle[info.title] = index
                remappedIndex[info.id] = index
            }
        }

        var mergedSamples: [UsageSampleKey: Sample] = [:]
        for sample in samples where sources.indices.contains(sample.label) {
            let key = UsageSampleKey(start: sample.start, end: sample.end,
                                     sourceTitle: sources[sample.label].title)
            mergedSamples[key] = sample
        }
        for sample in incoming {
            guard let index = remappedIndex[sample.label], incomingSources.indices.contains(sample.label) else { continue }
            let key = UsageSampleKey(start: sample.start, end: sample.end,
                                     sourceTitle: incomingSources[sample.label].title)
            mergedSamples[key] = Sample(start: sample.start, end: sample.end,
                                        level: sample.level, label: index)
        }

        let result = mergedSamples.values.sorted {
            $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start
        }
        return (result, mergedSources)
    }

    private func rebuildSourceRows() {
        var counts = [Int](repeating: 0, count: sources.count)
        for sample in samples where counts.indices.contains(sample.label) { counts[sample.label] += 1 }
        sourceRows = zip(sources, counts).map { SourceRow(info: $0.0, count: $0.1) }
            .sorted { $0.count > $1.count }
    }
    
    /// 每个设备和全部设备各自的累计聆听时长（只和间隔设置有关，和筛选无关）
    private func recomputeTotals() {
        let gap = TimeInterval(gapMinutes * 60)
        var bySource = [[Sample]](repeating: [], count: sources.count)
        for s in samples { bySource[s.label].append(s) }
        
        var totals: [Int: TimeInterval] = [:]
        for (i, list) in bySource.enumerated() {
            totals[i] = Self.buildSessions(list, gap: gap).reduce(0) { $0 + $1.duration }
        }
        deviceTotals = totals
        allTotal = Self.buildSessions(samples, gap: gap).reduce(0) { $0 + $1.duration }
    }
    
    func toggle(_ id: Int) {
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
    }
    
    func recompute() {
        // 先算出允许的设备，再按设备过滤样本，比逐条比较文字快得多
        var allowed = Set(sources.indices.filter {
            match.isEmpty
            || sources[$0].title.localizedCaseInsensitiveContains(match)
            || displayName(for: sources[$0]).localizedCaseInsensitiveContains(match)
        })
        if !selected.isEmpty { allowed.formIntersection(selected) }
        
        let filtered = allowed.count == sources.count
        ? samples
        : samples.filter { allowed.contains($0.label) }
        let sessions = Self.buildSessions(filtered, gap: TimeInterval(gapMinutes * 60))
        stats = Self.summarize(sessions)
        chart = Self.makeChart(sessions)
    }
    
    /// 单个设备的详细统计（不受筛选影响，但使用当前的间隔设置）
    func detail(for index: Int) -> SourceDetail {
        let mine = samples.filter { $0.label == index }
        let sessions = Self.buildSessions(mine, gap: TimeInterval(gapMinutes * 60))
        
        var d = SourceDetail()
        d.sampleCount = mine.count
        d.firstDate = mine.first?.start
        d.lastDate = mine.map { $0.end }.max()
        d.maxLevel = mine.map { $0.level }.max() ?? 0
        d.stats = Self.summarize(sessions)
        d.recent = Array(sessions.suffix(10).reversed())
        return d
    }
    
    /// 把聆听记录按天 / 周 / 月汇总成柱子：跨度不超过 45 天按天，不超过 400 天按周，再长按月
    static func makeChart(_ sessions: [ListeningSession]) -> ChartData {
        guard let firstSession = sessions.first, let lastSession = sessions.last else { return ChartData() }
        let cal = Calendar.current
        
        let firstDay = cal.startOfDay(for: firstSession.start)
        let lastDay = cal.startOfDay(for: lastSession.start)
        let spanDays = (cal.dateComponents([.day], from: firstDay, to: lastDay).day ?? 0) + 1
        let unit: ChartUnit = spanDays <= 45 ? .day : (spanDays <= 400 ? .week : .month)
        
        func bucketStart(_ date: Date) -> Date {
            switch unit {
            case .day:
                return cal.startOfDay(for: date)
            case .week:
                return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
            case .month:
                return cal.dateInterval(of: .month, for: date)?.start ?? cal.startOfDay(for: date)
            }
        }
        
        var totals: [Date: TimeInterval] = [:]
        for s in sessions {
            totals[bucketStart(s.start), default: 0] += s.duration
        }
        
        var bars: [ChartBar] = []
        var cursor = bucketStart(firstSession.start)
        let lastBucket = bucketStart(lastSession.start)
        while cursor <= lastBucket && bars.count < 600 {
            bars.append(ChartBar(id: bars.count, start: cursor, seconds: totals[bucketStart(cursor)] ?? 0))
            guard let next = cal.date(byAdding: unit.component, value: 1, to: cursor) else { break }
            cursor = next
        }
        return ChartData(bars: bars, unit: unit, first: firstSession.start, last: lastSession.end)
    }
    
    /// samples 需已按开始时间排序
    static func buildSessions(_ samples: [Sample], gap: TimeInterval) -> [ListeningSession] {
        var result: [ListeningSession] = []
        var start: Date?
        var end: Date?
        var energy = 0.0         // Σ 10^(L/10) × 样本时长
        var weight = 0.0         // Σ 样本时长
        
        func flush() {
            if let s = start, let e = end, weight > 0 {
                result.append(ListeningSession(start: s, end: e,
                                               averageLevel: 10 * log10(energy / weight)))
            }
            start = nil; end = nil; energy = 0; weight = 0
        }
        
        for s in samples {
            if let currentEnd = end, s.start.timeIntervalSince(currentEnd) > gap {
                flush()
            }
            let d = max(s.end.timeIntervalSince(s.start), 0.001)
            if start == nil { start = s.start }
            end = max(end ?? s.end, s.end)
            energy += pow(10, s.level / 10) * d
            weight += d
        }
        flush()
        return result
    }
    
    static func summarize(_ sessions: [ListeningSession]) -> UsageStats {
        let total = sessions.reduce(0) { $0 + $1.duration }
        guard !sessions.isEmpty, total > 0 else { return UsageStats() }
        let energy = sessions.reduce(0.0) { $0 + pow(10, $1.averageLevel / 10) * $1.duration }
        return UsageStats(
            totalDuration: total,
            sessionCount: sessions.count,
            averageDuration: total / Double(sessions.count),
            longestDuration: sessions.map { $0.duration }.max() ?? 0,
            averageLevel: 10 * log10(energy / total)
        )
    }
}

/// 小柱状图：点某根柱子可以高亮它
struct MiniBarChart: View {
    let bars: [ChartBar]
    @Binding var pickedID: Int?
    
    var body: some View {
        let maxValue = max(bars.map { $0.seconds }.max() ?? 0, 1)
        
        HStack(alignment: .bottom, spacing: bars.count > 40 ? 1 : 3) {
            ForEach(bars) { bar in
                let isPicked = bar.id == pickedID
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white.opacity(isPicked ? 1 : (bar.seconds > 0 ? 0.6 : 0.2)))
                    .frame(height: max(CGFloat(bar.seconds / maxValue) * 72, bar.seconds > 0 ? 4 : 2))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                    .onTapGesture { pickedID = isPicked ? nil : bar.id }
            }
        }
        .frame(height: 72)
    }
}

/// 顶部大卡片：累计聆听时长 + 柱状图
struct HeroCard: View {
    let duration: TimeInterval
    let scope: String
    let chart: ChartData
    
    @State private var pickedID: Int?
    
    private func caption(_ picked: ChartBar?) -> String {
        if let p = picked {
            return "\(chart.label(for: p))：\(formatDuration(p.seconds))"
        }
        return "每根柱表示 \(chart.unit.title)的聆听时长，点柱子查看"
    }
    
    var body: some View {
        let totalMinutes = Int(duration / 60)
        let picked = chart.bars.first { $0.id == pickedID }
        
        VStack(alignment: .leading, spacing: 10) {
            Label("累计聆听时长", systemImage: "headphones")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.85))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(totalMinutes / 60)")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                Text("小时")
                    .font(.title3.weight(.semibold))
                    .padding(.trailing, 6)
                Text("\(totalMinutes % 60)")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                Text("分钟")
                    .font(.title3.weight(.semibold))
            }
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            
            if !chart.bars.isEmpty {
                MiniBarChart(bars: chart.bars, pickedID: $pickedID)
                    .padding(.top, 4)
                Text(caption(picked))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.8))
            }
            
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(scope)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let first = chart.first, let last = chart.last {
                    Text("\(formatDay(first)) 到 \(formatDay(last))")
                        .font(.caption2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .foregroundStyle(Color.white.opacity(0.85))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color.indigo, Color.blue],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }
}

// MARK: - 概览页

/// 概览页顶部设备条里的一个胶囊
struct DeviceChip: View {
    let icon: String
    let title: String
    let subtitle: String
    let isOn: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .opacity(0.8)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                        in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct AirPodsOverviewView: View {
    @ObservedObject var model: UsageModel
    @Binding var showPicker: Bool
    
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    
    /// 只选了一个设备时，返回这个设备
    private var currentRow: SourceRow? {
        guard model.selected.count == 1, let id = model.selected.first else { return nil }
        return model.sourceRows.first { $0.id == id }
    }
    
    private func icon(for row: SourceRow) -> String {
        row.info.title.localizedCaseInsensitiveContains("AirPods") ? "airpodspro" : "headphones"
    }
    
    /// 顶部设备条：全部设备 + 每个设备，可左右滑动
    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                DeviceChip(icon: "square.grid.2x2.fill",
                           title: "全部设备",
                           subtitle: formatDuration(model.allTotal),
                           isOn: model.selected.isEmpty) {
                    model.selected = []
                }
                
                ForEach(model.sourceRows) { row in
                    DeviceChip(icon: icon(for: row),
                               title: model.shortName(for: row.info),
                               subtitle: formatDuration(model.deviceTotals[row.id] ?? 0),
                               isOn: model.selected == [row.id]) {
                        model.selected = [row.id]
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }
    
    var body: some View {
        NavigationView {
            ScrollView {
                if model.loadedFile == nil {
                    EmptyState(icon: "headphones",
                               title: "还没有数据",
                               message: "首次打开时会请求读取 HealthKit 的耳机音频记录。未同步到记录时，可在右上角的数据页导入健康 App 的 export.xml。",
                               buttonTitle: "导入 export.xml") {
                        showPicker = true
                    }
                } else {
                    VStack(spacing: 16) {
                        chipBar
                        
                        VStack(spacing: 16) {
                            HeroCard(duration: model.stats.totalDuration,
                                     scope: model.scopeText,
                                     chart: model.chart)
                            .id(model.scopeText)
                            
                            LazyVGrid(columns: columns, spacing: 12) {
                                StatTile(icon: "arrow.triangle.2.circlepath", title: "聆听次数",
                                         value: "\(model.stats.sessionCount) 次", tint: .teal)
                                StatTile(icon: "timer", title: "平均每次",
                                         value: formatDuration(model.stats.averageDuration), tint: .orange)
                                StatTile(icon: "hourglass", title: "最长一次",
                                         value: formatDuration(model.stats.longestDuration), tint: .pink)
                                StatTile(icon: "speaker.wave.2.fill", title: "平均音量",
                                         value: formatLevel(model.stats.averageLevel),
                                         tint: levelColor(model.stats.averageLevel))
                            }
                            
                            if let row = currentRow {
                                NavigationLink {
                                    SourceDetailView(model: model, info: row.info)
                                } label: {
                                    Card {
                                        HStack(spacing: 10) {
                                            Image(systemName: "list.bullet.rectangle")
                                                .foregroundStyle(Color.accentColor)
                                            Text("查看 \(model.shortName(for: row.info)) 的详细数据")
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.footnote.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            
                            Text("上方设备条可左右滑动：「全部设备」是所有设备合并后的累计数据，点其他设备就显示它自己的记录。柱状图会根据时间跨度自动按天、按周或按月汇总。「次数」按声音间隔超过 \(model.gapMinutes) 分钟划分，可在「数据」页调整。音量颜色仅作参考：70 以下绿色，70–80 橙色，80 以上红色。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }
                        .padding(.horizontal, 16)
                        .contentWidth()
                    }
                    .padding(.vertical, 16)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("耳机使用统计")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        AirPodsDataView(model: model, showPicker: $showPicker)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        }
    }
}

// MARK: - 设备详情页

struct SourceDetailView: View {
    @ObservedObject var model: UsageModel
    let info: SourceInfo
    
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    
    private var pageTitle: String {
        let custom = (model.customNames[info.title] ?? "").trimmingCharacters(in: .whitespaces)
        if !custom.isEmpty { return custom }
        return info.deviceName.isEmpty ? info.source : info.deviceName
    }
    
    var body: some View {
        let d = model.detail(for: info.id)
        
        ScrollView {
            VStack(spacing: 18) {
                SectionCard("显示名称") {
                    TextField("例如 AirPods Pro 3", text: Binding(
                        get: { model.customNames[info.title] ?? "" },
                        set: { model.customNames[info.title] = $0 }
                    ))
                    Text("只改这里显示的名称，不会改动健康数据，保存在本机。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                VStack(alignment: .leading, spacing: 10) {
                    Text("统计（间隔 \(model.gapMinutes) 分钟）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                    LazyVGrid(columns: columns, spacing: 12) {
                        StatTile(icon: "clock.fill", title: "累计聆听时长",
                                 value: formatDuration(d.stats.totalDuration), tint: .indigo)
                        StatTile(icon: "arrow.triangle.2.circlepath", title: "聆听次数",
                                 value: "\(d.stats.sessionCount) 次", tint: .teal)
                        StatTile(icon: "timer", title: "平均每次",
                                 value: formatDuration(d.stats.averageDuration), tint: .orange)
                        StatTile(icon: "hourglass", title: "最长一次",
                                 value: formatDuration(d.stats.longestDuration), tint: .pink)
                        StatTile(icon: "speaker.wave.2.fill", title: "平均音量",
                                 value: formatLevel(d.stats.averageLevel),
                                 tint: levelColor(d.stats.averageLevel))
                        StatTile(icon: "speaker.wave.3.fill", title: "最高音量",
                                 value: formatLevel(d.maxLevel), tint: levelColor(d.maxLevel))
                    }
                }
                
                SectionCard("记录范围") {
                    InfoRow(title: "样本条数", value: "\(d.sampleCount)")
                    if let first = d.firstDate {
                        InfoRow(title: "最早记录",
                                value: first.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let last = d.lastDate {
                        InfoRow(title: "最近记录",
                                value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                
                SectionCard("设备信息") {
                    InfoRow(title: "来源", value: info.source)
                    InfoRow(title: "原始名称", value: info.title)
                    if info.attributes.isEmpty {
                        Text("文件里没有这个来源的设备信息")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(info.attributes) { item in
                            InfoRow(title: item.title, value: item.value)
                        }
                    }
                }
                
                SectionCard("最近几次聆听") {
                    if d.recent.isEmpty {
                        Text("没有记录")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(d.recent) { s in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(levelColor(s.averageLevel))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.start.formatted(date: .abbreviated, time: .shortened))
                                Text(formatLevel(s.averageLevel))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(formatDuration(s.duration))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                
            }
            .padding(16)
            .contentWidth()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(pageTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 数据页

struct AirPodsDataView: View {
    @ObservedObject var model: UsageModel
    @Binding var showPicker: Bool
    @EnvironmentObject private var healthKit: HealthKitSync
    
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                SectionCard("读取健康数据") {
                    Text("授权后直接读取本机健康数据库中的耳机音频暴露记录。若健康数据已通过同一 Apple 账户同步到这台设备，也会一并读取。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await healthKit.refresh(model: model) }
                    } label: {
                        Label(healthKit.isLoading ? "读取中…" : "授权并更新", systemImage: "heart.text.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(healthKit.isLoading)
                    if let status = healthKit.statusMessage {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text("只读取耳机音频暴露，不会写入或上传健康数据。聆听次数和时长依据记录间隔推算，并非精确佩戴时间。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                SectionCard("健康数据文件") {
                    Button {
                        showPicker = true
                    } label: {
                        Label(model.loadedFile == nil ? "选择 export.xml" : "重新选择文件",
                              systemImage: "doc.badge.plus")
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    
                    if model.isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("读取中，文件大时需要几分钟，请保持 App 在前台")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let file = model.loadedFile {
                        Label("已读取：\(file)", systemImage: "checkmark.seal.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                    if let message = model.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                
                if model.loadedFile != nil {
                    SectionCard("筛选与分段") {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("名称包含（如 AirPods，可留空）", text: $model.match)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        Stepper("两次间隔：\(model.gapMinutes) 分钟",
                                value: $model.gapMinutes, in: 1...60)
                        Text("文字和概览页设备条里选中的设备会同时生效；都留空就统计全部。两段声音间隔超过设定的分钟数，就算新的一次聆听。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                
                SectionCard("如何导出") {
                    Text("健康 App → 右上角头像 → 导出所有健康数据，解压后选择里面的 export.xml（中文系统里文件名可能是「导出.xml」，解压时可能显示成乱码）。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .contentWidth()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("AirPods 数据")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 模块入口

struct AirPodsRootView: View {
    @ObservedObject var model: UsageModel
    @Binding var showPicker: Bool
    
    var body: some View {
        AirPodsOverviewView(model: model, showPicker: $showPicker)
    }
}


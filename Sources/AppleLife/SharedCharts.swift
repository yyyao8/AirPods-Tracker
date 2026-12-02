// SharedCharts.swift
// 各模块共用的图表组件和日期格式化函数（柱状图、范围图、折线图、渐变大卡片等）。
// 放在这里，是为了让健康、电池、总览等模块互相独立，只依赖 Shared / SharedCharts。

import SwiftUI

// MARK: - 日期格式化

func formatMD(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.month, .day], from: date)
    return "\(c.month ?? 0)月\(c.day ?? 0)日"
}

func formatClock(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
}

func formatMinutesOfDay(_ minutes: Double) -> String {
    let m = Int(minutes.rounded()) % 1440
    return String(format: "%02d:%02d", m / 60, m % 60)
}

func minutesOfDay(_ date: Date) -> Double {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
}

// MARK: - 图表组件

struct BarSegment {
    let value: Double
    let color: Color
}

struct StackedColumn: Identifiable {
    let id: Int
    let segments: [BarSegment]          // 从上到下
    var total: Double { segments.reduce(0) { $0 + $1.value } }
}

/// 堆叠柱状图：点某根柱子高亮它
struct StackedBarChart: View {
    let columns: [StackedColumn]
    @Binding var pickedID: Int?
    var height: CGFloat = 110

    var body: some View {
        let maxTotal = Swift.max(columns.map { $0.total }.max() ?? 0, 1)

        HStack(alignment: .bottom, spacing: columns.count > 40 ? 1 : 3) {
            ForEach(columns) { col in
                let isPicked = col.id == pickedID
                VStack(spacing: 0) {
                    if col.total <= 0 {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.25))
                            .frame(height: 2)
                    } else {
                        ForEach(0..<col.segments.count, id: \.self) { i in
                            Rectangle()
                                .fill(col.segments[i].color)
                                .frame(height: CGFloat(col.segments[i].value / maxTotal) * height)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                .opacity(pickedID == nil || isPicked ? 1 : 0.4)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .contentShape(Rectangle())
                .onTapGesture { pickedID = isPicked ? nil : col.id }
            }
        }
        .frame(height: height)
    }
}

struct RangeColumn: Identifiable {
    let id: Int
    let low: Double?
    let high: Double?
}

/// 每天一根「最低到最高」的胶囊
struct RangeChart: View {
    let columns: [RangeColumn]
    let tint: Color
    @Binding var pickedID: Int?
    var height: CGFloat = 120

    var body: some View {
        let lows = columns.compactMap { $0.low }
        let highs = columns.compactMap { $0.high }
        let axisLow = (lows.min() ?? 0) - 2
        let axisHigh = (highs.max() ?? 1) + 2
        let span = Swift.max(axisHigh - axisLow, 1)

        HStack(alignment: .bottom, spacing: columns.count > 40 ? 1 : 3) {
            ForEach(columns) { col in
                let isPicked = col.id == pickedID
                ZStack(alignment: .bottom) {
                    Color.clear
                    if let lo = col.low, let hi = col.high {
                        Capsule()
                            .fill(tint.opacity(pickedID == nil || isPicked ? 0.9 : 0.35))
                            .frame(height: Swift.max(CGFloat((hi - lo) / span) * height, 4))
                            .frame(maxWidth: 14)
                            .offset(y: -CGFloat((lo - axisLow) / span) * height)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .contentShape(Rectangle())
                .onTapGesture { pickedID = isPicked ? nil : col.id }
            }
        }
        .frame(height: height)
    }
}

/// 折线图：缺数据的天断开
struct LineChartView: View {
    let values: [Double?]
    let tint: Color
    var height: CGFloat = 90

    var body: some View {
        let nums = values.compactMap { $0 }
        let lo = nums.min() ?? 0
        let hi = nums.max() ?? 1
        let span = Swift.max(hi - lo, 1)
        let n = CGFloat(Swift.max(values.count - 1, 1))

        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height - 8
            let pts: [CGPoint?] = values.indices.map { i -> CGPoint? in
                guard let v = values[i] else { return nil }
                return CGPoint(x: w * CGFloat(i) / n, y: 4 + h * (1 - CGFloat((v - lo) / span)))
            }

            ZStack {
                Path { path in
                    var drawing = false
                    for p in pts {
                        guard let p = p else { drawing = false; continue }
                        if drawing {
                            path.addLine(to: p)
                        } else {
                            path.move(to: p)
                            drawing = true
                        }
                    }
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                if pts.count <= 60 {
                    ForEach(0..<pts.count, id: \.self) { i in
                        if let p = pts[i] {
                            Circle()
                                .fill(tint)
                                .frame(width: 5, height: 5)
                                .position(x: p.x, y: p.y)
                        }
                    }
                }
            }
        }
        .frame(height: height)
    }
}

struct HeroPart {
    let number: String
    let unit: String
}

func durationParts(_ seconds: TimeInterval) -> [HeroPart] {
    let minutes = Int(seconds / 60)
    let h = minutes / 60
    let m = minutes % 60
    if h > 0 {
        return [HeroPart(number: "\(h)", unit: "小时"), HeroPart(number: "\(m)", unit: "分钟")]
    }
    return [HeroPart(number: "\(m)", unit: "分钟")]
}

/// 渐变大卡片：标题 + 大号数字 + 底部说明
struct GradientHero: View {
    let title: String
    let icon: String
    let colors: [Color]
    let parts: [HeroPart]
    let subtitle: String
    let trailing: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.85))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                ForEach(parts.indices, id: \.self) { i in
                    Text(parts[i].number)
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                    Text(parts[i].unit)
                        .font(.title3.weight(.semibold))
                        .padding(.trailing, 6)
                }
            }
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(subtitle)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(trailing)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(Color.white.opacity(0.85))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }
}

struct EmptySection: View {
    let icon: String
    let text: String

    var body: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// 图表下方的起止日期
struct AxisDates: View {
    let first: Date?
    let last: Date?

    var body: some View {
        HStack {
            Text(first.map { formatDay($0) } ?? "")
            Spacer()
            Text(last.map { formatDay($0) } ?? "")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

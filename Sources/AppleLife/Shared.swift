// Shared.swift
// 各模块共用的格式化函数、卡片组件和底部菜单栏。

import SwiftUI

// MARK: - 格式化

func formatDuration(_ interval: TimeInterval) -> String {
    let minutes = Int(interval / 60)
    let h = minutes / 60
    let m = minutes % 60
    return h > 0 ? "\(h) 小时 \(m) 分" : "\(m) 分钟"
}

func formatLevel(_ db: Double) -> String {
    db.isFinite && db > 0 ? String(format: "%.1f dBA", db) : "—"
}

/// 音量颜色：70 以下绿色，70–80 橙色，80 以上红色（仅作直观参考）
func levelColor(_ db: Double) -> Color {
    if !db.isFinite || db <= 0 { return .gray }
    if db >= 80 { return .red }
    if db >= 70 { return .orange }
    return .green
}

// MARK: - 通用小组件

extension View {
    /// iPad 上限制内容宽度并居中
    func contentWidth() -> some View {
        self.frame(maxWidth: 720).frame(maxWidth: .infinity)
    }
}

/// 圆角卡片
struct Card<Content: View>: View {
    let content: Content
    
    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }
    
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 带小标题的卡片，内容纵向排列
struct SectionCard<Content: View>: View {
    let title: String
    let content: Content
    
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
            }
        }
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// 带图标的数字小卡片
struct StatTile: View {
    let icon: String
    let title: String
    let value: String
    let tint: Color
    
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.15), in: Circle())
                Text(value)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

func formatDay(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return "\(c.year ?? 0)年\(c.month ?? 0)月\(c.day ?? 0)日"
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    let buttonTitle: String
    let action: () -> Void
    
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text(title)
                .font(.title3.bold())
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(buttonTitle, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(.top, 80)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 底部菜单栏

struct BottomBar: View {
    @Binding var selection: Int
    
    private let items: [(icon: String, title: String)] = [
        ("airpodspro", "AirPods"),
        ("heart.fill", "健康"),
        ("bolt.fill", "电池"),
        ("chart.xyaxis.line", "仪表盘")
    ]
    
    var body: some View {
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { i in
                let isOn = selection == i
                Button {
                    selection = i
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: items[i].icon)
                            .font(.system(size: 20, weight: .semibold))
                        Text(items[i].title)
                            .font(.caption2.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                    .background(isOn ? Color.accentColor.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: - 占位页（模块还没做时用）

struct PlaceholderView: View {
    let title: String
    let icon: String
    let message: String
    
    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 44))
                    .foregroundStyle(Color.accentColor)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
        }
    }
}


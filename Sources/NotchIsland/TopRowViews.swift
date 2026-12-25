import SwiftUI
import AppKit

// Pieces of the island's top row: tab buttons, CPU/RAM and the battery.

/// One tab button in the top row.
struct TabButton: View {
    let tab: IslandTab
    let selected: Bool
    let focusRunning: Bool
    let focusColor: Color
    var tint: Color? = nil
    let select: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let color = tab == .focus && focusRunning ? focusColor : (tint ?? theme.text)
        Button(action: select) {
            Image(systemName: TopItem(rawValue: tab.rawValue)?.icon ?? "circle")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(selected && theme.neon ? (theme.aura.dropFirst().first ?? .blue).ink : color)
                .opacity(selected ? 1 : (tint == nil ? 0.45 : 0.7))
                .frame(width: 21, height: 20)
                .background {
                    if selected && theme.neon {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.light)
                            .shadow(color: (theme.aura.dropFirst().first ?? .clear).opacity(0.9), radius: 5)
                    } else {
                        Capsule().fill(selected ? color.opacity(0.18) : .clear)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle())
        .help(TopItem(rawValue: tab.rawValue)?.title ?? "")
        .accessibilityLabel(TopItem(rawValue: tab.rawValue)?.title ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Macustomize's own CPU and memory use (left of the battery).
struct StatsBadge: View {
    @EnvironmentObject var stats: ProcessStats
    var tint: Color? = nil
    private var label: AnyShapeStyle { tint.map { AnyShapeStyle($0.opacity(0.6)) } ?? AnyShapeStyle(.tertiary) }
    private var value: AnyShapeStyle { tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary) }

    var body: some View {
        // labels dim, numbers brighter, both lines lined up
        Grid(alignment: .leading, horizontalSpacing: 3, verticalSpacing: 0) {
            GridRow {
                Text("CPU").foregroundStyle(label)
                Text(String(format: "%.1f%%", stats.cpu)).foregroundStyle(value)
            }
            GridRow {
                Text("RAM").foregroundStyle(label)
                Text(String(format: "%.0f MB", stats.memoryMB)).foregroundStyle(value)
            }
        }
        .font(.system(size: 7.5, weight: .semibold).monospacedDigit())
        .fixedSize()

        .help("How much CPU and memory Macustomize itself is using")
        .accessibilityElement(children: .combine)
    }
}

struct BatteryBadge: View {
    @ObservedObject var battery: BatteryMonitor
    var tint: Color? = nil


    var body: some View {
        // The percentage sits inside the battery, cut out of the fill (like on iPhone).
        let level = max(0, min(100, battery.level))
        let fill: Color = battery.isCharging || battery.isPluggedIn ? .green : (level <= 20 ? .red : (tint ?? .white))
        HStack(spacing: 1) {
            ZStack {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(.white.opacity(0.32))
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(fill)
                        .frame(width: max(3, g.size.width * CGFloat(level) / 100))
                }
                HStack(spacing: 0) {
                    if battery.isCharging { Image(systemName: "bolt.fill").font(.system(size: 8, weight: .heavy)) }
                    Text("\(level)").font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                }
                .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: 32, height: 15)
            // the little cap on the end
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(.white.opacity(0.4))
                .frame(width: 2, height: 5.5)
        }
        .help("Battery \(level)%\(battery.isCharging ? ", charging" : "")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(level) percent\(battery.isCharging ? ", charging" : "")")
    }
}

import SwiftUI

struct SpoolRow: View {
    let spool: FilamentSpoolModel
    let slotName: String?

    private var progress: Double {
        guard spool.nominalWeightMG > 0 else { return 0 }
        return min(max(Double(spool.remainingWeightMG) / Double(spool.nominalWeightMG), 0), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: spool.colorHex))
                .frame(width: 34, height: 34)
                .opacity(spool.status == .empty ? 0.45 : 1)
                .overlay(Circle().stroke(.secondary.opacity(0.25)))
                .accessibilityLabel("颜色：\(spool.colorName)")

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(spool.brand)
                        .font(.headline)
                    if !spool.productLine.isEmpty {
                        Text(spool.productLine)
                            .foregroundStyle(.secondary)
                    }
                    if spool.status == .empty {
                        Text("已耗尽")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.secondary.opacity(0.16), in: Capsule())
                    } else if let slotName {
                        Text(slotName)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.green.opacity(0.16), in: Capsule())
                    }
                }
                Text("\(spool.materialType.rawValue) · \(spool.colorName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack {
                    ProgressView(value: progress)
                    Text("\(DecimalFormatting.plainString(spool.remainingWeightG)) g")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("剩余 \(DecimalFormatting.plainString(spool.remainingWeightG)) 克，百分之 \(Int(progress * 100))")
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let red: Double
        let green: Double
        let blue: Double
        switch cleaned.count {
        case 3:
            red = Double((value >> 8) * 17) / 255
            green = Double((value >> 4 & 0xF) * 17) / 255
            blue = Double((value & 0xF) * 17) / 255
        default:
            red = Double(value >> 16 & 0xFF) / 255
            green = Double(value >> 8 & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
        }
        self.init(red: red, green: green, blue: blue)
    }
}


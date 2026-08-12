struct FilamentColorPreset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let hex: String

    static let classic: [FilamentColorPreset] = [
        .init(id: "black", name: "黑色", hex: "#111111"),
        .init(id: "white", name: "白色", hex: "#F5F5F5"),
        .init(id: "gray", name: "灰色", hex: "#808080"),
        .init(id: "red", name: "红色", hex: "#E53935"),
        .init(id: "orange", name: "橙色", hex: "#FB8C00"),
        .init(id: "yellow", name: "黄色", hex: "#FDD835"),
        .init(id: "green", name: "绿色", hex: "#43A047"),
        .init(id: "blue", name: "蓝色", hex: "#1E88E5"),
        .init(id: "purple", name: "紫色", hex: "#8E24AA"),
        .init(id: "pink", name: "粉色", hex: "#EC407A"),
        .init(id: "brown", name: "棕色", hex: "#795548"),
        .init(id: "natural", name: "自然色", hex: "#E8DCC2"),
        .init(id: "transparent", name: "透明", hex: "#DDE7EE")
    ]

    static let defaultPreset = classic[0]
}

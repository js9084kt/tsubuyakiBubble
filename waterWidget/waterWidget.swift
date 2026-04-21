import WidgetKit
import SwiftUI
import UIKit

private let appGroupID = "group.com.appricot.bubblesns"

private enum WKey {
    static let backgroundFile = "widget_backgroundFile"
    static let refreshToken = "widget_refreshToken"
    static let backgroundData = "widget_backgroundData"
    static let latestBubble = "widget_latestBubble"
}

private struct WidgetSharedPayload: Codable {
    let message: String?
    let timestamp: Date?
    let colorName: String?
    let shapeType: String?
    let tailLeft: Bool?
    let backgroundTheme: String?
    let backgroundRawType: String?
    let backgroundCase: String?
    let refreshToken: TimeInterval
    let backgroundFile: String
}

struct WidgetBubbleData: Codable {
    let message: String
    let timestamp: Date
    let colorName: String
    let shapeType: String
    let tailLeft: Bool?
}

struct BackgroundMirrorEntry: TimelineEntry {
    let date: Date
    let backgroundFile: String?
    let backgroundTheme: String?
    let backgroundRawType: String?
    let backgroundCase: String?
    let refreshToken: TimeInterval
    let latestBubble: WidgetBubbleData?
}

struct BackgroundMirrorProvider: TimelineProvider {
    func placeholder(in context: Context) -> BackgroundMirrorEntry {
        .init(
            date: Date(),
            backgroundFile: nil,
            backgroundTheme: nil,
            backgroundRawType: nil,
            backgroundCase: nil,
            refreshToken: Date().timeIntervalSince1970,
            latestBubble: WidgetBubbleData(
                message: "まだ浮かんでない",
                timestamp: Date(),
                colorName: "スカイブルー",
                shapeType: "glossyBubble",
                tailLeft: true
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (BackgroundMirrorEntry) -> Void) {
        completion(loadEntry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BackgroundMirrorEntry>) -> Void) {
        let now = Date()
        var entries: [BackgroundMirrorEntry] = [loadEntry(at: now)]

        // 時間帯切り替えに合わせて次エントリを作る（アプリ未起動でも背景を自動更新）
        var cursor = now
        for _ in 0..<4 {
            let next = nextPhaseBoundary(after: cursor)
            entries.append(loadEntry(at: next))
            cursor = next
        }

        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func loadEntry(at date: Date) -> BackgroundMirrorEntry {
        // 常にディスクから最新状態を読み込む
        let defaults = UserDefaults(suiteName: appGroupID)
        defaults?.synchronize()
        let bubble = loadLatestBubble(defaults: defaults, fallbackDate: date)

        if let payload = loadSharedPayload() {
            return .init(
                date: date,
                backgroundFile: payload.backgroundFile.isEmpty ? nil : payload.backgroundFile,
                backgroundTheme: payload.backgroundTheme,
                backgroundRawType: payload.backgroundRawType,
                backgroundCase: payload.backgroundCase,
                refreshToken: payload.refreshToken == 0 ? date.timeIntervalSince1970 : payload.refreshToken,
                latestBubble: bubble
            )
        }
        let file = defaults?.string(forKey: WKey.backgroundFile)
        let theme = defaults?.string(forKey: "widget_backgroundType")
        let rawType = defaults?.string(forKey: "widget_backgroundRawType")
        let caseName = defaults?.string(forKey: "widget_backgroundCase")
        let token = defaults?.double(forKey: WKey.refreshToken) ?? date.timeIntervalSince1970
        return .init(
            date: date,
            backgroundFile: file,
            backgroundTheme: theme,
            backgroundRawType: rawType,
            backgroundCase: caseName,
            refreshToken: token,
            latestBubble: bubble
        )
    }
}

private func loadLatestBubble(defaults: UserDefaults?, fallbackDate: Date) -> WidgetBubbleData? {
    if let data = defaults?.data(forKey: WKey.latestBubble),
       let decoded = try? JSONDecoder().decode(WidgetBubbleData.self, from: data),
       !decoded.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return decoded
    }
    if let payload = loadSharedPayload(),
       let message = payload.message?.trimmingCharacters(in: .whitespacesAndNewlines),
       !message.isEmpty {
        return WidgetBubbleData(
            message: message,
            timestamp: payload.timestamp ?? fallbackDate,
            colorName: payload.colorName ?? "スカイブルー",
            shapeType: payload.shapeType ?? "glossyBubble",
            tailLeft: payload.tailLeft
        )
    }
    return nil
}

private func loadSharedPayload() -> WidgetSharedPayload? {
    guard let containerURL = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroupID
    ) else { return nil }
    let url = containerURL.appendingPathComponent("widget_payload.json")
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(WidgetSharedPayload.self, from: data)
}

private func loadBackgroundImage(entry: BackgroundMirrorEntry) -> UIImage? {
    let defaults = UserDefaults(suiteName: appGroupID)
    defaults?.synchronize()

    if let containerURL = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroupID
    ) {
        // 最新反映を優先: payload -> defaults -> current -> entry -> token -> legacy
        if let payload = loadSharedPayload(), !payload.backgroundFile.isEmpty {
            let url = containerURL.appendingPathComponent(payload.backgroundFile)
            if let image = UIImage(contentsOfFile: url.path) { return normalizedWidgetImage(image) }
        }

        if let latestFile = defaults?.string(forKey: WKey.backgroundFile), !latestFile.isEmpty {
            let url = containerURL.appendingPathComponent(latestFile)
            if let image = UIImage(contentsOfFile: url.path) { return normalizedWidgetImage(image) }
        }

        let currentFile = containerURL.appendingPathComponent("widget_bg_current.jpg")
        if let image = UIImage(contentsOfFile: currentFile.path) { return normalizedWidgetImage(image) }

        if let fileName = entry.backgroundFile, !fileName.isEmpty {
            let url = containerURL.appendingPathComponent(fileName)
            if let image = UIImage(contentsOfFile: url.path) { return normalizedWidgetImage(image) }
        }

        let latestToken = defaults?.double(forKey: WKey.refreshToken) ?? entry.refreshToken
        let tokenFile = containerURL.appendingPathComponent("widget_bg_\(Int(latestToken * 1000)).jpg")
        if let image = UIImage(contentsOfFile: tokenFile.path) { return normalizedWidgetImage(image) }

        let legacyFile = containerURL.appendingPathComponent("widget_bg.jpg")
        if let image = UIImage(contentsOfFile: legacyFile.path) { return normalizedWidgetImage(image) }
    }

    // 共有ファイルが見つからない場合だけテーマ画像にフォールバック
    if let dynamic = loadTimeBasedThemeImage(entry: entry) {
        return normalizedWidgetImage(dynamic)
    }

    // App Groupコンテナが使えない場合の最終フォールバック
    if let data = defaults?.data(forKey: WKey.backgroundData), let image = UIImage(data: data) {
        return normalizedWidgetImage(image)
    }

    return nil
}

private enum WidgetDayPhase {
    case morning
    case daytime
    case evening
    case night
}

private func phaseSuffix(_ phase: WidgetDayPhase) -> String {
    switch phase {
    case .morning: return "morning"
    case .daytime: return "day"
    case .evening: return "evening"
    case .night: return "night"
    }
}

private func phase(at date: Date) -> WidgetDayPhase {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    let hour = cal.component(.hour, from: date)
    let minute = cal.component(.minute, from: date)
    let minutes = hour * 60 + minute

    switch minutes {
    case (5 * 60)..<(10 * 60): return .morning
    case (10 * 60)..<(16 * 60): return .daytime
    case (16 * 60)..<(19 * 60): return .evening
    default: return .night
    }
}

private func nextPhaseBoundary(after date: Date) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    let dayStart = cal.startOfDay(for: date)

    let boundaries = [
        cal.date(byAdding: .hour, value: 5, to: dayStart),
        cal.date(byAdding: .hour, value: 10, to: dayStart),
        cal.date(byAdding: .hour, value: 16, to: dayStart),
        cal.date(byAdding: .hour, value: 19, to: dayStart),
        cal.date(byAdding: .day, value: 1, to: dayStart)
    ].compactMap { $0 }.sorted()

    for b in boundaries where b > date {
        return b
    }
    return cal.date(byAdding: .hour, value: 1, to: date) ?? date.addingTimeInterval(3600)
}

private func baseBackgroundName(caseName: String?, rawType: String?, theme: String?) -> String? {
    if let theme, !theme.isEmpty { return theme }

    if let caseName {
        switch caseName {
        // 新 case 名（= 新 rawValue / 新アセット prefix）
        case "lighthouse":    return "lighthouse"
        case "lonePath":      return "lone_path"
        case "cafe":          return "cafe"
        case "sunlitLeaves":  return "sunlit_leaves"
        case "horizon":       return "horizon"
        case "balcony":       return "balcony"
        case "windmillHill":  return "windmill_hill"
        case "cherryMirror":  return "cherry_mirror"
        case "snowLamp":      return "snow_lamp"
        // 旧 case 名（英語）からのマイグレーション
        case "sunset":    return "lighthouse"
        case "desert":    return "lone_path"
        case "beach":     return "cafe"
        case "forest":    return "sunlit_leaves"
        case "city":      return "horizon"
        case "urban":     return "balcony"
        case "stars":     return "windmill_hill"
        case "sakura":    return "cherry_mirror"
        case "snowycity": return "snow_lamp"
        default: break
        }
    }

    // 旧 rawValue / 旧テーマ名からのマイグレーション
    if let rawType, !rawType.isEmpty {
        let migration: [String: String] = [
            // 旧日本語 rawValue / 旧テーマ名
            "海底": "lighthouse",     "海岸": "lighthouse", "水平線": "lighthouse",
            "砂漠": "lone_path",      "一本道": "lone_path",
            "浜辺": "cafe",           "カフェ": "cafe",
            "森": "sunlit_leaves",    "木漏れ日": "sunlit_leaves",
            "町": "horizon",          "鳥居": "horizon",
            "都会": "balcony",        "ベランダ": "balcony",
            "大空": "windmill_hill",  "風車と丘": "windmill_hill",
            "桜": "cherry_mirror",    "桜と水鏡": "cherry_mirror",
            "雪の町": "snow_lamp",    "雪と街灯": "snow_lamp"
        ]
        return migration[rawType] ?? rawType
    }
    return nil
}

private func loadTimeBasedThemeImage(entry: BackgroundMirrorEntry) -> UIImage? {
    let base = baseBackgroundName(
        caseName: entry.backgroundCase,
        rawType: entry.backgroundRawType,
        theme: entry.backgroundTheme
    )
    guard let base else { return nil }

    let suffix = phaseSuffix(phase(at: entry.date))
    let candidates = ["\(base)_\(suffix)", base]
    for name in candidates {
        if let image = UIImage(named: name) { return image }
    }
    return nil
}

private func normalizedWidgetImage(_ image: UIImage) -> UIImage {
    // WidgetKit のアーカイブ上限を超える画像はタイムライン失敗になるため先に縮小
    let maxSize = CGSize(width: 1000, height: 1000)
    let s = image.size
    guard s.width > maxSize.width || s.height > maxSize.height else { return image }
    let ratio = min(maxSize.width / s.width, maxSize.height / s.height)
    let newSize = CGSize(width: max(1, floor(s.width * ratio)), height: max(1, floor(s.height * ratio)))
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
    return renderer.image { _ in
        image.draw(in: CGRect(origin: .zero, size: newSize))
    }
}

struct BackgroundMirrorWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BackgroundMirrorEntry
    private var bgImage: UIImage? { loadBackgroundImage(entry: entry) }
    private var messageLine: String {
        let raw = entry.latestBubble?.message.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "まだ浮かんでない" : raw
    }
    private var bubbleColor: Color {
        widgetBubbleColor(name: entry.latestBubble?.colorName)
    }
    private var bubbleShapeType: String {
        entry.latestBubble?.shapeType ?? "glossyBubble"
    }
    private var tailLeft: Bool {
        entry.latestBubble?.tailLeft ?? true
    }
    private var bubbleSize: CGFloat {
        switch family {
        case .systemSmall: return 66
        case .systemMedium: return 76
        case .systemLarge: return 92
        default: return 70
        }
    }
    private var bubbleTopInset: CGFloat {
        switch family {
        case .systemSmall: return 12
        case .systemMedium: return 16
        case .systemLarge: return 18
        default: return 14
        }
    }
    private var relativeTimeLabel: String? {
        guard let ts = entry.latestBubble?.timestamp else { return nil }
        return widgetRelativeTime(from: ts)
    }
    private var fallbackGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.12, green: 0.18, blue: 0.32),
                Color(red: 0.06, green: 0.10, blue: 0.20)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        ZStack {
            widgetBackground(image: bgImage)

            // 上品なグラデーションオーバーレイ
            LinearGradient(
                colors: [Color.black.opacity(0.10), Color.black.opacity(0.30)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 8) {
                Spacer(minLength: bubbleTopInset)

                bubbleBody
                    .frame(width: bubbleSize, height: bubbleSize)
                    .shadow(color: .black.opacity(0.16), radius: 6, x: 0, y: 3)

                Text(messageLine)
                    .font(.custom("ZenMaruGothic-Regular", size: 16))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .unredacted()

                if let relativeTimeLabel {
                    Text(relativeTimeLabel)
                        .font(.custom("ZenMaruGothic-Regular", size: 10))
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .allowsTightening(true)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.45), in: Capsule())
                }

                Spacer(minLength: 0)
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .widgetURL(widgetOpenURL(message: messageLine))
        .containerBackground(for: .widget) {
            widgetBackground(image: bgImage)
        }
    }

    @ViewBuilder
    private func widgetBackground(image: UIImage?) -> some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .scaledToFill()
                .clipped()
        } else {
            fallbackGradient
        }
    }

    @ViewBuilder
    private var bubbleBody: some View {
        switch bubbleShapeType {
        case "simpleBubble":
            Circle().fill(bubbleColor.opacity(0.66))
        case "speechBubble":
            SpeechBubbleShape(tailLeft: tailLeft)
                .fill(bubbleColor.opacity(0.72))
        case "heart":
            HeartShape()
                .fill(bubbleColor.opacity(0.69))
        case "star":
            StarShape()
                .fill(bubbleColor.opacity(0.76))
        case "snowflake":
            SnowflakeShape()
                .stroke(bubbleColor, lineWidth: 2)
        default:
            widgetGlossyBubble(color: bubbleColor, size: bubbleSize)
        }
    }

}

private struct StarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let points = 5
        let outerRadius = min(rect.width, rect.height) / 2
        let innerRadius = outerRadius * 0.5
        let angleIncrement = .pi * 2 / Double(points * 2)
        var path = Path()
        for i in 0..<(points * 2) {
            let radius = i % 2 == 0 ? outerRadius : innerRadius
            let angle = Double(i) * angleIncrement - .pi / 2
            let x = center.x + CGFloat(cos(angle)) * radius
            let y = center.y + CGFloat(sin(angle)) * radius
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.closeSubpath()
        return path
    }
}

private struct SnowflakeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        for i in 0..<6 {
            let angle = CGFloat(i) * CGFloat.pi / 3
            let dx = cos(angle) * radius
            let dy = sin(angle) * radius
            path.move(to: center)
            path.addLine(to: CGPoint(x: center.x + dx, y: center.y + dy))
            let branchLength = radius * 0.3
            for branchAngle in [-CGFloat.pi / 8, CGFloat.pi / 8] {
                let bx = cos(angle + branchAngle) * branchLength
                let by = sin(angle + branchAngle) * branchLength
                let midX = center.x + dx * 0.6
                let midY = center.y + dy * 0.6
                path.move(to: CGPoint(x: midX, y: midY))
                path.addLine(to: CGPoint(x: midX + bx, y: midY + by))
            }
        }
        return path
    }
}

private struct SpeechBubbleShape: Shape {
    let tailLeft: Bool

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(w, h) * 0.22
        let tailH = h * 0.12
        let bodyBottom = h - tailH
        let tailW = w * 0.20
        let tailCenterX = tailLeft ? w * 0.24 : w * 0.76
        let tailLeftX = max(r + 2, tailCenterX - tailW * 0.5)
        let tailRightX = min(w - r - 2, tailCenterX + tailW * 0.5)
        let tailTip = CGPoint(x: tailCenterX, y: h * 0.98)

        var p = Path()
        p.move(to: CGPoint(x: r, y: 0))
        p.addLine(to: CGPoint(x: w - r, y: 0))
        p.addQuadCurve(to: CGPoint(x: w, y: r), control: CGPoint(x: w, y: 0))
        p.addLine(to: CGPoint(x: w, y: bodyBottom - r))
        p.addQuadCurve(to: CGPoint(x: w - r, y: bodyBottom), control: CGPoint(x: w, y: bodyBottom))
        p.addLine(to: CGPoint(x: tailRightX, y: bodyBottom))
        p.addLine(to: tailTip)
        p.addLine(to: CGPoint(x: tailLeftX, y: bodyBottom))
        p.addLine(to: CGPoint(x: r, y: bodyBottom))
        p.addQuadCurve(to: CGPoint(x: 0, y: bodyBottom - r), control: CGPoint(x: 0, y: bodyBottom))
        p.addLine(to: CGPoint(x: 0, y: r))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
        p.closeSubpath()
        return p
    }
}

private struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: w * 0.5, y: h * 0.92))
        path.addCurve(to: CGPoint(x: w * 0.0, y: h * 0.32),
                      control1: CGPoint(x: w * 0.12, y: h * 0.72),
                      control2: CGPoint(x: w * 0.0, y: h * 0.52))
        path.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.22),
                      control1: CGPoint(x: w * 0.0, y: h * 0.08),
                      control2: CGPoint(x: w * 0.35, y: h * 0.08))
        path.addCurve(to: CGPoint(x: w * 1.0, y: h * 0.32),
                      control1: CGPoint(x: w * 0.65, y: h * 0.08),
                      control2: CGPoint(x: w * 1.0, y: h * 0.08))
        path.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.92),
                      control1: CGPoint(x: w * 1.0, y: h * 0.52),
                      control2: CGPoint(x: w * 0.88, y: h * 0.72))
        path.closeSubpath()
        return path
    }
}

private struct WidgetGlossyBubble: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.26),
                            color.opacity(0.22),
                            color.opacity(0.12),
                            color.opacity(0.06)
                        ]),
                        center: .init(x: 0.35, y: 0.35),
                        startRadius: 0,
                        endRadius: size * 0.52
                    )
                )

            Circle()
                .fill(
                    RadialGradient(
                        gradient: Gradient(colors: [
                            .clear,
                            .clear,
                            color.opacity(0.18),
                            color.opacity(0.30)
                        ]),
                        center: .init(x: 0.6, y: 0.6),
                        startRadius: size * 0.1,
                        endRadius: size * 0.5
                    )
                )

            Circle()
                .stroke(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.5),
                            Color.white.opacity(0.15),
                            Color.white.opacity(0.05),
                            Color.white.opacity(0.3)
                        ]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )

            Ellipse()
                .fill(
                    LinearGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.9),
                            Color.white.opacity(0.0)
                        ]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: size * 0.45, height: size * 0.22)
                .offset(x: -size * 0.08, y: -size * 0.22)

            Circle()
                .fill(Color.white.opacity(0.95))
                .frame(width: size * 0.06)
                .offset(x: size * 0.15, y: -size * 0.18)

            Ellipse()
                .fill(Color.white.opacity(0.12))
                .frame(width: size * 0.3, height: size * 0.1)
                .offset(x: size * 0.05, y: size * 0.3)
        }
    }
}

private func widgetGlossyBubble(color: Color, size: CGFloat) -> some View {
    WidgetGlossyBubble(color: color, size: size)
}

private func widgetBubbleColor(name: String?) -> Color {
    switch name {
    case "ピンク": return Color(red: 1.00, green: 0.76, blue: 0.84)
    case "ラベンダー": return Color(red: 0.78, green: 0.71, blue: 0.97)
    case "ミント": return Color(red: 0.71, green: 0.97, blue: 0.79)
    case "ピーチ": return Color(red: 1.00, green: 0.82, blue: 0.64)
    case "レモン": return Color(red: 1.00, green: 0.93, blue: 0.62)
    case "チェリー": return Color(red: 1.00, green: 0.64, blue: 0.64)
    case "ターコイズ": return Color(red: 0.60, green: 0.97, blue: 0.90)
    case "エメラルド": return Color(red: 0.64, green: 0.92, blue: 0.80)
    case "グレー": return Color(red: 0.82, green: 0.84, blue: 0.90)
    case "ベージュ": return Color(red: 0.97, green: 0.89, blue: 0.74)
    case "ネイビー": return Color(red: 0.64, green: 0.71, blue: 0.97)
    case "コーラル": return Color(red: 1.00, green: 0.70, blue: 0.64)
    case "オリーブ": return Color(red: 0.78, green: 0.86, blue: 0.54)
    case "ブラック": return .black
    case "ホワイト": return .white
    default: return Color(red: 0.64, green: 0.84, blue: 0.97) // スカイブルー
    }
}

private func widgetOpenURL(message: String) -> URL? {
    guard var comps = URLComponents(string: "water://widget") else { return nil }
    comps.queryItems = [URLQueryItem(name: "msg", value: message)]
    return comps.url
}

private func widgetRelativeTime(from date: Date) -> String {
    let now = Date()
    let seconds = Int(now.timeIntervalSince(date))
    let minutes = seconds / 60
    let hours = minutes / 60

    if minutes < 1  { return "たった今" }
    if minutes < 10 { return "数分前" }
    if minutes < 30 { return "10分前" }
    if minutes < 60 { return "30分前" }

    if hours < 2  { return "1時間前" }
    if hours < 4  { return "2時間前" }
    if hours < 8  { return "4時間前" }
    if hours < 24 { return "今日" }

    let calendar = Calendar.current
    let dayDiff = calendar.dateComponents(
        [.day],
        from: calendar.startOfDay(for: date),
        to: calendar.startOfDay(for: now)
    ).day ?? 0
    if dayDiff <= 1 { return "昨日" }
    if dayDiff <= 6 { return "\(dayDiff)日前" }
    if dayDiff <= 9 { return "1週間前" }
    return "1週間以上前"
}

private func backgroundMirrorConfiguration(kind: String, title: String, subtitle: String) -> some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: BackgroundMirrorProvider()) { entry in
        BackgroundMirrorWidgetView(entry: entry)
            .invalidatableContent()
    }
    .configurationDisplayName(title)
    .description(subtitle)
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    .contentMarginsDisabled()
}

struct LegacyBubbleWidget: Widget {
    let kind = "BubbleWidget"
    var body: some WidgetConfiguration {
        backgroundMirrorConfiguration(
            kind: kind,
            title: "いま浮かぶバブル",
            subtitle: "上にバブル、下に独り言を1行表示します"
        )
    }
}

struct BackgroundMirrorWidget: Widget {
    let kind = "BackgroundMirrorWidget"
    var body: some WidgetConfiguration {
        backgroundMirrorConfiguration(
            kind: kind,
            title: "いま浮かぶバブル",
            subtitle: "上にバブル、下に独り言を1行表示します"
        )
    }
}

@main
struct WaterWidgetBundle: WidgetBundle {
    var body: some Widget {
        LegacyBubbleWidget()
        BackgroundMirrorWidget()
    }
}

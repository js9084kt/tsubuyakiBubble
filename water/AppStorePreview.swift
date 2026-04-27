//
//  AppStorePreview.swift
//  つぶやきバブル - App Store プレビュー画像用マーケティングビュー
//
//  使い方:
//    Xcode で本ファイルを開き、Canvas で Preview を表示 → 対象サイズで描画 →
//    Editor > Canvas > Export Preview... で PNG を書き出す。
//    もしくは Preview 右クリック > "Copy as Image" でコピーしてもよい。
//
//  対象サイズ（App Store 必須）:
//    6.9" (iPhone 16 Pro Max):   1320 × 2868 px  (=  440 × 956  pt @3x)
//    6.7" (iPhone 15 Pro Max):   1290 × 2796 px  (=  430 × 932  pt @3x)
//    6.5" (iPhone 11 Pro Max):   1242 × 2688 px  (=  414 × 896  pt @3x)
//    6.1" (iPhone 15 / 14):      1179 × 2556 px  (=  393 × 852  pt @3x)
//
//  1 枚目はストア一覧のサムネにも使われる「看板」。最初の 3 秒で
//  アプリの価値が伝わるよう、キャッチコピーを上部に大きく置き、
//  実機風のバブル浮遊シーン + 注目バブルのオーバーレイ 1 点で構成。
//

import SwiftUI

// MARK: - メインビュー

struct AppStorePreviewScreen1: View {
    // 画面に浮かべる周辺バブル。座標・サイズ・不透明度は画面中央を (0,0) とした相対配置。
    private let floatingBubbles: [MarketingBubble] = [
        .init(text: "お疲れさま", offsetX: -130, offsetY: -320, size: 92, hue: 0.55, opacity: 0.82),
        .init(text: "明日は晴れるかな", offsetX: 110, offsetY: -220, size: 110, hue: 0.60, opacity: 0.92),
        .init(text: "ひとり時間",   offsetX: -150, offsetY: -80,  size: 80, hue: 0.68, opacity: 0.78),
        .init(text: "がんばった",   offsetX: 140, offsetY: 260,  size: 88, hue: 0.53, opacity: 0.85),
        .init(text: "さみしい夜",   offsetX: -110, offsetY: 360,  size: 96, hue: 0.70, opacity: 0.88),
        .init(text: "あったかい",   offsetX: 150, offsetY: 430,  size: 72, hue: 0.50, opacity: 0.72),
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                horizonBackground(size: geo.size)
                softLightBeams(size: geo.size)

                VStack(spacing: 0) {
                    catchphrase
                        .padding(.top, geo.size.height * 0.09)
                    Spacer()
                    brandFooter
                        .padding(.bottom, geo.size.height * 0.06)
                }

                floatingBubbleField(geoSize: geo.size)
                featuredOverlay(geoSize: geo.size)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }

    // MARK: - 背景: 水平線グラデーション

    private func horizonBackground(size: CGSize) -> some View {
        ZStack {
            // 空
            LinearGradient(
                colors: [
                    Color(red: 0.46, green: 0.62, blue: 0.84),   // 上: 澄んだ青
                    Color(red: 0.65, green: 0.76, blue: 0.90),   // 中: 水色
                    Color(red: 0.93, green: 0.78, blue: 0.62),   // 地平線上: 柔らかい橙
                    Color(red: 0.55, green: 0.55, blue: 0.70),   // 海の上部: 薄紫
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // 海
            VStack(spacing: 0) {
                Spacer()
                LinearGradient(
                    colors: [
                        Color(red: 0.18, green: 0.28, blue: 0.42),
                        Color(red: 0.08, green: 0.14, blue: 0.26),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: size.height * 0.34)
            }

            // 地平線の光
            VStack(spacing: 0) {
                Spacer()
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0),
                                Color.white.opacity(0.55),
                                Color.white.opacity(0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 3)
                    .blur(radius: 1)
                Spacer()
                    .frame(height: size.height * 0.34)
            }
        }
    }

    // MARK: - 光の筋（装飾）

    private func softLightBeams(size: CGSize) -> some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.14), .white.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2, height: size.height * 0.55)
                    .rotationEffect(.degrees(8 + Double(i) * 4))
                    .offset(x: CGFloat(i - 1) * 72, y: -size.height * 0.1)
                    .blur(radius: 0.6)
            }
        }
    }

    // MARK: - キャッチコピー

    private var catchphrase: some View {
        VStack(spacing: 18) {
            // リードイン（呼びかけ）
            Text("SNSに疲れたあなたへ")
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(.white.opacity(0.88))
                .tracking(1.2)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 2)

            // メイン
            Text("独り言を\n置いていく場所")
                .font(.system(size: 46, weight: .semibold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineSpacing(8)
                .shadow(color: .black.opacity(0.4), radius: 14, y: 3)
        }
        .padding(.horizontal, 28)
    }

    // MARK: - 周辺バブル

    private func floatingBubbleField(geoSize: CGSize) -> some View {
        ZStack {
            ForEach(floatingBubbles) { b in
                MarketingBubbleView(bubble: b)
                    .offset(x: b.offsetX, y: b.offsetY)
            }
        }
    }

    // MARK: - 注目オーバーレイ（タップで開いた状態を再現）

    private func featuredOverlay(geoSize: CGSize) -> some View {
        VStack(spacing: 0) {
            Spacer()
                .frame(height: geoSize.height * 0.40)

            VStack(spacing: 18) {
                Text("今日はちょっと疲れたな。\nでも、なんとか乗り切れた。")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineSpacing(8)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 30)
            .frame(maxWidth: geoSize.width * 0.78)
            .background(
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 32, style: .continuous)
                            .stroke(Color.white.opacity(0.25), lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.28), radius: 30, y: 10)

            Spacer()
        }
    }

    // MARK: - ブランドフッター

    private var brandFooter: some View {
        VStack(spacing: 8) {
            Text("つぶやきバブル")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
            Text("返信もいいねもない、やさしい SNS")
                .font(.system(size: 15, weight: .regular))
                .foregroundColor(.white.opacity(0.78))
        }
        .shadow(color: .black.opacity(0.35), radius: 6)
    }
}

// MARK: - 周辺バブル モデル

private struct MarketingBubble: Identifiable {
    let id = UUID()
    let text: String
    let offsetX: CGFloat
    let offsetY: CGFloat
    let size: CGFloat
    /// 0.5(青緑) ～ 0.7(紫) の範囲で色相を振る。パステル寄り。
    let hue: Double
    let opacity: Double
}

// MARK: - 周辺バブル View

private struct MarketingBubbleView: View {
    let bubble: MarketingBubble

    var body: some View {
        ZStack {
            // 本体: 放射状グラデ
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(0.55),
                            Color(hue: bubble.hue, saturation: 0.55, brightness: 0.90).opacity(0.55),
                            Color(hue: bubble.hue, saturation: 0.65, brightness: 0.55).opacity(0.45),
                        ],
                        center: .init(x: 0.35, y: 0.35),
                        startRadius: 2,
                        endRadius: bubble.size * 0.75
                    )
                )
                .frame(width: bubble.size, height: bubble.size)

            // ハイライト
            Circle()
                .fill(Color.white.opacity(0.55))
                .frame(width: bubble.size * 0.22, height: bubble.size * 0.22)
                .offset(x: -bubble.size * 0.22, y: -bubble.size * 0.24)
                .blur(radius: 2.5)

            // 縁
            Circle()
                .stroke(Color.white.opacity(0.20), lineWidth: 1)
                .frame(width: bubble.size, height: bubble.size)

            // テキスト
            Text(bubble.text)
                .font(.system(size: bubble.size * 0.13, weight: .medium))
                .foregroundColor(.white.opacity(0.95))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 6)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        }
        .opacity(bubble.opacity)
        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
    }
}

// MARK: - Xcode Preview

#Preview("6.9\" iPhone 16 Pro Max (1320×2868)") {
    AppStorePreviewScreen1()
        .frame(width: 440, height: 956)
        .previewLayout(.fixed(width: 440, height: 956))
}

#Preview("6.7\" iPhone 15 Pro Max (1290×2796)") {
    AppStorePreviewScreen1()
        .frame(width: 430, height: 932)
        .previewLayout(.fixed(width: 430, height: 932))
}

#Preview("6.5\" iPhone 11 Pro Max (1242×2688)") {
    AppStorePreviewScreen1()
        .frame(width: 414, height: 896)
        .previewLayout(.fixed(width: 414, height: 896))
}

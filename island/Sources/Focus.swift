// Focus content and native measured composition. Evidence: docs/FOCUS-AUDIT-2026-12-04.md.
import AppKit
import SwiftUI

/// Compact reference: glyph18, padding8/10, callout semibold tight (SystemBannerUI 27.3).
/// User decision (2026-11-23): keep the PROLED look at scale1, not emulate's obstructionHeight/41 scale.
enum FocusMetrics {
    static let iconSize: CGFloat = 18, leading: CGFloat = 8, trailing: CGFloat = 10, maxTextWidth: CGFloat = 120
    static var font: NSFont {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .semibold)
    }
    static func textWidth(_ s: String) -> CGFloat {
        min(ceil((s as NSString).size(withAttributes: [.font: font]).width), maxTextWidth)
    }
    static var leadingWidth: CGFloat { leading + iconSize }
    static func trailingWidth(isOn: Bool) -> CGFloat { textWidth(stateText(isOn: isOn)) + trailing }

    // Read the installed system resources, never redistribute Apple's localization tables.
    private static let tables: [[String: Any]] = {
        let urls = [Bundle(identifier: "com.apple.SystemBannerUI")?.url(forResource: "SystemBannerUI", withExtension: "loctable"),
                    URL(fileURLWithPath: "/System/Library/CoreServices/ControlCenter.app/Contents/Resources/Focus.loctable"),
                    URL(fileURLWithPath: "/System/Library/PrivateFrameworks/Focus.framework/Versions/A/Resources/Focus.loctable")]
        return urls.compactMap { url in
            guard let url, let data = try? Data(contentsOf: url) else { return nil }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
    }()

    /// Native uses FOCUS_MODE_ON/OFF; Intel Focus.loctable uses On/Off. Explicit English fallback if resources are absent.
    static func stateText(isOn: Bool, language: String = Locale.preferredLanguages.first ?? "en",
                          resources: [[String: Any]]? = nil) -> String {
        let key = isOn ? "On" : "Off"
        for table in resources ?? tables {
            let languages = table.keys.filter { table[$0] is [String: String] }
            let normalized = languages.map { $0.replacingOccurrences(of: "_", with: "-") }
            guard let selected = Bundle.preferredLocalizations(from: normalized + ["en"], forPreferences: [language, "en"]).first,
                  let index = normalized.firstIndex(of: selected), let values = table[languages[index]] as? [String: String] else { continue }
            if let value = values[isOn ? "FOCUS_MODE_ON" : "FOCUS_MODE_OFF"] ?? values[key] { return value }
        }
        return key
    }

    static let offGrey = (0.38824, 0.38824, 0.4) // SystemBannerUI 0x2b1ac09cc, #636366.
    static func color(_ activity: FocusActivity, isOn: Bool) -> Color {
        isOn ? systemColor(activity.colorName) : Color(red: offGrey.0, green: offGrey.1, blue: offGrey.2)
    }
}

struct FocusLeading: View {
    var activity: FocusActivity
    var isOn = true
    var body: some View {
        symbolImage(activity.symbol, pointSize: FocusMetrics.iconSize)
            .foregroundStyle(FocusMetrics.color(activity, isOn: isOn))
            .frame(width: FocusMetrics.iconSize, height: FocusMetrics.iconSize)
            .padding(.leading, FocusMetrics.leading)
            .accessibilityLabel(activity.name)
    }
}

struct FocusTrailing: View {
    var activity: FocusActivity
    var isOn = true
    var body: some View {
        Text(FocusMetrics.stateText(isOn: isOn))
            .font(.system(.callout, weight: .semibold).leading(.tight))
            .foregroundStyle(FocusMetrics.color(activity, isOn: isOn))
            .lineLimit(1)
            .frame(maxWidth: FocusMetrics.maxTextWidth, alignment: .leading)
            .padding(.trailing, FocusMetrics.trailing)
            .accessibilityIdentifier("focus-mode-state")
    }
}

/// SystemBannerUI 0x2b1abfbbc/0x2b1abff94/0x2b1ae8080/0x2b1ade134/0x2b1ade174.
enum FocusExpandedMetrics {
    static let buttonSize: CGFloat = 32, iconSize: CGFloat = 16, spacing: CGFloat = 9, maxTextWidth: CGFloat = 85
    static let verticalInset: CGFloat = 9, horizontalInset: CGFloat = 9.5
    static func size(leading: CGSize, trailing: CGSize, obstruction: CGFloat) -> CGSize {
        CGSize(width: 2 * max(leading.width, trailing.width) + obstruction + 2 * horizontalInset,
               height: max(leading.height, trailing.height) + 2 * verticalInset)
    }
    static func buttonFrame(in size: CGSize, isRTL: Bool) -> CGRect {
        CGRect(x: isRTL ? size.width - horizontalInset - buttonSize : horizontalInset,
               y: (size.height - buttonSize) / 2, width: buttonSize, height: buttonSize)
    }
}

private struct FocusComposition: Layout {
    var obstruction: CGFloat
    private func wingProposal(width: CGFloat?) -> ProposedViewSize {
        ProposedViewSize(width: width.map { max(FocusExpandedMetrics.buttonSize,
            ($0 - obstruction - 2 * FocusExpandedMetrics.horizontalInset) / 2) }, height: nil)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let wing = wingProposal(width: proposal.width)
        return FocusExpandedMetrics.size(leading: subviews[0].sizeThatFits(wing),
                                         trailing: subviews[1].sizeThatFits(wing), obstruction: obstruction)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let inset = FocusExpandedMetrics.horizontalInset
        let wing = wingProposal(width: bounds.width)
        for index in 0..<2 {
            let size = subviews[index].sizeThatFits(wing)
            // SwiftUI mirrors custom Layout placements in RTL; these are semantic, unlike AppKit host anchors.
            let onRight = index == 1
            subviews[index].place(at: CGPoint(x: onRight ? bounds.maxX - inset - size.width : bounds.minX + inset,
                                             y: bounds.midY - size.height / 2),
                                  proposal: ProposedViewSize(size))
        }
    }
}

struct FocusExpanded: View {
    var activity: FocusActivity
    var isOn: Bool
    var obstruction: CGFloat
    var stateText: String? = nil
    var onToggle: () -> Void = {}

    var body: some View {
        FocusComposition(obstruction: obstruction) {
            HStack(spacing: FocusExpandedMetrics.spacing) {
                Button(action: onToggle) {
                    symbolImage(activity.symbol, pointSize: FocusExpandedMetrics.iconSize)
                        .foregroundStyle(systemColor(activity.colorName))
                        .frame(width: FocusExpandedMetrics.buttonSize, height: FocusExpandedMetrics.buttonSize)
                        .background(isOn ? Color.white : Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(activity.name)
                .accessibilityValue(stateText ?? FocusMetrics.stateText(isOn: isOn))
                .accessibilityIdentifier("focus-mode-toggle")
                Text(activity.name)
                    .lineLimit(2)
                    .frame(maxWidth: FocusExpandedMetrics.maxTextWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(stateText ?? FocusMetrics.stateText(isOn: isOn))
                .lineLimit(1)
                .frame(maxWidth: FocusExpandedMetrics.maxTextWidth, alignment: .trailing)
                .accessibilityIdentifier("focus-mode-state")
        }
        .font(.system(.callout, weight: .semibold).leading(.tight))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

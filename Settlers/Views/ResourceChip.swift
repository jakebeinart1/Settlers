import SwiftUI
import CatanEngine

/// The same painted commodity and spoken name identify a resource across pickers, costs and hands.
struct ResourceChip: View {
    let resource: Resource
    let count: Int?
    var isEnabled: Bool = true
    /// A gold outline marks a card included in the offer.
    var isSelected: Bool = false
    var size: CGFloat = ResourceChip.defaultSize
    let action: () -> Void

    /// Bigger than the 18pt swatch `PlayerHUDView.resourceDot` uses on the
    /// board - these are tap targets, not a read-only glance. 32pt keeps the
    /// same silhouette while five still fit across the narrowest phone.
    static let defaultSize: CGFloat = 32

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ResourceIcon(resource: resource, size: size)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(CatanTheme.chipGold, lineWidth: isSelected ? 3 : 0)
                    )
                // Reserves the same line whether or not there is a count, so
                // a bare-palette chip and a counted one sit at one height.
                Text(count.map { "\($0)" } ?? "0")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(CatanTheme.onWaterText)
                    .opacity(count == nil ? 0 : (isEnabled || isSelected ? 1 : 0.4))
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        // Availability dims the count while the commodity keeps its identifying colour.
        .buttonStyle(UndimmedButtonStyle())
        .accessibilityLabel(Text(accessibilityText))
        .disabled(!isEnabled)
    }

    /// VoiceOver gets the resource name and count from the chip label.
    private var accessibilityText: String {
        let name = resource.rawValue.capitalized
        guard let count else { return name }
        return "\(count) \(name)"
    }
}

/// One slot row (Give/Want/Discard): all five resources, each showing how many
/// of it are currently staged. Tap one to take a unit back out.
///
/// ## Why all five, rather than only what is in the slot
/// It used to render just the staged resources, with a line of placeholder
/// text ("Tap a card from your hand below") while the slot was empty. Two
/// problems. The row was a different width on every change, so cards moved
/// under the finger as they were added. And an empty slot spent a full chip's
/// height on a sentence, which is most of why the top of the trade popup read
/// as blank space.
///
/// Showing the whole set, greyed at zero, makes the row a fixed shape that
/// fills in place - and answers "what could go here" without a sentence.
struct ResourceSlotRow: View {
    let counts: [Resource: Int]
    var actionHint = "Remove one selected card"
    let onTap: (Resource) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Resource.allCases, id: \.self) { resource in
                let staged = counts[resource] ?? 0
                // No badge at all when nothing is staged, matching the bank
                // rows. Stamping "0" on five cards directly above the hand row
                // made the staged rows read as a claim about the hand.
                ResourceChip(resource: resource, count: staged > 0 ? staged : nil,
                             isEnabled: staged > 0, isSelected: staged > 0) {
                    onTap(resource)
                }
                .accessibilityHidden(staged == 0)
                .accessibilityHint(actionHint)
            }
        }
    }
}

/// Draws a button's label as-is when disabled; resource icons must keep
/// their exact colour. Callers dim text themselves.
struct UndimmedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Uses the original commodity artwork from the resource-card catalog.
struct ResourceIcon: View {
    let resource: Resource
    var size: CGFloat = ResourceChip.defaultSize

    var body: some View {
        Image(decorative: CatanTheme.iconImageName(for: resource))
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// Text attachments let a resource and its name wrap together in a trade, theft or card receipt.
enum ResourceText {
    static func term(_ resource: Resource, count: Int? = nil) -> Text {
        let size = CGSize(width: 14, height: 14)
        let icon = Image(size: size) { context in
            context.draw(Image(decorative: CatanTheme.iconImageName(for: resource)), in: CGRect(origin: .zero, size: size))
        }
        return Text(count.map { "\($0) " } ?? "") + Text(icon) + Text(" \(resource.rawValue.capitalized)")
    }

    static func list(_ counts: [Resource: Int], separator: String = ", ") -> Text {
        let terms = Resource.allCases.filter { counts[$0, default: 0] > 0 }.map { term($0, count: counts[$0]) }
        guard let first = terms.first else { return Text("no cards") }
        return terms.dropFirst().reduce(first) { $0 + Text(separator) + $1 }
    }
}

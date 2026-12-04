import SwiftUI
import CatanEngine

/// Both trade screens edit the same two piles. Bank payments advance by a
/// port bundle, while every receipt and every player-trade payment adds one.
struct TradeDraftEditor: View {
    let draft: TradeDraftFeedback
    @Binding var give: [Resource: Int]
    @Binding var receive: [Resource: Int]
    var onEdit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row(isGive: true, counts: $give)
            Divider().overlay(CatanTheme.chipGold.opacity(0.4))
            row(isGive: false, counts: $receive)
            if !draft.canSubmit && (draft.hasProblem || !give.isEmpty || !receive.isEmpty) {
                Text(draft.message)
                    .font(.footnote)
                    .foregroundStyle(draft.hasProblem ? Color(red: 1, green: 0.78, blue: 0.68) : CatanTheme.onWaterText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("trade.feedback")
            }
        }
    }

    private func row(isGive: Bool, counts: Binding<[Resource: Int]>) -> some View {
        TradeResourceRow(draft: draft, isGive: isGive) { resource in
            guard draft.canAdd(resource, toGive: isGive) else { return }
            counts.wrappedValue[resource, default: 0] += isGive ? draft.addStep(resource) : 1
            onEdit()
        } onRemove: { resource in
            let remaining = counts.wrappedValue[resource, default: 0] - (isGive ? draft.removeStep(resource) : 1)
            counts.wrappedValue[resource] = remaining > 0 ? remaining : nil
            onEdit()
        }
    }
}

/// Each commodity has one labeled add target. The minus and selected quantity
/// appear for a staged commodity only, and remain editable even at its limit.
struct TradeResourceRow: View {
    let draft: TradeDraftFeedback
    let isGive: Bool
    let onAdd: (Resource) -> Void
    let onRemove: (Resource) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    static let receiveAccent = Color(red: 0.67, green: 0.91, blue: 0.80)
    private var accent: Color { isGive ? CatanTheme.chipGold : Self.receiveAccent }
    private var counts: [Resource: Int] { isGive ? draft.give : draft.receive }
    private var title: String { isGive ? "You give" : "You receive" }
    private var resources: [Resource] {
        Resource.allCases.filter { !isGive || draft.owned($0) > 0 || counts[$0, default: 0] > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer(minLength: 4)
                let total = isGive ? draft.giveTotal : draft.receiveTotal
                if total > 0 {
                    Text("\(total) selected").font(.caption).monospacedDigit()
                }
            }
            .foregroundStyle(accent)
            if resources.isEmpty {
                Text("Your hand is empty.").font(.subheadline)
            } else if resources.count == 1, let resource = resources.first, !dynamicTypeSize.isAccessibilitySize {
                singleResource(resource)
            } else {
                resourceGrid
            }
        }
    }

    /// A single funded resource can use one compact horizontal row, leaving
    /// more room to compare the five possible receipts below it.
    private func singleResource(_ resource: Resource) -> some View {
        HStack(spacing: 8) {
            addButton(resource, wide: true)
            availability(resource)
            if let count = counts[resource], count > 0 { removeButton(resource, count: count) }
        }
    }

    private var resourceGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5, alignment: .top), count: min(columnLimit, resources.count))
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(resources, id: \.self) { resource in
                VStack(spacing: 3) {
                    addButton(resource, wide: false)
                    availability(resource)
                    if let count = counts[resource], count > 0 { removeButton(resource, count: count) }
                }
            }
        }
    }

    private var columnLimit: Int {
        if dynamicTypeSize >= .accessibility4 { return 1 }
        if dynamicTypeSize.isAccessibilitySize { return 2 }
        return dynamicTypeSize >= .xxLarge ? 3 : 5
    }

    private func addButton(_ resource: Resource, wide: Bool) -> some View {
        let count = counts[resource, default: 0]
        let enabled = draft.canAdd(resource, toGive: isGive)
        let name = resource.rawValue.capitalized
        return Button { onAdd(resource) } label: {
            Group {
                if wide {
                    HStack {
                        ResourceSquare(resource: resource, size: 36)
                        Text(name).font(.subheadline.bold())
                        Spacer(minLength: 0)
                        if enabled { plus }
                    }
                    .padding(.horizontal, 8)
                } else {
                    VStack(spacing: 2) {
                        ResourceSquare(resource: resource, size: 34)
                            .overlay(alignment: .topTrailing) { if enabled { plus.offset(x: 6) } }
                        Text(name).font(.caption.bold())
                    }
                    .padding(.vertical, 5)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(CatanTheme.onWaterText)
            .background(Color.black.opacity(count > 0 ? 0.40 : 0.22), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(accent.opacity(count > 0 ? 1 : 0.30), lineWidth: count > 0 ? 2 : 1) }
            .opacity(enabled || count > 0 ? 1 : 0.70)
        }
        .buttonStyle(UndimmedButtonStyle())
        .disabled(!enabled)
        .accessibilityIdentifier(addIdentifier(resource))
        .accessibilityLabel("Add \(isGive ? draft.addStep(resource) : 1) \(name) to \(title)")
        .accessibilityValue("\(count)")
    }

    private var plus: some View {
        Image(systemName: "plus")
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(.black)
            .frame(width: 16, height: 16)
            .background(accent, in: Circle())
    }

    @ViewBuilder
    private func availability(_ resource: Resource) -> some View {
        if isGive {
            VStack(spacing: 1) {
                Text("\(draft.remaining(resource)) left")
                    .accessibilityIdentifier("trade.inventory.\(resource.rawValue)")
                    .accessibilityHint("You hold \(draft.owned(resource)) \(resource.rawValue.capitalized) before this trade")
                if draft.isBank {
                    Text("\(draft.rate(resource)):1")
                        .fontWeight(.bold)
                        .foregroundStyle(CatanTheme.chipGold)
                        .accessibilityIdentifier("trade.bank.rate.\(resource.rawValue)")
                }
            }
            .font(.caption2)
        } else if draft.showsBankStock {
            Text("\(draft.stock(resource)) in bank")
                .font(.caption2)
                .accessibilityIdentifier("trade.bank.stock.\(resource.rawValue)")
                .accessibilityLabel("Bank has \(draft.stock(resource)) \(resource.rawValue.capitalized)")
        }
    }

    private func removeButton(_ resource: Resource, count: Int) -> some View {
        Button { onRemove(resource) } label: {
            HStack(spacing: 3) {
                Text("×\(count)").monospacedDigit()
                Image(systemName: "minus.circle.fill")
            }
            .font(.caption.bold())
            .foregroundStyle(accent)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(isGive ? min(count, draft.removeStep(resource)) : 1) \(resource.rawValue.capitalized) from \(title)")
        .accessibilityValue("\(count)")
        .accessibilityIdentifier(removeIdentifier(resource))
    }

    private func addIdentifier(_ resource: Resource) -> String {
        if draft.isBank { return isGive ? AccessibilityID.Trade.bankGive(resource) : AccessibilityID.Trade.bankGet(resource) }
        return isGive ? AccessibilityID.Trade.giveChip(resource) : AccessibilityID.Trade.wantChip(resource)
    }

    private func removeIdentifier(_ resource: Resource) -> String {
        if draft.isBank { return AccessibilityID.Trade.bankRemove(resource, fromGive: isGive) }
        return "trade.\(isGive ? "give" : "want").remove.\(resource.rawValue)"
    }
}

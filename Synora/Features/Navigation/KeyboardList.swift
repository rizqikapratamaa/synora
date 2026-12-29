import AppKit
import SwiftUI

extension View {
    /// Arrow-key navigation for a custom list. Arrows move a visible cursor, and Return or
    /// Space opens the row, so moving through chats never opens one by accident.
    func keyboardList<Item: Hashable>(
        cursor: Binding<Item?>,
        initial: Item?,
        items: @escaping () -> [Item],
        onExpand: @escaping (Item, Bool) -> Void = { _, _ in },
        onActivate: @escaping (Item) -> Void
    ) -> some View {
        modifier(KeyboardListModifier(cursor: cursor, initial: initial, items: items, onExpand: onExpand, onActivate: onActivate))
    }
}

enum KeyboardListMove {
    /// The row the cursor lands on. Stops at both ends.
    static func target<Item: Equatable>(from current: Item?, in items: [Item], by offset: Int) -> Item? {
        guard !items.isEmpty else { return nil }
        guard let current, let index = items.firstIndex(of: current) else {
            return offset < 0 ? items.last : items.first
        }
        return items[min(max(index + offset, 0), items.count - 1)]
    }
}

private struct KeyboardListModifier<Item: Hashable>: ViewModifier {
    @Binding var cursor: Item?
    let initial: Item?
    let items: () -> [Item]
    let onExpand: (Item, Bool) -> Void
    let onActivate: (Item) -> Void
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focusable(interactions: .edit)
            .focusEffectDisabled()
            .focused($isFocused)
            .onChange(of: isFocused) { _, focused in
                // Show the cursor only when focus arrived by keyboard, not at launch or on a click.
                cursor = focused && NSApp.currentEvent?.type == .keyDown ? startingRow : nil
            }
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.home) { move(-.max / 2) }
            .onKeyPress(.end) { move(.max / 2) }
            .onKeyPress(.rightArrow) { expand(true) }
            .onKeyPress(.leftArrow) { expand(false) }
            .onKeyPress(keys: [.return, .space]) { _ in
                guard let cursor else { return .ignored }
                onActivate(cursor)
                return .handled
            }
    }

    private var startingRow: Item? {
        let rows = items()
        return initial.flatMap { rows.contains($0) ? $0 : nil } ?? rows.first
    }

    private func move(_ offset: Int) -> KeyPress.Result {
        cursor = KeyboardListMove.target(from: cursor ?? startingRow, in: items(), by: offset)
        return .handled
    }

    private func expand(_ expanded: Bool) -> KeyPress.Result {
        guard let cursor else { return .ignored }
        onExpand(cursor, expanded)
        return .handled
    }
}

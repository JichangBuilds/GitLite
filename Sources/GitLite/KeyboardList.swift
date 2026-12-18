import SwiftUI

struct KeyboardList<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let selected: Item?
    let select: (Item) -> Void
    var space: ((Item) -> Void)? = nil
    @ViewBuilder var content: () -> Content
    @FocusState private var focused: Bool

    private func move(_ delta: Int) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let current = items.firstIndex { $0.id == selected?.id } ?? -1
        select(items[min(items.count - 1, max(0, current + delta))])
        return .handled
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content() }
                .focusable()
                .focused($focused)
                .simultaneousGesture(TapGesture().onEnded { focused = true })
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.space) {
                    guard let selected, let space else { return .ignored }
                    space(selected)
                    return .handled
                }
                .onChange(of: selected?.id) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
        }
    }
}

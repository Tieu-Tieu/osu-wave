import SwiftUI
import UIKit

// iOS 15 fallbacks for SwiftUI features that first shipped in iOS 16.
struct CompatNavigationStack<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }.navigationViewStyle(.stack)
        }
    }
}

struct FlexStack<Content: View>: View {
    let horizontal: Bool
    let across: CGFloat
    let down: CGFloat
    @ViewBuilder var content: () -> Content
    var body: some View {
        if horizontal { HStack(spacing: across) { content() } }
        else { VStack(spacing: down) { content() } }
    }
}

extension View {
    @ViewBuilder func compatDetents(largeOnly: Bool) -> some View {
        if #available(iOS 16.0, *) { presentationDetents(largeOnly ? [.large] : [.medium, .large]) }
        else { self }
    }

    @ViewBuilder func compatHiddenIndicators() -> some View {
        if #available(iOS 16.0, *) { scrollIndicators(.hidden) }
        else { self }
    }

    @ViewBuilder func compatHiddenListBackground() -> some View {
        if #available(iOS 16.0, *) { scrollContentBackground(.hidden) }
        else { onAppear { UITableView.appearance().backgroundColor = .clear } }
    }

    @ViewBuilder func compatDismissesKeyboard() -> some View {
        if #available(iOS 16.0, *) { scrollDismissesKeyboard(.immediately) }
        else { self }
    }
}

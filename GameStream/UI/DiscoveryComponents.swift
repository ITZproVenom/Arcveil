import SwiftUI

/// A shared title treatment for the two indexes. The type scales, while
/// the accent and chapter number stay out of the accessibility tree.
struct IndexHeading: View {
    @Environment(\.menuInk) private var ink
    let title: String
    let number: String
    let subtitle: String
    @Environment(\.reloadStyle) private var reload
    @ScaledMetric(relativeTo: .largeTitle) private var size = 50.0

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if reload {
                    ReloadHeading(text: title, size: min(size, 66))
                        .reloadEntry(.heading)
                } else {
                    Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                }
                Text(subtitle).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .reloadEntry(.row, index: 2)
            }
            Spacer(minLength: 0)
            if ink.alternate {
                Text(ink.terminal ? "[ " + number + " ]" : "#" + number)
                    .font(ink.type(28)).foregroundStyle(ink.accent)
                    .rotationEffect(.degrees(ink.comic ? 9 : 0))
            } else if reload {
                Text(number).font(ink.type(49))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .background {
                        if ink.phantom {
                            PaperStrip().fill(.white)
                                .shadow(color: .black, radius: 0, x: 5, y: 4)
                                .overlay(alignment: .topTrailing) {
                                    CutStar().fill(ink.signal)
                                        .overlay { CutStar().stroke(.black, lineWidth: 2) }
                                        .frame(width: 24, height: 24).offset(x: 8, y: -4)
                                }
                        } else {
                            InkCut().fill(.white).shadow(color: ink.signal, radius: 0, x: 4, y: 4)
                        }
                    }
                    .rotationEffect(.degrees(-6))
                    .reloadEntry(.stamp, index: 2)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 8)
    }
}

struct IndexField: View {
    @Environment(\.menuInk) private var ink
    @Environment(\.interfaceMotion) private var motion
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var submit: (() -> Void)? = nil
    @Environment(\.reloadStyle) private var reload

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass").font(.headline)
                .rotationEffect(.degrees(focus.wrappedValue && motion == .full ? -14 : 0))
                .foregroundStyle(reload && focus.wrappedValue ? ink.shade : Color.primary)
                .animation(motion.feedback, value: focus.wrappedValue)
                .padding(.leading, 13).padding(.trailing, 9).accessibilityHidden(true)
            TextField(prompt, text: $text,
                      prompt: Text(prompt).foregroundColor(reload ? Color(white: 0.32) : .secondary))
                .textFieldStyle(.plain)
                .foregroundStyle(reload ? ink.deep : Color.primary)
                .focused(focus)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(submit == nil ? .done : .search)
                .onSubmit { focus.wrappedValue = false; submit?() }
                .frame(minHeight: 48)
                .tint(reload ? ink.shade : .accentColor)
            if !text.isEmpty {
                Button {
                    text = ""
                    focus.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 48)
                }
                .accessibilityLabel("Clear search")
            }
            if let submit, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    focus.wrappedValue = false
                    submit()
                } label: {
                    Image(systemName: "arrow.right").font(.headline.bold())
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 48)
                        .background(reload ? ink.signal : Color.accentColor, in: InkCut(inset: reload && !ink.alternate ? 9 : 0))
                }
                .accessibilityLabel("Search Xbox")
            }
        }
        .buttonStyle(ReloadPress())
        .foregroundStyle(reload ? Color.black : .primary)
        .environment(\.colorScheme, reload ? .light : scheme)
        .padding(3)
        .background {
            // Only the plate has an offset. A shadow on the stack also
            // duplicates the prompt, caret, typed characters and symbols.
            if reload {
                RoundedRectangle(cornerRadius: 2)
                    .fill(focus.wrappedValue ? ink.edge : ink.shade)
                    .offset(x: 3, y: focus.wrappedValue && motion == .full ? 5 : 3)
                    .animation(motion.feedback, value: focus.wrappedValue)
                RoundedRectangle(cornerRadius: 2).fill(ink.terminal ? ink.paper : .white)
                    .overlay(alignment: .bottomLeading) {
                        if motion == .full {
                            Rectangle().fill(ink.shade).frame(height: 2)
                                .scaleEffect(x: focus.wrappedValue ? 1 : 0, anchor: .leading)
                                .animation(.easeOut(duration: 0.23), value: focus.wrappedValue)
                        }
                    }
            } else {
                RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .secondarySystemBackground))
            }
        }
        .reloadEntry(.row)
    }

    @Environment(\.colorScheme) private var scheme
}

struct GameCommands: View {
    let game: Game
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        Button { library.togglePin(game) } label: {
            Label(library.isPinned(game) ? "Unpin" : "Pin to quick launch", systemImage: "pin")
        }
        Button { library.toggleQueue(game) } label: {
            Label(library.isQueued(game) ? "Remove from queue" : "Add to queue", systemImage: "text.badge.plus")
        }
        Button { library.toggleFavorite(game) } label: {
            Label(library.isFavorite(game) ? "Remove favorite" : "Add favorite", systemImage: "heart")
        }
    }
}

/// Detail and Play are sibling actions. Long-pressing the cover never starts a game.
struct DiscoveryRow: View {
    @Environment(\.menuInk) private var ink
    let game: Game
    var caption: String? = nil
    @Environment(\.reloadStyle) private var reload
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 8) {
            NavigationLink(value: game) {
                HStack(spacing: 11) {
                    if !size.isAccessibilitySize {
                        GameCover(game: game, cornerRadius: 3)
                            .frame(width: 58, height: 78).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(reload ? game.title.uppercased() : game.title)
                            .font(reload && !size.isAccessibilitySize ? ink.type(22) : .headline)
                            .lineLimit(size.isAccessibilitySize ? nil : 2)
                        Text(caption ?? game.discoveryCaption)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(reload ? ink.accent : .secondary)
                            .lineLimit(size.isAccessibilitySize ? nil : 2)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .contextMenu { GameCommands(game: game) }
            Button { StreamCoordinator.shared.play(game) } label: {
                Image(systemName: "play.fill").font(.headline)
                    .foregroundStyle(reload ? .black : Color.white)
                    .frame(width: 50, height: 44)
                    .background(reload ? Color.white : .accentColor, in: InkCut(inset: ink.alternate ? 0 : 8))
            }
            .accessibilityLabel("Play \(game.title)")
        }
        .buttonStyle(ReloadPress()).padding(7)
        .background(reload ? ink.panel : Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: reload ? 2 : 12))
        .overlay(alignment: .leading) {
            if ink.terminal { Rectangle().fill(ink.paper).frame(width: 2) }
            if ink.comic { Rectangle().stroke(.white, lineWidth: 2) }
        }.overlay { if ink.terminal { LiveMenuArt(surface: .panel) } }.reloadEntry(.row).panelTravel()
    }
}

extension Game {
    var discoveryCaption: String {
        var tags = [genre]
        if discovery?.pass == true { tags.append("Game Pass") }
        if discovery?.free == true { tags.append("Free stream") }
        if GameFilter.coop.accepts(self) { tags.append("Co-op") }
        return tags.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

import SwiftUI

/// The clubs used lately, with all others one tap away.
struct ClubPicker: View {
    @ObservedObject var model: PracticeModel
    let chosen: Club?
    let pick: (Club) -> Void
    @State private var others = false

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(others ? Club.allCases.filter { !model.bag.contains($0) } : model.bag, id: \.self) { club in
                Button { pick(club) } label: { Text(club.title).lineLimit(1).minimumScaleFactor(0.6) }
                    .buttonStyle(ClubStyle(on: club == chosen))
                    .accessibilityAddTraits(club == chosen ? .isSelected : [])
            }
            Button { others.toggle() } label: { Image(systemName: others ? "chevron.left" : "ellipsis") }
                .buttonStyle(ClubStyle(on: false)).accessibilityLabel(others ? tr("返回") : tr("其他球杆"))
        }
    }
}

private struct ClubStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.callout.weight(.bold)).padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 44)
            .background(on ? .white : ink.opacity(0.72), in: Capsule()).foregroundStyle(on ? ink : .white)
            .contentShape(Capsule()).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

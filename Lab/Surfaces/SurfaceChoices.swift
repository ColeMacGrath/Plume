import SwiftUI

/// Offers the same choices as named radio buttons when the Mac popup lacks an accessibility action.
struct SurfaceChoices<Choice: CaseIterable & Identifiable & Hashable>: View
where Choice.AllCases: RandomAccessCollection {
    let label: LocalizedStringKey
    @Binding var selection: Choice
    let title: KeyPath<Choice, String>

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(Choice.allCases) { choice in
                Text(verbatim: choice[keyPath: title]).tag(choice)
            }
        }
        .accessibilityRepresentation {
            Picker(label, selection: $selection) {
                ForEach(Choice.allCases) { choice in
                    Text(verbatim: choice[keyPath: title]).tag(choice)
                }
            }
            .pickerStyle(.radioGroup)
        }
        .labelsHidden()
    }
}

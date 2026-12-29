import SwiftUI

/// Give the selected value an explicit accent so it updates in mounted forms.
struct AppMenuPicker<Selection: Hashable, Options: View>: View {
    @Environment(\.appVisualTheme) private var theme
    @AppStorage("ryp0.native.accent") private var accent = AppAccent.blue.rawValue

    let title: LocalizedStringKey
    let value: Text
    let selection: Binding<Selection>
    let options: Options

    init(_ title: LocalizedStringKey, value: Text, selection: Binding<Selection>,
         @ViewBuilder options: () -> Options) {
        self.title = title
        self.value = value
        self.selection = selection
        self.options = options()
    }

    private var controlColor: Color {
        theme == .ios3 ? ClassicPalette.blue : (AppAccent(rawValue: accent) ?? .blue).color
    }

    var body: some View {
        Menu {
            Picker(title, selection: selection.withSelectionSound) { options }
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                HStack(spacing: 5) {
                    value
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(controlColor)
            }
            .contentShape(Rectangle())
        }
        .modifier(NativeControlSound())
        .accessibilityLabel(Text(title))
        .accessibilityValue(value)
    }
}

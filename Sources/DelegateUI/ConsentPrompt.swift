// Sources/DelegateUI/ConsentPrompt.swift
// -----------------------------------------------------------------------------
// SwiftUI ConsentPrompt sheet. 7 toggles matching `DCConsentCategory`. Fully
// theme-able via SwiftUI Environment — uses `Color(.label)`,
// `Color(.systemBackground)`, etc. so the prompt inherits the host app's
// light/dark theme + tint color automatically.
//
// NO hard-coded colors. NO custom fonts. The tracking SDK defers to the
// host's design system for visual polish.
// -----------------------------------------------------------------------------

#if canImport(SwiftUI)
import SwiftUI
import DelegateCore

@available(iOS 16.0, *)
public struct ConsentPrompt: View {
    @Binding public var isPresented: Bool
    public let onSave: ((_ snapshot: [DCConsentCategory: Bool]) -> Void)?

    @State private var choices: [DCConsentCategory: Bool]
    @Environment(\.colorScheme) private var colorScheme

    public init(
        isPresented: Binding<Bool>,
        initial: [DCConsentCategory: Bool]? = nil,
        onSave: ((_ snapshot: [DCConsentCategory: Bool]) -> Void)? = nil
    ) {
        self._isPresented = isPresented
        self.onSave = onSave
        let snap = initial ?? DCConsent.shared.snapshot()
        self._choices = State(initialValue: snap)
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Choose what data this app can collect. You can change these anytime in Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section("Required") {
                    row(.securityEssential, disabled: true)
                }

                Section("Optional") {
                    row(.analytics)
                    row(.performance)
                    row(.functional)
                    row(.preferences)
                    row(.personalization)
                    row(.advertising)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Privacy")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reject all") { rejectAll() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ category: DCConsentCategory, disabled: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title(for: category))
                    .font(.body.weight(.medium))
                Text(description(for: category))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { choices[category] ?? false },
                set: { choices[category] = $0 }
            ))
            .labelsHidden()
            .disabled(disabled)
        }
        .padding(.vertical, 4)
    }

    private func title(for c: DCConsentCategory) -> String {
        switch c {
        case .analytics: return "Analytics"
        case .advertising: return "Advertising"
        case .functional: return "Functional"
        case .personalization: return "Personalization"
        case .performance: return "Performance"
        case .preferences: return "Preferences"
        case .securityEssential: return "Strictly necessary"
        }
    }

    private func description(for c: DCConsentCategory) -> String {
        switch c {
        case .analytics: return "Product usage + event analytics."
        case .advertising: return "Measure paid campaign performance."
        case .functional: return "Remember app preferences + session state."
        case .personalization: return "Tailored content + recommendations."
        case .performance: return "Crash + performance monitoring."
        case .preferences: return "Your chosen settings, like theme + language."
        case .securityEssential: return "Required for the app to function securely."
        }
    }

    private func rejectAll() {
        var m: [DCConsentCategory: Bool] = [:]
        for c in DCConsentCategory.allCases { m[c] = (c == .securityEssential) }
        choices = m
        save()
    }

    private func save() {
        DCConsent.shared.setBulk(choices)
        onSave?(choices)
        isPresented = false
    }
}
#endif

import SwiftUI

/// The separate consent for counting this phone in the crowd layer: what it does, exactly what
/// leaves the phone, that it is optional, and what the server sees even with it off. Shown once
/// after joining a group, and again from the menu and the permissions screen.
struct CrowdConsentCard: View {
    /// Whether counting is on now; the buttons offer the change.
    let isOn: Bool
    let onAnswer: (_ share: Bool) -> Void
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "person.3.sequence.fill")
                        .font(.title2)
                        .foregroundStyle(CrowdStyle.busy)
                        .accessibilityHidden(true)
                    Text(Strings.consentTitle)
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Strings.dismiss)
                }
                Text(Strings.consentWhat)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Strings.consentSendsTitle).font(.subheadline.weight(.semibold))
                    Text(Strings.consentSends).font(.subheadline)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)
                Text(isOn ? Strings.consentIsOn : Strings.consentOptional)
                    .font(.subheadline.weight(.semibold))
                Text(Strings.consentHonest)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                buttons
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(18)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { primary; secondary }
            VStack(spacing: 10) { primary; secondary }
        }
        .padding(.top, 4)
    }

    private var primary: some View {
        Button { onAnswer(!isOn) } label: {
            Text(isOn ? Strings.consentStop : Strings.consentStart).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private var secondary: some View {
        Button { onClose() } label: {
            Text(isOn ? Strings.consentKeep : Strings.consentLater).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

extension View {
    /// The consent card as a sheet, driven by the model. For the main screen only; the
    /// permissions screen, itself a sheet, presents its own.
    func crowdConsentSheet(_ model: AppModel) -> some View {
        modifier(CrowdConsentSheet(model: model))
    }
}

private struct CrowdConsentSheet: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: Binding(
                get: { model.showsCrowdConsent && model.status.crowdAvailable },
                set: { if !$0 { model.closeCrowdConsent() } }
            )
        ) {
            CrowdConsentCard(
                isOn: model.status.isCrowdSharing,
                onAnswer: { model.answerCrowdConsent(share: $0) },
                onClose: { model.closeCrowdConsent() }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

#Preview("Acord, oprit") {
    CrowdConsentCard(isOn: false, onAnswer: { _ in }, onClose: {})
}

#Preview("Acord, pornit") {
    CrowdConsentCard(isOn: true, onAnswer: { _ in }, onClose: {})
}

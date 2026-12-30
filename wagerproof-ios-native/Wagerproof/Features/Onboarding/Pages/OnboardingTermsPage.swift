import SwiftUI
import WagerproofDesign
import WagerproofStores

struct OnboardingTermsPage: View {
    @Environment(OnboardingStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            OnboardingFace(size: 58)
            Text("Terms and Conditions")
                .font(.system(size: 28, weight: .bold)).tracking(-0.6)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .pageEntrance(index: 0)
            Text(store.hasScrolledTermsToBottom ? "You’ve reached the end of the terms." : "Scroll to read the full terms before agreeing.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.68))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .pageEntrance(index: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    Text("**Last Updated: October 15, 2025**")
                        .font(.footnote)
                        .foregroundStyle(Color.white.opacity(0.7))
                        .padding(.bottom, 2)

                    ForEach(termsSections, id: \.title) { section in
                        Text(section.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.top, 2)
                        ForEach(section.paragraphs, id: \.self) { para in
                            Text(.init(para))
                                .font(.system(size: 14))
                                .foregroundStyle(Color.white.opacity(0.9))
                                .lineSpacing(3)
                        }
                    }

                    // Sentinel — once visible, the user has reached the
                    // bottom. `onAppear` on the last element works across
                    // reduced-motion users.
                    Color.clear
                        .frame(height: 1)
                        .onAppear { store.setTermsScrolledToBottom() }
                }
                .padding(16)
            }
            .frame(maxHeight: .infinity)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            .pageEntrance(index: 2)

            Button {
                store.setTermsChecked(!store.hasCheckedTerms)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: store.hasCheckedTerms ? "checkmark.square.fill" : "square")
                        .font(.system(size: 24))
                        .foregroundStyle(
                            store.hasCheckedTerms ? Color.appPrimary : Color.white.opacity(0.7)
                        )

                    Text("I have read and agree to the Terms and Conditions, and confirm I am 18 or older")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(OnboardingPressStyle())
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .accessibilityValue(store.hasCheckedTerms ? "Checked" : "Unchecked")
            .pageEntrance(index: 3)
            .sensoryFeedback(.success, trigger: store.hasCheckedTerms)
        }
        .animation(.appQuick, value: store.hasScrolledTermsToBottom)
    }
}

private struct TermsSection {
    let title: String
    let paragraphs: [String]
}

// Verbatim legal copy (matches the shipped RN terms). **Bold** markdown is
// rendered by `Text(.init(...))`.
private let termsSections: [TermsSection] = [
    .init(title: "1. Acceptance of the Terms of Service", paragraphs: [
        "These terms and conditions of service are entered into by and between you and WagerProof LLC, a Texas limited liability company (\"WagerProof,\" \"Company,\" \"we,\" or \"us\"). The following terms and conditions of service, together with any documents they expressly incorporate by reference (collectively, \"Terms of Service\"), govern your access to and use of https://wagerproof.bet (the \"Website\"), including any content, functionality, and services offered on or through the Website, whether as a guest or a registered user, (collectively, the \"Services\").",
        "Please read the Terms of Service carefully before you start to use the Services. By clicking \"I Accept,\" creating an account, accessing, or using the Services in any manner, you acknowledge that you have read, understood, and agree to be bound and abide by these Terms of Service, including our Privacy Policy."
    ]),
    .init(title: "2. Nature of Service & Disclaimers", paragraphs: [
        "**Sports Data Analytics Only**: WagerProof provides data-driven sports insights, statistical analysis, and educational tools through proprietary machine learning models and algorithms.",
        "**NOT Financial or Betting Advice**: WagerProof DOES NOT provide financial advice, investment advice, or direct betting recommendations.",
        "**NO GUARANTEES OF ACCURACY OR OUTCOMES**: We make no guarantees regarding the accuracy, reliability, or completeness of our data, analytics, predictions, or models.",
        "**USER RESPONSIBILITY AND ASSUMPTION OF RISK**: You are solely responsible for your own decisions, actions, and any financial gains or losses incurred.",
        "**NOT A GAMBLING OPERATOR**: WagerProof is not a bookmaker, casino, gambling operator, sportsbook, or a platform for placing bets."
    ]),
    .init(title: "3. Accessing Services and Account Security", paragraphs: [
        "The Services are offered and available only to users who are 18 years of age or older, and reside in the United States or any of its territories or possessions."
    ]),
    .init(title: "4. Subscriptions and Payments", paragraphs: [
        "**Subscription Plans**: We offer various subscription plans with different features and pricing.",
        "**Billing**: Subscriptions are billed on a recurring basis through our third-party payment processor.",
        "**Cancellations and Refunds**: You may cancel your subscription at any time."
    ]),
    .init(title: "5. Prohibited Uses", paragraphs: [
        "You may use the Services only for lawful purposes and in accordance with these Terms of Service."
    ]),
    .init(title: "6. Monitoring and Enforcement; Termination", paragraphs: [
        "We have the right to terminate or suspend your access to all or part of the Services for any or no reason."
    ]),
    .init(title: "9. Use of Artificial Intelligence", paragraphs: [
        "The Services use analytical tools that use artificial intelligence and/or machine learning models. AI may generate incomplete, inaccurate, biased, outdated, or misleading information."
    ]),
    .init(title: "10. Limitation of Liability", paragraphs: [
        "To the fullest extent permitted by applicable law, in no event shall WagerProof be liable for damages of any kind."
    ]),
    .init(title: "12. Governing Law and Jurisdiction", paragraphs: [
        "All matters relating to the Services shall be governed and construed in accordance with the laws of Texas."
    ]),
    .init(title: "18. Contact Us", paragraphs: [
        "Any notices or questions concerning these Terms of Service should be directed to: admin@wagerproof.bet"
    ])
]

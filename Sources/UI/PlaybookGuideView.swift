#if canImport(SwiftUI)
import SwiftUI

enum AlenaGuideSection: String, CaseIterable, Identifiable {
    case indicators = "Indicators"
    case activeStrategies = "Active Strategies"
    case shadowStrategies = "Parked / Shadow"
    case riskGuardrails = "Risk & Preservation"

    var id: String { rawValue }
    var shortTitle: String {
        switch self {
        case .indicators: return "Indicators"
        case .activeStrategies: return "Active"
        case .shadowStrategies: return "Shadow"
        case .riskGuardrails: return "Risk"
        }
    }
    var accent: Color {
        switch self {
        case .indicators: return Alena.cyan
        case .activeStrategies: return Alena.green
        case .shadowStrategies: return Alena.violet
        case .riskGuardrails: return Alena.amber
        }
    }
}

struct AlenaGuideTopic: Identifiable, Hashable {
    let id: String
    let section: AlenaGuideSection
    let title: String
    let subtitle: String
    let whatItMeasures: String
    let watchingFor: String
    let triggerRule: String
}

enum AlenaGuideCatalog {
    // Keep the shared playbook authoritative. Retain UI-only explanations for
    // topics outside the playbook and aliases for existing info button IDs.
    private static let aliases = [
        "ema": "ema_9_20", "rsi": "rsi_14", "risk_max_per_trade": "risk_per_trade",
        "risk_daily_loss_cap": "daily_loss_cap", "risk_trade_limit": "trade_limit",
        "risk_hard_flat": "closeout"
    ]

    static let all: [AlenaGuideTopic] = PlaybookGuideData.all.map { entry in
        let section: AlenaGuideSection
        switch entry.category {
        case .indicator: section = .indicators
        case .activeStrategy: section = .activeStrategies
        case .parkedStrategy: section = .shadowStrategies
        case .guardrail: section = .riskGuardrails
        }
        return AlenaGuideTopic(id: entry.id, section: section, title: entry.title,
                               subtitle: section.rawValue, whatItMeasures: entry.whatItMeasures,
                               watchingFor: entry.watchingFor, triggerRule: entry.triggers)
    } + [
        AlenaGuideTopic(
            id: "shadow_iron_condor",
            section: .shadowStrategies,
            title: "Iron Condor Range (Shadow)",
            subtitle: "Parked Paper Benchmark · Calm/Range",
            whatItMeasures: "Four-leg defined-risk neutral spread collecting theta from both call and put sides during tight range days.",
            watchingFor: "Low RVOL, muted VIX, and price pinned inside the opening range.",
            triggerRule: "Paper-only: sell wings outside expected ATR move; close at 50% credit or if either short strike is tested."
        ),
        AlenaGuideTopic(
            id: "risk_house_money",
            section: .riskGuardrails,
            title: "House-Money Scale-Out",
            subtitle: "Trim to Recover Cost Basis -> Risk-Free Runner",
            whatItMeasures: "Calculates the exact trim price where selling part of a position recovers 100% of initial cost basis.",
            watchingFor: "Partial Trim (amber) when scaled out before full cost recovery vs. Risk-Free Runner (green) once basis is recovered.",
            triggerRule: "Trim at +1R / target price, move stop to breakeven, and let the remaining 1-contract runner ride risk-free."
        ),
        AlenaGuideTopic(
            id: "risk_preservation_ladder",
            section: .riskGuardrails,
            title: "Preservation Ladder",
            subtitle: "$254 -> $1,000 -> $5,000 Milestones",
            whatItMeasures: "Tracks account progression across capital tiers so risk automatically ratchets down as the account compounds.",
            watchingFor: "Distance to the next milestone and current tier's max-risk rule.",
            triggerRule: "Protect capital first: once a milestone is crossed, step down risk percentage to lock in the new base."
        ),
    ]

    static func topic(for id: String) -> AlenaGuideTopic? {
        let key = aliases[id] ?? PlaybookGuideData.aliases[id] ?? id
        return all.first { $0.id == key }
    }

    static func topics(in section: AlenaGuideSection, query: String) -> [AlenaGuideTopic] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.filter { t in
            guard t.section == section else { return false }
            guard !q.isEmpty else { return true }
            return t.title.lowercased().contains(q)
                || t.subtitle.lowercased().contains(q)
                || t.whatItMeasures.lowercased().contains(q)
                || t.watchingFor.lowercased().contains(q)
                || t.triggerRule.lowercased().contains(q)
        }
    }

    /// Maps any live/shadow strategy name to its matching Playbook Guide topic ID.
    static func topicID(forStrategyName name: String) -> String {
        let strategies = PlaybookGuideData.activeStrategies + PlaybookGuideData.parkedStrategies
        if let match = strategies.first(where: { name.localizedCaseInsensitiveContains($0.id) }) {
            return match.id
        }
        let n = name.lowercased().replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        if n.contains("condor") { return "shadow_iron_condor" }
        if n.contains("preservation") || n.contains("sleeve") { return "preservation_sleeve" }
        if n.contains("leveraged") || n.contains("oco") { return "leveraged_etf_oco" }
        if n.contains("scalp") { return "scalping" }
        if n.contains("crypto") || n.contains("gtc") { return "crypto_gtc_momentum" }
        if n.contains("credit") || n.contains("bull put") || n.contains("bear call") {
            return n.contains("15 20") || n.contains("15–20") || n.contains("15/20") ? "credit_spread_15_20" : "credit_spread_1_4dte"
        }
        if n.contains("debit") || n.contains("bull call") || n.contains("bear put") { return "atm_debit_spread" }
        if n.contains("momentum") || n.contains("single") || n.contains("long call") || n.contains("long put") { return "momentum_single_option" }
        if n.contains("ema") { return "ema_trend" }
        if n.contains("reclaim") { return "vwap_reclaim" }
        if n.contains("orb") || n.contains("opening range") { return "opening_range_breakout" }
        if n.contains("vwap") { return "vwap_reclaim" }
        if n.contains("rvol") { return "rvol" }
        return "risk_per_trade"
    }
}

/// Compact inline "?" button that opens a plain-English dark popover/sheet for any indicator, strategy, or guardrail.
struct InfoPopoverButton: View {
    @EnvironmentObject private var ui: UIState
    let topicID: String
    var label: String? = nil
    @State private var showing = false

    private var topic: AlenaGuideTopic? { AlenaGuideCatalog.topic(for: topicID) }

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 13, weight: .semibold))
                if let label, !label.isEmpty {
                    Text(label).font(.caption2.weight(.semibold))
                }
            }
            .foregroundStyle(Alena.textDim)
            .padding(.horizontal, label == nil ? 4 : 6)
            .padding(.vertical, 4)
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Info about \(topic?.title ?? AlenaUIFormat.humanize(topicID))")
        .accessibilityIdentifier("alena.guide.info.\(topicID)")
        .popover(isPresented: $showing) {
            InfoTopicPopoverContent(topic: topic, fallbackID: topicID) {
                showing = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    ui.openGuide(topicID: topic?.id ?? topicID)
                }
            }
            .presentationCompactAdaptation(.sheet)
            .presentationDetents([.medium, .large])
            .preferredColorScheme(.dark)
        }
    }
}

private struct InfoTopicPopoverContent: View {
    @Environment(\.dismiss) private var dismiss
    let topic: AlenaGuideTopic?
    let fallbackID: String
    let onOpenFullGuide: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(topic?.title ?? AlenaUIFormat.humanize(fallbackID))
                            .font(.headline).foregroundStyle(Alena.text)
                        if let sub = topic?.subtitle {
                            Text(sub).font(.caption).foregroundStyle(Alena.textMuted)
                        }
                    }
                    Spacer(minLength: 6)
                    if let sec = topic?.section {
                        Badge(text: sec.shortTitle, color: sec.accent)
                    }
                    Button("Done") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Alena.cyan)
                }

                if let t = topic {
                    guideBlock("What it measures", t.whatItMeasures, color: Alena.cyan)
                    guideBlock("What we're watching for", t.watchingFor, color: Alena.green)
                    guideBlock("Entry / Trim / Stop trigger", t.triggerRule, color: Alena.amber)
                } else {
                    Text("Reference details are available in the full Playbook & Indicator Guide.")
                        .font(.footnote).foregroundStyle(Alena.textMuted)
                }

                Button(action: onOpenFullGuide) {
                    Label("Open Full Playbook Guide", systemImage: "book.closed.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Alena.cyan))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.guide.openFull")
            }
            .padding(16)
        }
        .monospacedDigit()
        .frame(minWidth: 300)
        .background(Alena.bg)
    }

    private func guideBlock(_ heading: String, _ bodyText: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).font(.caption2.weight(.bold)).textCase(.uppercase).tracking(0.8).foregroundStyle(color)
            Text(bodyText).font(.subheadline).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.card))
    }
}

/// Full searchable, sectioned Playbook & Indicator Guide sheet covering all 11 Indicators,
/// active and parked strategies, and Risk Guardrails & Preservation Ladder.
struct PlaybookGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    var initialTopicID: String? = nil

    @State private var searchText = ""
    @State private var selectedSection: AlenaGuideSection? = nil

    private var sectionsToShow: [AlenaGuideSection] {
        if let selectedSection { return [selectedSection] }
        return AlenaGuideSection.allCases
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        searchBar
                        sectionPills
                        ForEach(sectionsToShow) { section in
                            let topics = AlenaGuideCatalog.topics(in: section, query: searchText)
                            if !topics.isEmpty {
                                SectionTitle(text: section.rawValue, trailing: "\(topics.count)")
                                ForEach(topics) { topic in
                                    topicCard(topic, highlighted: topic.id == initialTopicID)
                                        .id(topic.id)
                                }
                            }
                        }
                        if sectionsToShow.allSatisfy({ AlenaGuideCatalog.topics(in: $0, query: searchText).isEmpty }) {
                            EmptyState(icon: "magnifyingglass", title: "No matching guide topics",
                                       detail: "Try searching for VWAP, ORB, Greeks, Credit Spread, or 3:20 PM ET.")
                        }
                    }
                    .padding(16)
                }
                .background(Alena.bg)
                .onAppear {
                    if let target = initialTopicID {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(target, anchor: .top)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Playbook & Indicator Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("alena.guide.done")
                }
            }
        }
        .monospacedDigit()
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.guide.sheet")
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Alena.textMuted)
            TextField("", text: $searchText, prompt: Text("Search indicators, strategies, rules…").foregroundColor(Alena.textMuted))
                .autocorrectionDisabled(true)
                .foregroundStyle(Alena.text)
                .accessibilityIdentifier("alena.guide.search")
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Alena.textDim)
                }
                .buttonStyle(.plain)
            }
        }
        .alenaField()
    }

    private var sectionPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                sectionPill("All", selected: selectedSection == nil) { selectedSection = nil }
                ForEach(AlenaGuideSection.allCases) { sec in
                    sectionPill(sec.shortTitle, selected: selectedSection == sec) { selectedSection = sec }
                }
            }
        }
    }

    private func sectionPill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                .foregroundStyle(selected ? Color.black : Alena.text)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Capsule().fill(selected ? Alena.cyan : Alena.cardRaised))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func topicCard(_ t: AlenaGuideTopic, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.headline).foregroundStyle(Alena.text)
                    Text(t.subtitle).font(.caption).foregroundStyle(Alena.textMuted)
                }
                Spacer(minLength: 6)
                Badge(text: t.section.shortTitle, color: t.section.accent)
            }
            detailRow("What it measures", t.whatItMeasures, Alena.cyan)
            detailRow("What we're watching for", t.watchingFor, Alena.green)
            detailRow("Entry / Trim / Stop trigger", t.triggerRule, Alena.amber)
        }
        .alenaCard(tint: highlighted ? t.section.accent : nil)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("alena.guide.topic.\(t.id)")
    }

    private func detailRow(_ heading: String, _ text: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(heading).font(.caption2.weight(.bold)).textCase(.uppercase).tracking(0.6).foregroundStyle(color)
            Text(text).font(.footnote).foregroundStyle(Alena.text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif

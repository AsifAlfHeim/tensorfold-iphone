import Foundation

public enum AlenaMemoryScope: String, Codable, Sendable, Hashable, CaseIterable {
  case global, appDev, personal, project
}
public enum AlenaBrevity: String, Codable, Sendable, Hashable, CaseIterable {
  case concise, balanced, detailed
}
public struct AlenaMemoryFact: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var scope: AlenaMemoryScope
  public var content: String
  public var confidence: Double
  public var sourceMessageId: String?
  public var pinned: Bool
  public var createdAt: Date
  public var updatedAt: Date
  public init(
    id: String = UUID().uuidString, scope: AlenaMemoryScope, content: String,
    confidence: Double = 1, sourceMessageId: String? = nil, pinned: Bool = false,
    createdAt: Date = Date(), updatedAt: Date = Date()
  ) {
    self.id = id
    self.scope = scope
    self.content = content
    self.confidence = confidence
    self.sourceMessageId = sourceMessageId
    self.pinned = pinned
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }
}
public struct CommunicationStyleProfile: Codable, Sendable, Hashable {
  public var brevity: AlenaBrevity
  public var directness: Double
  public var preferTables: Bool
  public var preferCodeFirst: Bool
  public var toneNotes: [String]
  public var updatedAt: Date
  public init(
    brevity: AlenaBrevity = .balanced, directness: Double = 0.5, preferTables: Bool = false,
    preferCodeFirst: Bool = false, toneNotes: [String] = [], updatedAt: Date = Date()
  ) {
    self.brevity = brevity
    self.directness = directness
    self.preferTables = preferTables
    self.preferCodeFirst = preferCodeFirst
    self.toneNotes = toneNotes
    self.updatedAt = updatedAt
  }
}
public struct ProactiveSuggestion: Codable, Sendable, Hashable, Identifiable {
  public var id: String
  public var title: String
  public var summary: String
  public var sessionId: String?
  public var actionPresetId: String?
  public var dismissed: Bool
  public var createdAt: Date
  public init(
    id: String = UUID().uuidString, title: String, summary: String, sessionId: String? = nil,
    actionPresetId: String? = nil, dismissed: Bool = false, createdAt: Date = Date()
  ) {
    self.id = id
    self.title = title
    self.summary = summary
    self.sessionId = sessionId
    self.actionPresetId = actionPresetId
    self.dismissed = dismissed
    self.createdAt = createdAt
  }
}
public struct AlenaMemoryVault: Codable, Sendable, Hashable {
  public var facts: [AlenaMemoryFact]
  public init(facts: [AlenaMemoryFact] = []) {
    self.facts = facts
  }
}

extension CommunicationStyleProfile {
  public mutating func adapt(fromFeedback feedback: String) {
    let f = feedback.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard !f.isEmpty else { return }
    func mentions(_ words: String...) -> Bool { words.contains { f.contains($0) } }
    if mentions("short", "brief", "concise", "less detail", "too long") {
      brevity = .concise
    } else if mentions("detail", "longer", "expand") {
      brevity = .detailed
    } else if mentions("balanced") {
      brevity = .balanced
    }
    if mentions("less direct", "gentler", "softer") {
      directness = max(0, directness - 0.2)
    } else if mentions("direct", "blunt") {
      directness = min(1, directness + 0.2)
    }
    if mentions("table") {
      preferTables = !mentions("no table", "avoid table", "without table", "don't use table")
    }
    if mentions("code first", "code-first", "explanation first") {
      preferCodeFirst = !mentions("no code", "avoid code", "explanation first")
    }
    if !toneNotes.contains(feedback) { toneNotes.append(feedback) }
    updatedAt = Date()
  }
}
extension AlenaMemoryVault {
  public mutating func add(_ fact: AlenaMemoryFact) {
    if !facts.contains(where: { $0.id == fact.id }) { facts.append(fact) }
  }
  public mutating func update(_ fact: AlenaMemoryFact) {
    if let i = facts.firstIndex(where: { $0.id == fact.id }) {
      facts[i] = fact
      facts[i].updatedAt = Date()
    }
  }
  public mutating func togglePin(id: String) {
    if let i = facts.firstIndex(where: { $0.id == id }) {
      facts[i].pinned.toggle()
      facts[i].updatedAt = Date()
    }
  }
  public mutating func forget(id: String) { facts.removeAll { $0.id == id } }
  public func filter(scope: AlenaMemoryScope? = nil, query: String = "") -> [AlenaMemoryFact] {
    facts.filter {
      (scope == nil || $0.scope == scope)
        && (query.isEmpty || $0.content.localizedCaseInsensitiveContains(query))
    }
  }
  public func topRelevant(for query: String, limit: Int = 5) -> [AlenaMemoryFact] {
    func terms(_ s: String) -> Set<Substring> {
      Set(s.lowercased().split { !$0.isLetter && !$0.isNumber })
    }
    let keywords = terms(query)
    return facts.compactMap { fact -> (AlenaMemoryFact, Int)? in
      let hits = keywords.intersection(terms(fact.content)).count
      return hits > 0 || fact.pinned || keywords.isEmpty ? (fact, hits) : nil
    }.sorted { a, b in
      if a.0.pinned != b.0.pinned { return a.0.pinned }
      if a.1 != b.1 { return a.1 > b.1 }
      return a.0.confidence > b.0.confidence
    }.prefix(max(0, limit)).map { $0.0 }
  }
}

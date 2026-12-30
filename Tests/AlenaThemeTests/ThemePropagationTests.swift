import AppKit
import MissionControl
import SwiftUI
import XCTest
@testable import AlenaTheme

/// Hosts a small tab tree built from the shipped `Alena.*` tokens and changes the theme through `ThemeManager`.
@MainActor
final class ThemePropagationTests: XCTestCase {
    func testThemeChangeRecoloursEveryViewWithoutRebuildingTheTabHost() throws {
        let suite = "alena.theme.\(UUID())", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let original = Alena.palette
        defer { Alena.palette = original; defaults.removePersistentDomain(forName: suite) }
        let manager = ThemeManager(defaults: defaults)
        manager.theme = .oled

        let log = DrawLog()
        let host = NSHostingView(rootView: TabHost(log: log))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 600), styleMask: [], backing: .buffered, defer: false)
        window.contentView = host
        let views: Set = ["header", "scroll", "card", "plain row", "lazy row", "geometry", "timeline", "canvas", "badge", "modifier"]
        settle(host) { Set(log.drawn.keys) == views }
        XCTAssertEqual(Set(log.drawn.keys), views)
        let identity = try XCTUnwrap(log.identity)

        for theme in [AlenaProTheme.slate, .emerald, .amber, .obsidian, .oled] {
            manager.theme = theme
            let expected = AlenaPalette.forTheme(theme)
            settle(host) { log.drawn.values.allSatisfy { $0 == expected } }
            for view in views.sorted() { XCTAssertEqual(log.drawn[view], expected, "\(view) kept the old colours in \(theme)") }
            XCTAssertEqual(AlenaProTheme.stored(defaults.string(forKey: AlenaProTheme.storageKey)), theme)
        }
        XCTAssertEqual(log.identity, identity, "the tab host was rebuilt, which loses drafts and scroll position")
        XCTAssertEqual(log.appearances, 1)
        XCTAssertEqual(log.draft, "half-typed note")
    }

    /// Two ways the app could lose this again: rebuilding the shell per theme, or storing a token outside a view body.
    func testAppSourcesNeitherRekeyOnThemeNorStoreTokens() throws {
        let ui = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UI")
        let files = try FileManager.default.contentsOfDirectory(at: ui, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 40)
        let rekey = try Regex(#"\.id\([^)\n]*theme"#).ignoresCase()
        let stored = try Regex(#"static (let|var) \w+(\s*:\s*[^={\n]+)?\s*=\s*[^{\n]*\bAlena\.(palette|bg|card|cardRaised|hairline|text|textMuted|textDim|green|red|amber|cyan|violet)\b"#)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertNil(text.firstMatch(of: rekey), file.lastPathComponent)
            XCTAssertNil(text.firstMatch(of: stored), file.lastPathComponent)
        }
    }

    private func settle(_ host: NSView, until done: () -> Bool) {
        let deadline = Date() + 5
        repeat {
            host.layoutSubtreeIfNeeded()
            host.display()
            RunLoop.main.run(until: Date() + 0.02)
        } while !done() && Date() < deadline
    }
}

/// The palette each view last drew with. Not observable, so it never causes a redraw itself.
@MainActor
private final class DrawLog {
    var drawn: [String: AlenaPalette] = [:]
    var identity: UUID?
    var appearances = 0
    var draft = ""
    func mark(_ view: String) { drawn[view] = Alena.palette }
}

/// Same shape as RootView: a header beside a tab host whose screens draw inside nested containers.
private struct TabHost: View {
    let log: DrawLog
    var body: some View {
        VStack {
            Header(log: log)
            TabView { Screen(log: log).tabItem { Text("Portfolio") } }
        }
    }
}

private struct Header: View {
    let log: DrawLog
    var body: some View {
        let _ = log.mark("header")
        Text("Portfolio").foregroundStyle(Alena.text)
    }
}

private struct Screen: View {
    let log: DrawLog
    @State private var identity = UUID()
    @State private var draft = ""
    var body: some View {
        let _ = (log.identity = identity, log.draft = draft)
        ScrollBox(log: log) {
            Card(log: log)
            PlainRow(log: log)
            LazyVGrid(columns: [GridItem(.flexible())]) {
                ForEach(0..<2, id: \.self) { _ in
                    let _ = log.mark("lazy row")
                    Color.clear.frame(height: 4)
                }
            }
            BadgeRow(log: log)
            Text("modified").modifier(Outline(log: log))
        }
        .onAppear { log.appearances += 1; draft = "half-typed note" }
    }
}

private struct ScrollBox<Content: View>: View {
    let log: DrawLog
    @ViewBuilder var content: () -> Content
    var body: some View {
        GeometryReader { _ in
            let _ = log.mark("scroll")
            ScrollView { VStack { content() } }
        }
    }
}

/// Reads tokens only inside container closures, as the meters, clocks and link diagrams do.
private struct Card: View {
    let log: DrawLog
    var body: some View {
        let _ = log.mark("card")
        VStack {
            Bar(log: log)
            Clock(log: log)
            Diagram(log: log)
        }
    }
}

private struct Bar: View {
    let log: DrawLog
    var body: some View {
        GeometryReader { _ in
            let _ = log.mark("geometry")
            Capsule().fill(Alena.cyan)
        }
        .frame(height: 6)
    }
}

private struct Clock: View {
    let log: DrawLog
    var body: some View {
        TimelineView(.periodic(from: .now, by: 3600)) { _ in
            let _ = log.mark("timeline")
            Text("9:30").foregroundStyle(Alena.textDim)
        }
    }
}

private struct Diagram: View {
    let log: DrawLog
    var body: some View {
        Canvas { context, size in
            MainActor.assumeIsolated { log.mark("canvas") }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Alena.green))
        }
        .frame(width: 20, height: 20)
    }
}

/// No store and unchanged inputs, so nothing but the token itself can cause a redraw.
private struct PlainRow: View {
    let log: DrawLog
    var body: some View {
        let _ = log.mark("plain row")
        Text("SPY").foregroundStyle(Alena.textMuted)
    }
}

private struct BadgeRow: View {
    let log: DrawLog
    var body: some View { ColourBadge(log: log) }
}

/// Takes its colour as a default argument, like `Badge` and `MetricRow`.
private struct ColourBadge: View {
    let log: DrawLog
    var colour: Color = Alena.bg
    var body: some View {
        let _ = (log.drawn["badge"] = AlenaProTheme.allCases.map(AlenaPalette.forTheme).first { $0.bg == colour && $0 == Alena.palette })
        Text("LONG").foregroundStyle(colour)
    }
}

private struct Outline: ViewModifier {
    let log: DrawLog
    func body(content: Content) -> some View {
        let _ = log.mark("modifier")
        content.overlay(Rectangle().stroke(Alena.hairline))
    }
}

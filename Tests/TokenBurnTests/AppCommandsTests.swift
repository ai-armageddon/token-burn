import AppKit
import Testing
@testable import TokenBurn

@MainActor
struct AppCommandsTests {
    @Test func deckAndStatusMenusHaveSeparateRestartAndQuitCommands() throws {
        let application = NSApplication.shared
        let commands = AppCommands()
        let deck = NSMenu()
        let status = NSMenu()
        status.addItem(withTitle: "Refresh Usage", action: nil, keyEquivalent: "")
        status.addItem(.separator())
        commands.addItems(to: deck)
        commands.addItems(to: status)

        #expect(deck.items.map(\.title) == ["Restart Token Burn", "Quit Token Burn"])
        #expect(status.items.map(\.title) == ["Refresh Usage", "", "Restart Token Burn", "Quit Token Burn"])
        for menu in [deck, status] {
            let restart = try #require(menu.item(withTitle: "Restart Token Burn"))
            #expect(restart.target === commands)
            #expect(commands.responds(to: restart.action))
            #expect(restart.keyEquivalent.isEmpty)
            let quit = try #require(menu.item(withTitle: "Quit Token Burn"))
            #expect(quit.target === application)
            #expect(quit.action == #selector(NSApplication.terminate(_:)))
            #expect(quit.keyEquivalent == "q")
            #expect(quit.keyEquivalentModifierMask == .command)
        }
    }
}

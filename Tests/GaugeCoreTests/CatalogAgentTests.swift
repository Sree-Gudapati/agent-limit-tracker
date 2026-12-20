import Testing
@testable import GaugeCore

@Test func catalogNamesAndCommandsRoundTrip() {
    #expect(CatalogAgent.featured.map(\.id) == ["copilot", "muse", "cursor", "grok"])
    #expect(Set(CatalogAgent.all.map(\.id)).count == 26)
    #expect(Set(CatalogAgent.builtIns.map(\.id)) == Set(AgentDiscovery.commands.keys))
    for agent in CatalogAgent.all {
        #expect(CatalogAgent.match(agent.command) == agent)
        #expect(CatalogAgent.match(agent.name) == agent)
    }
}

@Test func catalogMatchesAliasesSubsequencesAndTypos() {
    for (query, id) in [
        ("cluade", "claude"), ("opencode cli", "opencode"), ("opncode", "opencode"),
        ("gemni", "gemini"), ("cursr", "cursor"), ("co pilot", "copilot"),
        ("grokbuild", "grok"), ("herms", "hermes"), ("kilo-code", "kilo"),
        ("misral vibe", "vibe"), ("open hands", "openhands"), ("qwen coder", "qwen"),
        (" PI  ", "pi"), ("Pi Coding Agent", "pi"), ("GitHub_Copilot CLI", "copilot"),
        ("Goose runner", "goose"), ("opncd", "opencode"), ("opncde", "opencode"),
        ("Meta Muse", "muse"), ("cursor-agent", "cursor"), ("Oh My Pi", "omp"),
    ] {
        #expect(CatalogAgent.match(query)?.id == id, "\(query)")
    }
}

@Test func catalogRejectsUncertainShortAndUnrelatedNames() {
    for query in ["", "  ", "✨", "P", "pie", "IP", "am", "Ample", "Ample CLI", "CLI",
                  "kixo", "My Harness", "Open", "Custom Agent", "my local script"] {
        #expect(CatalogAgent.match(query) == nil, "\(query)")
    }
}

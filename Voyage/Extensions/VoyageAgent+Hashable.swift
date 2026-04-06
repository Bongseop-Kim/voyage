// VoyageAgent Identifiable/Hashable conformance — required for List(selection:)
extension VoyageAgent: Identifiable, Hashable, Equatable {
    static func == (lhs: VoyageAgent, rhs: VoyageAgent) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

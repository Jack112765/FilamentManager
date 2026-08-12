struct UnsupportedCFSProvider: CFSStatusProviding {
    func currentSlots() async throws -> CFSAvailability {
        .unsupported
    }
}


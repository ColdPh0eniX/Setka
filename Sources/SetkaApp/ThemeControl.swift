import SetkaCore

@MainActor
extension AppState {
    func themeControl(_ request: IPCThemeRequest, actor: SetkaActor, reason: String?) -> IPCResponse {
        // An assistant can use the bundled CLI. Its default human attribution
        // does not grant permission to write a theme or omit the explanation.
        let caller: SetkaActor = switch actor {
        case .human, .agent: .agent
        case .lana: .lana
        case .file, .unknown: .unknown
        }
        let access = ControlGate.refusal(actor: caller, controlMode: controlMode)
            ?? (workshopStorageReady && settingsPreview == nil ? nil : IPCRefusal.busy)
        let before = settings
        let proposal = request.proposal(for: before)
        let error = proposal?.themeStyle.validationError
        var refusal: IPCRefusal?
        if error != nil {
            refusal = .limit
        } else if request.action.writes, let proposal {
            if access == .busy {
                refusal = .busy
            } else {
                // Use normal permission checks, snapshots, journal and undo,
                // including a journal entry for denied writes.
                let explanation = ReasonGate.sanitized(reason) == nil ? nil : reason
                refusal = applySettings(proposal, persist: true, actor: caller, reason: explanation)
            }
        }
        let receipt = IPCThemeReceipt(action: request.action, before: before, after: settings,
                                      proposal: proposal, accessRefusal: access,
                                      refusal: refusal, validationError: error)
        return IPCResponse(ok: receipt.ok, refusal: receipt.refusal, theme: receipt)
    }
}

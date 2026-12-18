import SetkaCore

@MainActor
extension AppState {
    /// This route is for assistants, including those invoking the bundled CLI.
    /// The CLI's ordinary human attribution must not bypass the switch or the
    /// reason requirement. Only the settings UI can grant control mode.
    func workshopControl(_ action: IPCWorkshopAction, actor: SetkaActor, reason: String?) -> IPCResponse {
        let caller: SetkaActor
        switch actor {
        case .agent, .human: caller = .agent
        case .lana: caller = .lana
        case .file, .unknown: caller = .unknown
        }
        let access = ControlGate.refusal(actor: caller, controlMode: controlMode)
            ?? (workshopStorageReady ? nil : IPCRefusal.busy)
        let before = settings.showWorkshop
        var refusal: IPCRefusal?
        if let target = action.target {
            // Validate the untruncated explanation, but treat all-control text as absent.
            let explanation = ReasonGate.sanitized(reason) == nil ? nil : reason
            if action.dryRun {
                refusal = access ?? ReasonGate.refusal(actor: caller, reason: explanation)
            } else if access == .busy {
                refusal = .busy
            } else {
                var next = settings
                next.showWorkshop = target
                // Reuse the normal gate, snapshot, settings persistence, journal
                // (including refusals) and undo. Reapplying the same target is a no-op.
                refusal = applySettings(next, persist: true, actor: caller, reason: explanation)
            }
        }
        let receipt = IPCWorkshopReceipt(action: action, before: before, after: settings.showWorkshop,
                                         selectedCount: WorkshopPresentation.visible(workshopApps).count,
                                         accessRefusal: access, operationRefusal: refusal)
        return IPCResponse(ok: receipt.ok, refusal: receipt.ok ? nil : receipt.refusal,
                           workshop: receipt)
    }
}

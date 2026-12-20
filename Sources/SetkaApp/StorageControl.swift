import Foundation
import SetkaCore

@MainActor
extension AppState {
    /// IPCServer has already verified the peer UID. Even the bundled CLI is
    /// an assistant here, never a person confirming an import or a new root.
    func storageControl(_ request: IPCStorageRequest, actor: SetkaActor, reason: String?) -> IPCResponse {
        let caller: SetkaActor
        switch actor {
        case .agent, .human: caller = .agent
        case .lana: caller = .lana
        case .unknown, .file: return .refused(.noPermission)
        }
        refreshStorageStatus()
        let access = ControlGate.refusal(actor: caller, controlMode: controlMode)
        let canOpen = access == nil && !storageBusy && overlayIsVisible && !showingWelcome
            && !showingInfo && !showPageManager && !textEditingIsActive && settingsPreview == nil
            && openGroupID == nil && folderDropPrompt == nil && !storageRequested
        let canTransfer = access == nil && storageTransferReady
        var refusal: IPCRefusal?
        var exportedPath: String?
        var counts: (matched: Int, missing: Int, added: Int)?

        if request.action != .status { refusal = access }
        if refusal == nil && request.action.needsReason {
            let explanation = ReasonGate.sanitized(reason) == nil ? nil : reason
            refusal = ReasonGate.refusal(actor: caller, reason: explanation)
        }
        if refusal == nil {
            switch request.action {
            case .status:
                break
            case .open:
                guard canOpen else { refusal = .busy; break }
                openSettingsPreview()
                storageRequested = true
            case .export, .preview:
                guard canTransfer else {
                    refusal = storageError != nil ? .corrupted : .busy
                    break
                }
                do {
                    if request.action == .export {
                        exportedPath = try exportForAgent(actor: caller, reason: reason).path
                    } else if let name = request.name {
                        let proposal = try previewForAgent(name: name, actor: caller, reason: nil)
                        counts = (proposal.matched, proposal.missing, proposal.added)
                    } else {
                        refusal = .noAuthority
                    }
                } catch {
                    refusal = .corrupted
                }
            }
        }

        let receipt = IPCStorageReceipt(
            action: request.action, storageHome: storageHome.path,
            storageDirectory: storageError == nil ? storageDirectory.path : nil,
            workshopLocation: workshopLocationError == nil ? workshopLocation?.path : nil,
            storageError: storageError != nil, workshopLocationError: workshopLocationError != nil,
            canOpen: canOpen, canTransfer: canTransfer, accessRefusal: access,
            exportedPath: exportedPath, preview: counts, refusal: refusal
        )
        return IPCResponse(ok: receipt.ok, refusal: refusal, storage: receipt)
    }
}

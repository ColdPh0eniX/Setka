import Foundation
import SetkaCore

/// Notices can outlive a language change, for example behind the settings panel.
enum LocalizedNotice {
    case text(String, String)
    case failure(Error)

    init(_ ru: String, _ en: String) { self = .text(ru, en) }

    var message: String {
        switch self {
        case .text(let ru, let en): L10n.text(ru, en)
        case .failure(let error): error.localizedDescription
        }
    }
}

@MainActor
extension AppState {
    func languageControl(_ request: IPCLanguageRequest, actor: SetkaActor, reason: String?) -> IPCResponse {
        // Bundled CLI calls have the same limits as external assistants.
        let caller: SetkaActor = switch actor {
        case .human, .agent: .agent
        case .lana: .lana
        case .file, .unknown: .unknown
        }
        let access = ControlGate.refusal(actor: caller, controlMode: controlMode)
            ?? (workshopStorageReady ? nil : IPCRefusal.busy)
        let before = settings.interfaceLanguage
        let explanation = ReasonGate.sanitized(reason) == nil ? nil : reason
        let refusal: IPCRefusal?
        switch request {
        case .status:
            refusal = nil
        case .preview:
            refusal = access ?? ReasonGate.refusal(actor: caller, reason: explanation)
        case .set(let choice):
            if access == .busy {
                refusal = .busy
            } else {
                var next = settings
                next.interfaceLanguage = choice
                // Recheck permission and reason at commit. Use the normal
                // settings snapshot, journal (including refusals) and undo.
                refusal = applySettings(next, persist: true, actor: caller, reason: explanation)
            }
        }
        let receipt = IPCLanguageReceipt(request: request, before: before, after: settings.interfaceLanguage,
                                         accessRefusal: access, operationRefusal: refusal)
        return IPCResponse(ok: receipt.ok, refusal: receipt.ok ? nil : receipt.refusal,
                           language: receipt)
    }
}

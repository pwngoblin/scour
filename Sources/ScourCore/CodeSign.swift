import Foundation
import Security

/// Static code-signature inspection via Security.framework (no `codesign` subprocess).
public struct SignInfo: Sendable, Hashable {
    public enum Kind: String, Sendable {
        case apple = "Apple"
        case appStore = "App Store"
        case developerID = "Developer ID"
        case otherCert = "Signed"
        case adhoc = "Ad-hoc"
        case unsigned = "Unsigned"
        case invalid = "Invalid signature"
        case missing = "Missing"
    }
    public let kind: Kind
    public let teamID: String?
    public let identifier: String?
    public let notarized: Bool

    public var isTrustedPublisher: Bool {
        kind == .apple || kind == .appStore || (kind == .developerID && notarized)
    }
    public var label: String {
        switch kind {
        case .developerID: return notarized ? "Developer ID · Notarized" : "Developer ID · Not notarized"
        default: return kind.rawValue
        }
    }
}

public enum CodeSign {
    // SecCSFlags raw values (Security/CSCommon.h)
    private static let checkAllArch: UInt32 = 1 << 0
    private static let signingInfo: UInt32 = 1 << 1
    private static let doNotValidateResources: UInt32 = 1 << 2
    private static let adhocFlag: UInt32 = 0x0002   // kSecCodeSignatureAdhoc
    private static let errUnsigned: OSStatus = -67062 // errSecCSUnsigned

    private static func req(_ s: String) -> SecRequirement? {
        var r: SecRequirement?
        return SecRequirementCreateWithString(s as CFString, [], &r) == errSecSuccess ? r : nil
    }
    private static let rApple = req("anchor apple")
    private static let rAppStore = req("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists")
    private static let rDevID = req("anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists")
    private static let rNotarized = req("notarized")

    /// - Parameter deep: when false, skips sealed-resource validation (fast; fine for triage).
    public static func inspect(_ url: URL, deep: Bool = false) -> SignInfo {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return SignInfo(kind: .missing, teamID: nil, identifier: nil, notarized: false)
        }
        var codeRef: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &codeRef) == errSecSuccess, let code = codeRef else {
            return SignInfo(kind: .unsigned, teamID: nil, identifier: nil, notarized: false)
        }
        let vflags = SecCSFlags(rawValue: deep ? checkAllArch : doNotValidateResources)
        let status = SecStaticCodeCheckValidity(code, vflags, nil)

        var infoRef: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: signingInfo), &infoRef)
        let info = (infoRef as? [String: Any]) ?? [:]
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        let ident = info[kSecCodeInfoIdentifier as String] as? String
        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0

        if status == errUnsigned {
            return SignInfo(kind: .unsigned, teamID: nil, identifier: nil, notarized: false)
        }
        if status != errSecSuccess {
            return SignInfo(kind: .invalid, teamID: team, identifier: ident, notarized: false)
        }
        if flags & adhocFlag != 0 {
            return SignInfo(kind: .adhoc, teamID: nil, identifier: ident, notarized: false)
        }
        func satisfies(_ r: SecRequirement?) -> Bool {
            guard let r else { return false }
            return SecStaticCodeCheckValidity(code, vflags, r) == errSecSuccess
        }
        let notarized = satisfies(rNotarized)
        let kind: SignInfo.Kind
        if satisfies(rApple) { kind = .apple }
        else if satisfies(rAppStore) { kind = .appStore }
        else if satisfies(rDevID) { kind = .developerID }
        else { kind = .otherCert }
        return SignInfo(kind: kind, teamID: team, identifier: ident, notarized: notarized || kind == .apple || kind == .appStore)
    }
}

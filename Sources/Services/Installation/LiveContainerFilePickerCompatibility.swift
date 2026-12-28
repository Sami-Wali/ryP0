import Darwin
import Foundation
import ObjectiveC
import UIKit
import UniformTypeIdentifiers

// MARK: - Hosted document picker identity

/// Files validates the signed host's identity, rather than the guest bundle ID.
/// Keep this limited to DOCConfiguration, shared by SwiftUI import/export and
/// UIKit document pickers. Prepare only when the user requests Files, so an
/// incompatible picker runtime cannot prevent the guest from opening.
/// See LiveContainer's TweakLoader/DocumentPicker.m (fixFilePickerNew).
enum LiveContainerFilePickerCompatibility {
    private static let lock = NSLock()
    private static var installedClasses = Set<ObjectIdentifier>()

    @MainActor
    static func prepare() {
        let session = LiveContainerSession.current
        guard session.isHosted,
              let identifier = signedApplicationIdentifier(),
              bundleIdentifier(from: identifier) != nil else { return }

        // Some iOS versions load DocumentManager lazily. Initialize an unused
        // picker before looking up its configuration class; never present it.
        if NSClassFromString("DOCConfiguration") == nil {
            _ = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: false)
        }
        install(session: session, applicationIdentifier: identifier,
                configurationClass: NSClassFromString("DOCConfiguration"))
    }

    // MARK: - Guarded runtime bridge

    @discardableResult
    static func install(session: LiveContainerSession, applicationIdentifier: String?,
                        configurationClass: AnyClass?) -> Bool {
        guard session.isHosted,
              let hostIdentifier = bundleIdentifier(from: applicationIdentifier),
              let configurationClass else { return false }

        lock.lock()
        defer { lock.unlock() }
        let classID = ObjectIdentifier(configurationClass)
        guard !installedClasses.contains(classID) else { return true }

        let selector = NSSelectorFromString("setHostIdentifier:")
        guard let method = class_getInstanceMethod(configurationClass, selector),
              method_getNumberOfArguments(method) == 3,
              let encoding = method_getTypeEncoding(method) else { return false }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard let argumentType = method_copyArgumentType(method, 2) else { return false }
        defer { free(argumentType) }
        guard String(cString: returnType) == "v",
              String(cString: argumentType).hasPrefix("@") else { return false }

        typealias Setter = @convention(c) (AnyObject, Selector, NSString?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let replacement: @convention(block) (AnyObject, NSString?) -> Void = { configuration, _ in
            // Preserve any existing host hook and always call the original setter.
            original(configuration, selector, hostIdentifier as NSString)
        }
        let implementation = imp_implementationWithBlock(replacement)
        // If the setter is inherited, add an override rather than modifying the
        // superclass. A second prepare() must not wrap our replacement again.
        class_replaceMethod(configurationClass, selector, implementation, encoding)
        installedClasses.insert(classID)
        return true
    }

    // MARK: - Signed process identity

    @MainActor
    static var hasStandaloneSigningMismatch: Bool {
        guard !LiveContainerSession.current.isHosted else { return false }
        return signingIdentityDoesNotMatchBundle(signedApplicationIdentifier(), bundleID: Bundle.main.bundleIdentifier)
    }

    static func signingIdentityDoesNotMatchBundle(_ applicationIdentifier: String?, bundleID: String?) -> Bool {
        guard let applicationIdentifier, !applicationIdentifier.isEmpty, let bundleID else { return false }
        return bundleIdentifier(from: applicationIdentifier) != bundleID
    }

    static func bundleIdentifier(from applicationIdentifier: String?) -> String? {
        guard let applicationIdentifier else { return nil }
        let components = applicationIdentifier.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        guard components.count >= 2,
              components.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return nil }
        // Strip only the App ID prefix; preserve every component of the bundle ID.
        return components.dropFirst().joined(separator: ".")
    }

    private static func signedApplicationIdentifier() -> String? {
        // SecTask declarations are not exposed by the iOS SDK. Read the actual
        // process entitlement instead of trusting the guest's spoofed Info.plist.
        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY) else { return nil }
        defer { dlclose(security) }
        typealias CreateTask = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
        typealias CopyEntitlement = @convention(c) (CFTypeRef, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFTypeRef>?
        guard let createSymbol = dlsym(security, "SecTaskCreateFromSelf"),
              let entitlementSymbol = dlsym(security, "SecTaskCopyValueForEntitlement") else { return nil }
        let createTask = unsafeBitCast(createSymbol, to: CreateTask.self)
        let copyEntitlement = unsafeBitCast(entitlementSymbol, to: CopyEntitlement.self)
        guard let task = createTask(nil)?.takeRetainedValue(),
              let value = copyEntitlement(task, "application-identifier" as CFString, nil)?.takeRetainedValue(),
              CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return value as? String
    }
}

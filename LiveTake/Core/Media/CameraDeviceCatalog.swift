import Foundation

enum CameraBrand: String, CaseIterable, Codable, Sendable {
    case apple
    case dji
    case sony
    case canon
    case nikon
    case fujifilm
    case leica
    case ricoh
    case hasselblad
    case panasonic
    case olympus
    case insta360
    case gopro
    case xiaomi
    case oppo
    case vivo
    case huawei
    case honor
    case samsung
    case google
    case other
    case unknown

    var displayName: String {
        switch self {
        case .apple: return "Apple"
        case .dji: return "DJI"
        case .sony: return "Sony"
        case .canon: return "Canon"
        case .nikon: return "Nikon"
        case .fujifilm: return "FUJIFILM"
        case .leica: return "Leica"
        case .ricoh: return "RICOH"
        case .hasselblad: return "Hasselblad"
        case .panasonic: return "LUMIX"
        case .olympus: return "OM SYSTEM"
        case .insta360: return "Insta360"
        case .gopro: return "GoPro"
        case .xiaomi: return "Xiaomi"
        case .oppo: return "OPPO"
        case .vivo: return "vivo"
        case .huawei: return "HUAWEI"
        case .honor: return "HONOR"
        case .samsung: return "Samsung"
        case .google: return "Google"
        case .other: return "相机"
        case .unknown: return "无拍摄设备"
        }
    }
}

enum DeviceVisualForm: String, Codable, Sendable {
    case iphoneProBar
    case iphoneProSquare
    case iphoneDualVertical
    case iphoneDualDiagonal
    case iphoneSingle
    case ipad
    case djiAction
    case djiPocket
    case djiDrone
    case leicaRangefinder
    case fujifilmRetro
    case mirrorlessDSLR
    case ricohCompact
    case insta360
    case gopro
    case phoneCircularModule
    case phonePixelBar
    case phoneSamsungColumn
    case genericPhone
    case genericCamera
    case none
}

enum DeviceIconStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case brandLogo = "品牌标志"
    case deviceAppearance = "产品宣传图"

    var id: String { rawValue }
}

struct NormalizedCameraDevice: Hashable, Codable, Sendable {
    let brand: CameraBrand
    let displayName: String
    let shortBadgeLabel: String
    let visualForm: DeviceVisualForm
    let isUnknown: Bool
    let allowOnlineProductLookup: Bool
    let rawMake: String?
    let rawModel: String?

    init(
        brand: CameraBrand,
        displayName: String,
        shortBadgeLabel: String,
        visualForm: DeviceVisualForm,
        isUnknown: Bool,
        allowOnlineProductLookup: Bool = true,
        rawMake: String?,
        rawModel: String?
    ) {
        self.brand = brand
        self.displayName = displayName
        self.shortBadgeLabel = shortBadgeLabel
        self.visualForm = visualForm
        self.isUnknown = isUnknown
        self.allowOnlineProductLookup = allowOnlineProductLookup
        self.rawMake = rawMake
        self.rawModel = rawModel
    }

    var isPhoneOrTablet: Bool {
        guard !isUnknown else { return false }
        switch brand {
        case .apple, .huawei, .honor, .xiaomi, .oppo, .vivo, .samsung, .google:
            return true
        default:
            return false
        }
    }
}

enum CameraDeviceCatalog {
    static let unknownDevice = NormalizedCameraDevice(
        brand: .unknown,
        displayName: "无拍摄设备",
        shortBadgeLabel: "无",
        visualForm: .none,
        isUnknown: true,
        allowOnlineProductLookup: false,
        rawMake: nil,
        rawModel: nil
    )

    static func sanitizeDeviceField(_ raw: String?) -> String {
        guard let raw else { return "" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .filter { !$0.isNewline && !$0.unicodeScalars.allSatisfy { CharacterSet.controlCharacters.contains($0) } }
        guard !trimmed.isEmpty else { return "" }

        let alnumOnly = trimmed.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        guard !alnumOnly.isEmpty else { return "" }

        let lower = trimmed.lowercased()
        if placeholderBlocklist.contains(lower) {
            return ""
        }
        if looksLikeRandomGarbageToken(trimmed) {
            return ""
        }
        return trimmed
    }

    private static let placeholderBlocklist: Set<String> = [
        "default phone", "default camera", "default", "unknown", "unknown device",
        "none", "null", "nil", "n/a", "na", "undefined", "generic",
        "camera", "phone", "mobile", "android", "smartphone", "screenshot",
        "digital camera", "digital still camera"
    ]

    private static let knownTokenPrefixes: [String] = [
        "iphone", "ipad", "ilce-", "ilme-", "dsc-", "zv-", "sm-",
        "dji", "fc", "ot", "ac0", "dc-", "dmc-", "eos", "om-",
        "hero", "insta360", "osmo", "pixel", "galaxy", "pura", "mate",
        "xiaomi", "redmi", "oppo", "vivo", "honor", "huawei", "leica", "nikon"
    ]

    private static func looksLikeRandomGarbageToken(_ token: String) -> Bool {
        if token.contains(" ") || token.count < 12 { return false }
        let lower = token.lowercased()
        if knownTokenPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return false
        }
        if token.hasSuffix("=") || token.contains("+") || token.contains("/") {
            return true
        }
        let hexSet = CharacterSet(charactersIn: "0123456789abcdefABCDEF-")
        if token.count >= 16 && token.unicodeScalars.allSatisfy({ hexSet.contains($0) }) {
            return true
        }
        var transitions = 0
        var prevIsUpper: Bool?
        for scalar in token.unicodeScalars where CharacterSet.letters.contains(scalar) {
            let isUpper = CharacterSet.uppercaseLetters.contains(scalar)
            if let prev = prevIsUpper, prev != isUpper {
                transitions += 1
            }
            prevIsUpper = isUpper
        }
        return transitions >= 4
    }

    static func normalize(
        make: String?,
        model: String?,
        software: String? = nil,
        lensModel: String? = nil
    ) -> NormalizedCameraDevice {
        let rawMake = sanitizeDeviceField(make)
        let rawModel = sanitizeDeviceField(model)
        let rawSoftware = sanitizeDeviceField(software)

        let lowerMake = rawMake.lowercased()
        let lowerModel = rawModel.lowercased()
        let lowerSoft = rawSoftware.lowercased()
        let combined = "\(lowerMake) \(lowerModel) \(lowerSoft)"

        if rawMake.isEmpty && rawModel.isEmpty {
            if let lensInferred = inferDeviceFromLensModel(lensModel) {
                return lensInferred
            }
            if let softInferred = inferFromSoftwareOnly(rawSoftware) {
                return softInferred
            }
            return unknownDevice
        }

        let isBareAppleModel = lowerModel == "iphone" || lowerModel == "apple iphone" || lowerModel == "ipad"
        if (rawModel.isEmpty || isBareAppleModel), let lensInferred = inferDeviceFromLensModel(lensModel) {
            let inferredLower = lensInferred.displayName.lowercased()
            if inferredLower != "iphone" && inferredLower != "apple iphone" && inferredLower != "ipad" {
                return lensInferred
            }
        }

        // 1. DJI
        if lowerMake.contains("dji")
            || lowerModel.hasPrefix("dji")
            || djiCodes[rawModel.uppercased()] != nil
            || lowerModel.hasPrefix("fc") && djiCodes[rawModel.uppercased()] != nil
            || lowerModel.hasPrefix("ot") && djiCodes[rawModel.uppercased()] != nil
            || lowerModel.hasPrefix("ac0") && djiCodes[rawModel.uppercased()] != nil
            || lowerSoft.contains("dji") {
            return normalizeDJI(rawMake: rawMake, rawModel: rawModel, rawSoftware: rawSoftware)
        }

        // 2. Apple
        if lowerMake == "apple" || lowerModel.hasPrefix("iphone") || lowerModel.hasPrefix("ipad") {
            return normalizeApple(rawMake: rawMake, rawModel: rawModel)
        }

        // 3. Sony
        if lowerMake.contains("sony") || lowerModel.hasPrefix("ilce-") || lowerModel.hasPrefix("ilme-") || lowerModel.hasPrefix("zv-") || lowerModel.hasPrefix("dsc-") {
            return normalizeSony(rawMake: rawMake, rawModel: rawModel)
        }

        // 4. Canon
        if lowerMake.contains("canon") || lowerModel.hasPrefix("eos ") || lowerModel.hasPrefix("powershot") {
            return normalizeCanon(rawMake: rawMake, rawModel: rawModel)
        }

        // 5. Nikon
        if lowerMake.contains("nikon") || lowerModel.hasPrefix("nikon ") || lowerModel.hasPrefix("z ") || lowerModel.hasPrefix("z_") {
            return normalizeNikon(rawMake: rawMake, rawModel: rawModel)
        }

        // 6. Fujifilm
        if lowerMake.contains("fuji") || lowerModel.hasPrefix("x-") || lowerModel.hasPrefix("x100") || lowerModel.hasPrefix("gfx") {
            return normalizeFujifilm(rawMake: rawMake, rawModel: rawModel)
        }

        // 7. Leica
        if lowerMake.contains("leica") || lowerModel.hasPrefix("leica") {
            let name = deduplicatedName(brandPrefix: "Leica", make: "Leica", model: rawModel)
            return NormalizedCameraDevice(
                brand: .leica,
                displayName: name,
                shortBadgeLabel: "Leica",
                visualForm: .leicaRangefinder,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 8. Ricoh
        if lowerMake.contains("ricoh") || lowerModel.contains("gr ") || lowerModel.hasPrefix("gr") && lowerMake.contains("ricoh") {
            let clean = normalizeRicohModel(rawModel)
            return NormalizedCameraDevice(
                brand: .ricoh,
                displayName: clean,
                shortBadgeLabel: "GR",
                visualForm: .ricohCompact,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 9. Hasselblad
        if lowerMake.contains("hasselblad") || lowerModel.hasPrefix("x1d") || lowerModel.hasPrefix("x2d") || lowerModel.hasPrefix("907x") {
            let name = deduplicatedName(brandPrefix: "Hasselblad", make: "Hasselblad", model: rawModel)
            return NormalizedCameraDevice(
                brand: .hasselblad,
                displayName: name,
                shortBadgeLabel: "H",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 10. Panasonic / LUMIX
        if lowerMake.contains("panasonic") || lowerModel.hasPrefix("dc-") || lowerModel.hasPrefix("dmc-") || lowerModel.contains("lumix") {
            let name = normalizePanasonic(rawModel: rawModel)
            return NormalizedCameraDevice(
                brand: .panasonic,
                displayName: name,
                shortBadgeLabel: "LUMIX",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 11. Olympus / OM System
        if lowerMake.contains("olympus") || lowerMake.contains("om digital") || lowerMake.contains("om system") || lowerModel.hasPrefix("om-") || lowerModel.hasPrefix("e-m") {
            let name = normalizeOlympus(rawModel: rawModel)
            return NormalizedCameraDevice(
                brand: .olympus,
                displayName: name,
                shortBadgeLabel: "OM",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 12. Insta360
        if combined.contains("insta360") || lowerModel.hasPrefix("x3") && lowerMake.contains("arashi") || lowerMake.contains("arashi vision") {
            let name = normalizeInsta360(rawModel: rawModel)
            return NormalizedCameraDevice(
                brand: .insta360,
                displayName: name,
                shortBadgeLabel: "360",
                visualForm: .insta360,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 13. GoPro
        if lowerMake.contains("gopro") || lowerModel.hasPrefix("hero") {
            let name = deduplicatedName(brandPrefix: "GoPro", make: "GoPro", model: rawModel)
            return NormalizedCameraDevice(
                brand: .gopro,
                displayName: name,
                shortBadgeLabel: "GoPro",
                visualForm: .gopro,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 14. Xiaomi / Redmi
        if lowerMake.contains("xiaomi") || lowerMake.contains("redmi") || xiaomiModels[rawModel.uppercased()] != nil {
            let name = xiaomiModels[rawModel.uppercased()]
                ?? deduplicatedName(brandPrefix: "Xiaomi", make: rawMake.isEmpty ? "Xiaomi" : rawMake, model: rawModel)
            return NormalizedCameraDevice(
                brand: .xiaomi,
                displayName: name,
                shortBadgeLabel: "MI",
                visualForm: .phoneCircularModule,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 15. OPPO / OnePlus
        if lowerMake.contains("oppo") || oppoModels[rawModel.uppercased()] != nil {
            let name = oppoModels[rawModel.uppercased()]
                ?? deduplicatedName(brandPrefix: "OPPO", make: "OPPO", model: rawModel)
            return NormalizedCameraDevice(
                brand: .oppo,
                displayName: name,
                shortBadgeLabel: "OPPO",
                visualForm: .phoneCircularModule,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 16. vivo
        if lowerMake.contains("vivo") || vivoModels[rawModel.uppercased()] != nil {
            let name = vivoModels[rawModel.uppercased()]
                ?? deduplicatedName(brandPrefix: "vivo", make: "vivo", model: rawModel)
            return NormalizedCameraDevice(
                brand: .vivo,
                displayName: name,
                shortBadgeLabel: "vivo",
                visualForm: .phoneCircularModule,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 17. HUAWEI
        if lowerMake.contains("huawei") {
            let name = deduplicatedName(brandPrefix: "HUAWEI", make: "HUAWEI", model: rawModel)
            return NormalizedCameraDevice(
                brand: .huawei,
                displayName: name,
                shortBadgeLabel: "HUAWEI",
                visualForm: .phoneCircularModule,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 17b. HONOR
        if lowerMake.contains("honor") || honorModels[rawModel.uppercased()] != nil {
            let name = honorModels[rawModel.uppercased()]
                ?? deduplicatedName(brandPrefix: "HONOR", make: "HONOR", model: rawModel)
            return NormalizedCameraDevice(
                brand: .honor,
                displayName: name,
                shortBadgeLabel: "HONOR",
                visualForm: .phoneCircularModule,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 18. Samsung
        if lowerMake.contains("samsung") || lowerModel.hasPrefix("sm-") {
            let name = normalizeSamsung(rawModel: rawModel)
            return NormalizedCameraDevice(
                brand: .samsung,
                displayName: name,
                shortBadgeLabel: "Galaxy",
                visualForm: .phoneSamsungColumn,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // 19. Google Pixel
        if lowerMake.contains("google") || lowerModel.hasPrefix("pixel") {
            let name = deduplicatedName(brandPrefix: "Google", make: "Google", model: rawModel)
            return NormalizedCameraDevice(
                brand: .google,
                displayName: name,
                shortBadgeLabel: "Pixel",
                visualForm: .phonePixelBar,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // Generic fallback (do not trigger unverified online image search)
        let fallbackName = deduplicatedName(brandPrefix: rawMake, make: rawMake, model: rawModel)
        if fallbackName.isEmpty {
            return unknownDevice
        }
        return NormalizedCameraDevice(
            brand: .other,
            displayName: fallbackName,
            shortBadgeLabel: String(fallbackName.prefix(4)),
            visualForm: .genericCamera,
            isUnknown: false,
            allowOnlineProductLookup: false,
            rawMake: rawMake.nilIfEmpty,
            rawModel: rawModel.nilIfEmpty
        )
    }

    // MARK: - DJI

    private static let djiCodes: [String: (name: String, form: DeviceVisualForm)] = [
        "DJI004": ("DJI Osmo Action 5 Pro", .djiAction),
        "AC004": ("DJI Osmo Action 5 Pro", .djiAction),
        "OSMOACTION5PRO": ("DJI Osmo Action 5 Pro", .djiAction),
        "OSMO ACTION 5 PRO": ("DJI Osmo Action 5 Pro", .djiAction),
        "DJI003": ("DJI Osmo Action 4", .djiAction),
        "AC003": ("DJI Osmo Action 4", .djiAction),
        "OSMOACTION4": ("DJI Osmo Action 4", .djiAction),
        "OSMO ACTION 4": ("DJI Osmo Action 4", .djiAction),
        "DJI002": ("DJI Osmo Action 3", .djiAction),
        "AC002": ("DJI Osmo Action 3", .djiAction),
        "OSMOACTION3": ("DJI Osmo Action 3", .djiAction),
        "OSMO ACTION 3": ("DJI Osmo Action 3", .djiAction),
        "DJI001": ("DJI Action 2", .djiAction),
        "AC001": ("DJI Action 2", .djiAction),
        "OSMO ACTION": ("DJI Osmo Action", .djiAction),
        "OT310": ("DJI Osmo Pocket 3", .djiPocket),
        "PP-101": ("DJI Osmo Pocket 3", .djiPocket),
        "OSMOPOCKET3": ("DJI Osmo Pocket 3", .djiPocket),
        "OSMO POCKET 3": ("DJI Osmo Pocket 3", .djiPocket),
        "OT210": ("DJI Osmo Pocket 2", .djiPocket),
        "OSMO POCKET 2": ("DJI Osmo Pocket 2", .djiPocket),
        "OT110": ("DJI Osmo Pocket", .djiPocket),
        "FC8482": ("DJI Mini 4 Pro", .djiDrone),
        "FC3582": ("DJI Mini 3 Pro", .djiDrone),
        "FC3682": ("DJI Mini 3", .djiDrone),
        "FC7303": ("DJI Mini 2", .djiDrone),
        "FC7203": ("DJI Mavic Mini", .djiDrone),
        "FC8282": ("DJI Air 3", .djiDrone),
        "FC8671": ("DJI Air 3S", .djiDrone),
        "FC8672": ("DJI Air 3S", .djiDrone),
        "FC3411": ("DJI Air 2S", .djiDrone),
        "FC3170": ("DJI Mavic Air 2", .djiDrone),
        "FC4382": ("DJI Mavic 3 Pro", .djiDrone),
        "FC4370": ("DJI Mavic 3 Pro", .djiDrone),
        "FC3581": ("DJI Mavic 3", .djiDrone),
        "L2D-20C": ("DJI Mavic 3", .djiDrone),
        "L1D-20C": ("DJI Mavic 2 Pro", .djiDrone),
        "FC4170": ("DJI Avata 2", .djiDrone),
        "FC9113": ("DJI Flip", .djiDrone),
        "FC8811": ("DJI Neo", .djiDrone),
        "FC6310": ("DJI Phantom 4 Pro", .djiDrone),
        "FC330": ("DJI Phantom 4", .djiDrone),
        "FC220": ("DJI Mavic Pro", .djiDrone),
        "FC2103": ("DJI Mavic Air", .djiDrone)
    ]

    private static func normalizeDJI(rawMake: String, rawModel: String, rawSoftware: String) -> NormalizedCameraDevice {
        let upperModel = rawModel.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let hit = djiCodes[upperModel] {
            return NormalizedCameraDevice(
                brand: .dji,
                displayName: hit.name,
                shortBadgeLabel: "DJI",
                visualForm: hit.form,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        let compactModel = upperModel.replacingOccurrences(of: " ", with: "")
        let strippedCompact = compactModel.hasPrefix("DJI") && compactModel.count > 6
            ? String(compactModel.dropFirst(3))
            : compactModel
        if let hit = djiCodes[compactModel] ?? djiCodes[strippedCompact] {
            return NormalizedCameraDevice(
                brand: .dji,
                displayName: hit.name,
                shortBadgeLabel: "DJI",
                visualForm: hit.form,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        // Check software token hints (e.g. Action 5 Pro firmware or model embedded in software)
        let upperSoft = rawSoftware.uppercased()
        for (code, hit) in djiCodes where upperSoft.contains(code) {
            return NormalizedCameraDevice(
                brand: .dji,
                displayName: hit.name,
                shortBadgeLabel: "DJI",
                visualForm: hit.form,
                isUnknown: false,
                rawMake: rawMake.nilIfEmpty,
                rawModel: rawModel.nilIfEmpty
            )
        }

        let lower = upperModel.lowercased()
        let form: DeviceVisualForm
        if lower.contains("pocket") {
            form = .djiPocket
        } else if lower.contains("action") || lower.hasPrefix("ac") || lower.hasPrefix("dji0") {
            form = .djiAction
        } else {
            form = .djiDrone
        }

        let name = rawModel.isEmpty ? "DJI 相机" : deduplicatedName(brandPrefix: "DJI", make: "DJI", model: rawModel)
        return NormalizedCameraDevice(
            brand: .dji,
            displayName: name,
            shortBadgeLabel: "DJI",
            visualForm: form,
            isUnknown: false,
            allowOnlineProductLookup: !rawModel.isEmpty,
            rawMake: rawMake.nilIfEmpty,
            rawModel: rawModel.nilIfEmpty
        )
    }

    private static func inferFromSoftwareOnly(_ rawSoftware: String) -> NormalizedCameraDevice? {
        let lower = rawSoftware.lowercased()
        if lower.isEmpty { return nil }
        if lower.contains("dji") {
            return normalizeDJI(rawMake: "DJI", rawModel: "", rawSoftware: rawSoftware)
        }
        return nil
    }

    // MARK: - Apple

    private static let appleHardwareMap: [String: String] = [
        "iPhone19,1": "iPhone 18",
        "iPhone19,2": "iPhone 18 Plus",
        "iPhone19,3": "iPhone 18 Pro",
        "iPhone19,4": "iPhone 18 Pro Max",
        "iPhone18,1": "iPhone 17 Pro",
        "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17",
        "iPhone18,4": "iPhone 17 Air",
        "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus",
        "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus",
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13",
        "iPhone13,1": "iPhone 12 mini",
        "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max"
    ]

    private static func normalizeApple(rawMake: String, rawModel: String) -> NormalizedCameraDevice {
        let mapped = appleHardwareMap[rawModel] ?? rawModel
        let display = mapped.isEmpty ? "Apple iPhone" : mapped
        let lower = display.lowercased()

        let form: DeviceVisualForm
        if lower.contains("ipad") {
            form = .ipad
        } else if lower.contains("pro") {
            // iPhone 17/18/19/20+ Pro / Pro Max use wide camera plateau bar; 11..16 Pro use square 3-lens plateau
            if let gen = extractIPhoneGeneration(lower), gen >= 17 {
                form = .iphoneProBar
            } else {
                form = .iphoneProSquare
            }
        } else if lower == "iphone" || lower.contains("air") || lower.contains("16e") || lower.contains("se") || lower.contains("xr") {
            form = .iphoneSingle
        } else if let gen = extractIPhoneGeneration(lower), gen >= 16 {
            form = .iphoneDualVertical
        } else if let gen = extractIPhoneGeneration(lower), gen >= 13 {
            form = .iphoneDualDiagonal
        } else if lower.contains("iphone") {
            form = .iphoneDualVertical
        } else {
            form = .genericPhone
        }

        let gen = extractIPhoneGeneration(lower)
        // Original 2007 1st-gen iPhone legitimately reports EXIF Model = "iPhone"; allow product photo lookup for it.
        let isGenericApple = lower == "apple iphone" || lower == "ipad"
        let isUnrealFutureIPhone = (gen ?? 0) > 18

        return NormalizedCameraDevice(
            brand: .apple,
            displayName: display,
            shortBadgeLabel: "Apple",
            visualForm: form,
            isUnknown: false,
            allowOnlineProductLookup: !isGenericApple && !isUnrealFutureIPhone,
            rawMake: rawMake.nilIfEmpty,
            rawModel: rawModel.nilIfEmpty
        )
    }

    private static func extractIPhoneGeneration(_ lowerName: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "iphone\\s*(\\d{1,2})"),
              let match = regex.firstMatch(in: lowerName, range: NSRange(location: 0, length: lowerName.utf16.count)),
              let r = Range(match.range(at: 1), in: lowerName) else {
            return nil
        }
        return Int(lowerName[r])
    }

    // MARK: - Sony

    private static let sonyModels: [String: String] = [
        "ILCE-1": "Sony α1",
        "ILCE-1M2": "Sony α1 II",
        "ILCE-9M3": "Sony α9 III",
        "ILCE-9M2": "Sony α9 II",
        "ILCE-9": "Sony α9",
        "ILCE-7RM5": "Sony α7R V",
        "ILCE-7RM4": "Sony α7R IV",
        "ILCE-7RM4A": "Sony α7R IVA",
        "ILCE-7RM3": "Sony α7R III",
        "ILCE-7SM3": "Sony α7S III",
        "ILCE-7M4": "Sony α7 IV",
        "ILCE-7M3": "Sony α7 III",
        "ILCE-7M2": "Sony α7 II",
        "ILCE-7CM2": "Sony α7C II",
        "ILCE-7CR": "Sony α7CR",
        "ILCE-7C": "Sony α7C",
        "ILCE-6700": "Sony α6700",
        "ILCE-6600": "Sony α6600",
        "ILCE-6400": "Sony α6400",
        "ILCE-6100": "Sony α6100",
        "ILCE-6000": "Sony α6000",
        "ILME-FX3": "Sony FX3",
        "ILME-FX30": "Sony FX30",
        "ZV-E1": "Sony ZV-E1",
        "ZV-E10M2": "Sony ZV-E10 II",
        "ZV-E10": "Sony ZV-E10",
        "ZV-1M2": "Sony ZV-1 II",
        "ZV-1": "Sony ZV-1",
        "DSC-RX100M7": "Sony RX100 VII",
        "DSC-RX100M5A": "Sony RX100 VA"
    ]

    private static func normalizeSony(rawMake: String, rawModel: String) -> NormalizedCameraDevice {
        let upper = rawModel.uppercased()
        let name = sonyModels[upper] ?? deduplicatedName(brandPrefix: "Sony", make: "Sony", model: rawModel)
        return NormalizedCameraDevice(
            brand: .sony,
            displayName: name,
            shortBadgeLabel: "SONY",
            visualForm: .mirrorlessDSLR,
            isUnknown: false,
            rawMake: rawMake.nilIfEmpty,
            rawModel: rawModel.nilIfEmpty
        )
    }

    // MARK: - Canon / Nikon / Fuji / Others

    private static let canonModels: [String: String] = [
        "Canon EOS R5m2": "Canon EOS R5 Mark II",
        "Canon EOS R6m2": "Canon EOS R6 Mark II",
        "EOS R5m2": "Canon EOS R5 Mark II",
        "EOS R6m2": "Canon EOS R6 Mark II",
        "Canon EOS R5 C": "Canon EOS R5 C"
    ]

    private static func normalizeCanon(rawMake: String, rawModel: String) -> NormalizedCameraDevice {
        let mapped = canonModels[rawModel]
            ?? rawModel.replacingOccurrences(of: "m2", with: " Mark II")
        let name = deduplicatedName(brandPrefix: "Canon", make: "Canon", model: mapped)
        return NormalizedCameraDevice(
            brand: .canon,
            displayName: name,
            shortBadgeLabel: "Canon",
            visualForm: .mirrorlessDSLR,
            isUnknown: false,
            rawMake: rawMake.nilIfEmpty,
            rawModel: rawModel.nilIfEmpty
        )
    }

    private static let nikonModels: [String: String] = [
        "NIKON Z 9": "Nikon Z9",
        "NIKON Z 8": "Nikon Z8",
        "NIKON Z f": "Nikon Zf",
        "NIKON Z fc": "Nikon Zfc",
        "NIKON Z 6_3": "Nikon Z6 III",
        "NIKON Z 6_2": "Nikon Z6 II",
        "NIKON Z 7_2": "Nikon Z7 II",
        "NIKON Z 5": "Nikon Z5",
        "NIKON Z 50": "Nikon Z50",
        "NIKON Z 50_2": "Nikon Z50 II",
        "NIKON Z 30": "Nikon Z30"
    ]

    private static func normalizeNikon(rawMake: String, rawModel: String) -> NormalizedCameraDevice {
        let upper = rawModel.uppercased()
        let name: String
        if let hit = nikonModels.first(where: { $0.key.uppercased() == upper })?.value {
            name = hit
        } else {
            name = deduplicatedName(brandPrefix: "Nikon", make: "Nikon", model: rawModel)
        }
        return NormalizedCameraDevice(
            brand: .nikon,
            displayName: name,
            shortBadgeLabel: "Nikon",
            visualForm: .mirrorlessDSLR,
            isUnknown: false,
            rawMake: rawMake.nilIfEmpty,
            rawModel: rawModel.nilIfEmpty
        )
    }

    private static func normalizeFujifilm(rawMake: String, rawModel: String) -> NormalizedCameraDevice {
        let name = deduplicatedName(brandPrefix: "FUJIFILM", make: "FUJIFILM", model: rawModel)
        let lower = rawModel.lowercased()
        let form: DeviceVisualForm = (lower.contains("gfx") || lower.hasPrefix("x-h") || lower.hasPrefix("x-t"))
            ? .mirrorlessDSLR
            : .fujifilmRetro
        return NormalizedCameraDevice(
            brand: .fujifilm,
            displayName: name,
            shortBadgeLabel: "FUJI",
            visualForm: form,
            isUnknown: false,
            rawMake: rawMake.nilIfEmpty,
            rawModel: rawModel.nilIfEmpty
        )
    }

    private static func normalizeRicohModel(_ rawModel: String) -> String {
        let trimmed = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("ricoh") { return trimmed }
        return trimmed.isEmpty ? "RICOH" : "RICOH \(trimmed)"
    }

    private static let panasonicModels: [String: String] = [
        "DC-S5M2": "LUMIX S5 II",
        "DC-S5M2X": "LUMIX S5 IIX",
        "DC-S9": "LUMIX S9",
        "DC-S1R": "LUMIX S1R",
        "DC-S1H": "LUMIX S1H",
        "DC-GH7": "LUMIX GH7",
        "DC-GH6": "LUMIX GH6",
        "DC-G9M2": "LUMIX G9 II"
    ]

    private static func normalizePanasonic(rawModel: String) -> String {
        panasonicModels[rawModel.uppercased()] ?? deduplicatedName(brandPrefix: "LUMIX", make: "LUMIX", model: rawModel)
    }

    private static func normalizeOlympus(rawModel: String) -> String {
        if rawModel.uppercased().hasPrefix("OM-") {
            return "OM SYSTEM \(rawModel)"
        }
        return deduplicatedName(brandPrefix: "OM SYSTEM", make: "OM SYSTEM", model: rawModel)
    }

    private static func normalizeInsta360(rawModel: String) -> String {
        var cleaned = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dotIdx = cleaned.firstIndex(of: ".") {
            let suffix = cleaned[cleaned.index(after: dotIdx)...]
            if suffix.uppercased().hasPrefix("PH") || suffix.count >= 4 {
                cleaned = String(cleaned[..<dotIdx])
            }
        }
        let compact = cleaned.replacingOccurrences(of: " ", with: "").lowercased()
        if compact.contains("go3s") { return "Insta360 GO 3S" }
        if compact.contains("go3") { return "Insta360 GO 3" }
        if compact.contains("acepro2") { return "Insta360 Ace Pro 2" }
        if compact.contains("acepro") { return "Insta360 Ace Pro" }
        if cleaned.lowercased().contains("insta360") {
            return cleaned
        }
        return cleaned.isEmpty ? "Insta360" : "Insta360 \(cleaned)"
    }

    private static let honorModels: [String: String] = [
        "WDY-AN00": "HONOR Play 40",
        "PTP-AN10": "HONOR Magic7 Pro",
        "BVL-AN16": "HONOR Magic6 Pro",
        "ELP-AN00": "HONOR 200 Pro",
        "REA-AN00": "HONOR 90"
    ]

    private static let xiaomiModels: [String: String] = [
        "25010PN30C": "Xiaomi 15 Ultra",
        "25010PN30G": "Xiaomi 15 Ultra",
        "24129PN74C": "Xiaomi 15",
        "24101PNB7C": "Xiaomi 15 Pro",
        "24031PN0DC": "Xiaomi 14 Ultra",
        "24030PN60G": "Xiaomi 14 Ultra",
        "2311BPN23C": "Xiaomi 14 Pro",
        "23127PN0CC": "Xiaomi 14",
        "2304FPN6DC": "Xiaomi 13 Ultra",
        "2304FPN6DG": "Xiaomi 13 Ultra",
        "2211133C": "Xiaomi 13",
        "2210132C": "Xiaomi 13 Pro",
        "24117RK2CC": "Redmi K80",
        "24122RKC7C": "Redmi K80 Pro",
        "23113RKC6C": "Redmi K70",
        "23117RK66C": "Redmi K70 Pro",
        "2407FRK8EC": "Redmi K70 Ultra",
        "22127RK46C": "Redmi K60",
        "23013RK75C": "Redmi K60 Pro",
        "23078RKD5C": "Redmi K60 Ultra",
        "22041211AC": "Redmi K50",
        "22011211C": "Redmi K50 Pro",
        "22081212C": "Redmi K50 Ultra",
        "22021211RC": "Redmi K40S"
    ]

    private static let oppoModels: [String: String] = [
        "PKC110": "OPPO Find X8 Pro",
        "PKB110": "OPPO Find X8",
        "PHZ110": "OPPO Find X7 Ultra",
        "PHY110": "OPPO Find X7"
    ]

    private static let vivoModels: [String: String] = [
        "V2405A": "vivo X200 Pro",
        "V2366GA": "vivo X100 Ultra",
        "V2309A": "vivo X100 Pro"
    ]

    private static func normalizeSamsung(rawModel: String) -> String {
        let upper = rawModel.uppercased()
        let map: [(prefix: String, name: String)] = [
            ("SM-S938", "Galaxy S25 Ultra"),
            ("SM-S936", "Galaxy S25+"),
            ("SM-S931", "Galaxy S25"),
            ("SM-S928", "Galaxy S24 Ultra"),
            ("SM-S926", "Galaxy S24+"),
            ("SM-S921", "Galaxy S24"),
            ("SM-S918", "Galaxy S23 Ultra"),
            ("SM-S916", "Galaxy S23+"),
            ("SM-S911", "Galaxy S23"),
            ("SM-F956", "Galaxy Z Fold6"),
            ("SM-F946", "Galaxy Z Fold5"),
            ("SM-J33", "Galaxy J3 (2017)")
        ]
        if let hit = map.first(where: { upper.hasPrefix($0.prefix) }) {
            return hit.name
        }
        return deduplicatedName(brandPrefix: "Samsung", make: "Samsung", model: rawModel)
    }

    private static func deduplicatedName(brandPrefix: String, make: String, model: String) -> String {
        let cleanMake = make.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanModel.isEmpty { return cleanMake }
        if cleanMake.isEmpty { return cleanModel }
        if cleanModel.lowercased().hasPrefix(cleanMake.lowercased())
            || (!brandPrefix.isEmpty && cleanModel.lowercased().hasPrefix(brandPrefix.lowercased())) {
            return cleanModel
        }
        return "\(brandPrefix.isEmpty ? cleanMake : brandPrefix) \(cleanModel)"
    }

    static func inferDeviceFromLensModel(_ rawLens: String?) -> NormalizedCameraDevice? {
        let cleanLens = sanitizeDeviceField(rawLens)
        guard !cleanLens.isEmpty else { return nil }
        let lower = cleanLens.lowercased()

        // 1. Apple iPhone / iPad camera strings (e.g. "iPhone 16 Pro Max back triple camera 6.765mm f/1.78")
        if lower.hasPrefix("iphone") || lower.hasPrefix("ipad") {
            let extracted = extractModelPrefixFromLens(cleanLens)
            if !extracted.isEmpty {
                return normalizeApple(rawMake: "Apple", rawModel: extracted)
            }
        }

        // 2. Android / phone lens strings with explicit model prefix
        let phonePrefixes = ["pixel ", "galaxy ", "xiaomi ", "redmi ", "poco ", "huawei ", "honor ", "oppo ", "vivo ", "oneplus ", "samsung "]
        if phonePrefixes.contains(where: { lower.hasPrefix($0) }) {
            let extracted = extractModelPrefixFromLens(cleanLens)
            if !extracted.isEmpty {
                return normalize(make: nil, model: extracted, software: nil, lensModel: nil)
            }
        }

        // 3. Fixed-lens digital cameras
        if lower.contains("gr lens") {
            if lower.contains("18.3") {
                return NormalizedCameraDevice(
                    brand: .ricoh,
                    displayName: "RICOH GR III",
                    shortBadgeLabel: "RICOH",
                    visualForm: .ricohCompact,
                    isUnknown: false,
                    allowOnlineProductLookup: true,
                    rawMake: nil,
                    rawModel: nil
                )
            } else if lower.contains("26.1") {
                return NormalizedCameraDevice(
                    brand: .ricoh,
                    displayName: "RICOH GR IIIx",
                    shortBadgeLabel: "RICOH",
                    visualForm: .ricohCompact,
                    isUnknown: false,
                    allowOnlineProductLookup: true,
                    rawMake: nil,
                    rawModel: nil
                )
            }
        }
        if lower.contains("summilux") {
            if lower.contains("/28") || lower.contains("28mm") {
                return NormalizedCameraDevice(
                    brand: .leica,
                    displayName: "LEICA Q3",
                    shortBadgeLabel: "LEICA",
                    visualForm: .leicaRangefinder,
                    isUnknown: false,
                    allowOnlineProductLookup: true,
                    rawMake: nil,
                    rawModel: nil
                )
            } else if lower.contains("/43") || lower.contains("43mm") {
                return NormalizedCameraDevice(
                    brand: .leica,
                    displayName: "LEICA Q3 43",
                    shortBadgeLabel: "LEICA",
                    visualForm: .leicaRangefinder,
                    isUnknown: false,
                    allowOnlineProductLookup: true,
                    rawMake: nil,
                    rawModel: nil
                )
            }
        }
        if lower.contains("dji") || lower.contains("osmo") {
            return normalizeDJI(rawMake: "DJI", rawModel: cleanLens, rawSoftware: "")
        }

        // 4. Interchangeable lens mount brand fallbacks
        if lower.hasPrefix("fe ") || lower.contains(" gm") || lower.hasPrefix("sony ") || (lower.hasPrefix("e ") && lower.contains("mm")) {
            return NormalizedCameraDevice(
                brand: .sony,
                displayName: "Sony 相机",
                shortBadgeLabel: "Sony",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                allowOnlineProductLookup: false,
                rawMake: nil,
                rawModel: nil
            )
        }
        if lower.hasPrefix("rf ") || lower.hasPrefix("rf-") || ((lower.hasPrefix("ef ") || lower.hasPrefix("ef-") || lower.hasPrefix("ef-s ") || lower.hasPrefix("ef-m ")) && lower.contains("mm")) || lower.contains("canon") {
            return NormalizedCameraDevice(
                brand: .canon,
                displayName: "Canon 相机",
                shortBadgeLabel: "Canon",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                allowOnlineProductLookup: false,
                rawMake: nil,
                rawModel: nil
            )
        }
        if lower.contains("nikkor") || lower.contains("nikon") {
            return NormalizedCameraDevice(
                brand: .nikon,
                displayName: "Nikon 相机",
                shortBadgeLabel: "Nikon",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                allowOnlineProductLookup: false,
                rawMake: nil,
                rawModel: nil
            )
        }
        if ((lower.hasPrefix("xf") || lower.hasPrefix("gf") || lower.hasPrefix("xc")) && lower.contains("mm")) || lower.contains("fujinon") || lower.contains("fujifilm") {
            return NormalizedCameraDevice(
                brand: .fujifilm,
                displayName: "FUJIFILM 相机",
                shortBadgeLabel: "FUJI",
                visualForm: .fujifilmRetro,
                isUnknown: false,
                allowOnlineProductLookup: false,
                rawMake: nil,
                rawModel: nil
            )
        }
        if lower.contains("lumix") || lower.contains("panasonic") {
            return NormalizedCameraDevice(
                brand: .panasonic,
                displayName: "LUMIX 相机",
                shortBadgeLabel: "LUMIX",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                allowOnlineProductLookup: false,
                rawMake: nil,
                rawModel: nil
            )
        }
        if lower.contains("m.zuiko") || lower.contains("zuiko") || lower.contains("om system") || lower.contains("olympus") {
            return NormalizedCameraDevice(
                brand: .olympus,
                displayName: "OM SYSTEM 相机",
                shortBadgeLabel: "OM",
                visualForm: .mirrorlessDSLR,
                isUnknown: false,
                allowOnlineProductLookup: false,
                rawMake: nil,
                rawModel: nil
            )
        }

        return nil
    }

    private static func extractModelPrefixFromLens(_ lens: String) -> String {
        let lower = lens.lowercased()
        let markers = [
            " back ",
            " front ",
            " rear ",
            " dual ",
            " triple ",
            " telephoto",
            " ultra wide",
            " ultra ",
            " wide ",
            " main ",
            " truedepth",
            " camera",
            " lens"
        ]
        var earliest = lens.endIndex
        for marker in markers {
            if let range = lower.range(of: marker) {
                let offset = lower.distance(from: lower.startIndex, to: range.lowerBound)
                let idx = lens.index(lens.startIndex, offsetBy: offset)
                if idx < earliest {
                    earliest = idx
                }
            }
        }
        return String(lens[..<earliest]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

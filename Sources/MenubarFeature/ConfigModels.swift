import Foundation

public struct ModuleConfig: Equatable {
    public let id: String
    public let exec: String
    public let format: String
    public let signal: Int?
    public let interval: Double?
    public let onClick: String?
    public let onClickRight: String?
    public let onClickLabel: String?
    public let onClickRightLabel: String?
    public let returnType: String
    public let tooltip: Bool
    /// SF Symbols by the `alt` of the output. A single one is the `default`.
    public let sfSymbols: [String: String]
    /// Path of an image file, shown in place of `sfSymbols`.
    public let image: String?

    public init(id: String, dict: [String: Any]) {
        self.id = id
        self.exec = dict["exec"] as? String ?? ""
        self.format = dict["format"] as? String ?? "{}"
        if let sig = dict["signal"] as? Int {
            self.signal = sig
        } else if let sigNum = dict["signal"] as? NSNumber {
            self.signal = sigNum.intValue
        } else {
            self.signal = nil
        }
        if let intv = dict["interval"] as? Double {
            self.interval = intv
        } else if let intvInt = dict["interval"] as? Int {
            self.interval = Double(intvInt)
        } else if let intvNum = dict["interval"] as? NSNumber {
            self.interval = intvNum.doubleValue
        } else {
            self.interval = nil
        }
        self.onClick = (dict["on-click"] as? String) ?? (dict["onClick"] as? String)
        self.onClickRight = (dict["on-click-right"] as? String) ?? (dict["onClickRight"] as? String)
        self.onClickLabel = (dict["on-click-label"] as? String) ?? (dict["onClickLabel"] as? String)
        self.onClickRightLabel = (dict["on-click-right-label"] as? String) ?? (dict["onClickRightLabel"] as? String)
        self.returnType = (dict["return-type"] as? String) ?? (dict["returnType"] as? String) ?? "text"
        if let tt = dict["tooltip"] as? Bool {
            self.tooltip = tt
        } else {
            self.tooltip = true
        }
        let symbol = dict["sf-symbol"] ?? dict["sfSymbol"]
        if let name = symbol as? String {
            self.sfSymbols = ["default": name]
        } else {
            self.sfSymbols = symbol as? [String: String] ?? [:]
        }
        self.image = dict["image"] as? String
    }

    public func sfSymbol(for alt: String?) -> String? {
        alt.flatMap { sfSymbols[$0] } ?? sfSymbols["default"]
    }
}

public struct WaybarScriptOutput: Equatable {
    public let text: String
    public let tooltip: String?
    public let cssClass: String?
    public let alt: String?

    public init(text: String, tooltip: String? = nil, cssClass: String? = nil, alt: String? = nil) {
        self.text = text
        self.tooltip = tooltip
        self.cssClass = cssClass
        self.alt = alt
    }

    public static func parse(rawOutput: String, returnType: String) -> WaybarScriptOutput {
        let trimmed = rawOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return WaybarScriptOutput(text: "")
        }

        if returnType.lowercased() == "json" {
            // Take the last non-empty line in case the script emitted multiple lines
            let lines = trimmed.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let jsonCandidate = lines.last ?? trimmed
            if let data = jsonCandidate.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let text = obj["text"] as? String ?? ""
                let tooltip = obj["tooltip"] as? String
                let cssClass: String?
                if let cls = obj["class"] as? String {
                    cssClass = cls
                } else if let clsArr = obj["class"] as? [String] {
                    cssClass = clsArr.joined(separator: " ")
                } else {
                    cssClass = nil
                }
                let alt = obj["alt"] as? String
                return WaybarScriptOutput(text: text, tooltip: tooltip, cssClass: cssClass, alt: alt)
            }
            return WaybarScriptOutput(text: "")
        } else {
            let lines = rawOutput.components(separatedBy: "\n")
            let firstLine = lines.first ?? ""
            let rest = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .newlines)
            return WaybarScriptOutput(text: firstLine, tooltip: rest.isEmpty ? nil : rest)
        }
    }
}

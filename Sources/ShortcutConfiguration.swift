import Foundation
import Combine

struct KeyStroke: Codable, Equatable {
    var code: UInt16
    var flags: UInt64
    var label: String
    var dictionary: [String: Any] { ["code": Int(code), "flags": flags] }
    static let keys: [String: UInt16] = ["A":0,"S":1,"D":2,"F":3,"H":4,"G":5,"Z":6,"X":7,"C":8,"V":9,"B":11,"Q":12,"W":13,"E":14,"R":15,"Y":16,"T":17,"1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,"0":29,"]":30,"O":31,"U":32,"[":33,"I":34,"P":35,"RETURN":36,"L":37,"J":38,"'":39,"K":40,";":41,"\\":42,",":43,"/":44,"N":45,"M":46,".":47,"TAB":48,"SPACE":49,"`":50,"BACKSPACE":51,"ESC":53,"NUM .":65,"NUM *":67,"NUM +":69,"NUM /":75,"ENTER":76,"NUM -":78,"NUM =":81,"NUM 0":82,"NUM 1":83,"NUM 2":84,"NUM 3":85,"NUM 4":86,"NUM 5":87,"NUM 6":88,"NUM 7":89,"NUM 8":91,"NUM 9":92,"F5":96,"F6":97,"F7":98,"F3":99,"F8":100,"F9":101,"F11":103,"F10":109,"F12":111,"HOME":115,"PAGE UP":116,"DELETE":117,"F4":118,"END":119,"F2":120,"PAGE DOWN":121,"F1":122,"LEFT":123,"RIGHT":124,"DOWN":125,"UP":126]
    static func parse(_ text: String, source: Bool = false) -> KeyStroke? {
        // Parsing occurs only in the settings editor, never in an event callback.
        let parts = text.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !parts.isEmpty, let last = parts.last, let code = keys[last.uppercased()] else { return nil }
        var flags: UInt64 = 0
        for token in parts.dropLast() {
            let flag: UInt64
            switch token.lowercased() {
            case "command", "cmd", "windows", "win", "⌘": flag = 1 << 20
            case "option", "alt", "⌥": flag = 1 << 19
            case "control", "ctrl", "⌃": flag = 1 << 18
            case "shift", "⇧": flag = 1 << 17
            case "fn": flag = 1 << 23
            default: return nil
            }
            guard flags & flag == 0 else { return nil }; flags |= flag
        }
        guard !source || flags & ((1 << 20) | (1 << 19) | (1 << 18)) != 0 else { return nil }
        return KeyStroke(code: code, flags: flags, label: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
struct ShortcutRule: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var group: String
    var profile: String?
    var source: String
    var targets: [String]
    var enabled: Bool
    var reverse: Bool = false
    var custom: Bool = false
}
struct ShortcutSettings: Codable {
    var version = 1
    var windowsEnabled: Bool
    var ideEnabled: Bool
    var customEnabled: Bool
    var profile: String
    var groups: [String: Bool]
    var rules: [ShortcutRule]
}
final class ShortcutConfiguration: ObservableObject {
    static let groups = ["Окна и вкладки", "Редактирование", "Поиск", "Документы", "Навигация по тексту", "Редактор кода"]
    static let profiles = [("onec", "1С:Конфигуратор"), ("edt", "1С:EDT"), ("vscode", "Visual Studio Code"), ("vs", "Visual Studio"), ("jetbrains", "JetBrains · IntelliJ keymap")]
    @Published var settings: ShortcutSettings { didSet { saveAndApply() } }
    @Published private(set) var conflicts: [String] = []
    private let engine: LanguageEngine
    private static let defaultsKey = "rdpShortcutConfigurationV1"
    init(engine: LanguageEngine) {
        self.engine = engine
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey), data.count < 250_000,
           let decoded = try? JSONDecoder().decode(ShortcutSettings.self, from: data),
           decoded.version == 1, decoded.rules.count <= 128,
           Self.profiles.contains(where: { $0.0 == decoded.profile }),
           Set(decoded.rules.map(\.id)).count == decoded.rules.count {
            settings = decoded
        } else {
            var rules: [ShortcutRule] = []
            for (index, item) in engine.rdpActions.enumerated() {
                guard let name = item["title"] as? String, let group = item["group"] as? String, group != "Редактор кода", let target = item["target"] as? String else { continue }
                let choice = engine.rdpShortcut(index)
                let options = engine.rdpShortcutChoices(index)
                let selected = options.first { ($0["id"] as? Int) == choice }?["label"] as? String
                let fallback = options.first?["label"] as? String ?? "Command + C"
                rules.append(ShortcutRule(id: "builtin-\(index)", name: name, group: group, source: selected ?? fallback, targets: [target], enabled: choice != 0, reverse: [0,1,25,26,27,28].contains(index)))
            }
            for (profile, _) in Self.profiles {
                let actions: [(String,String,[String])]
                switch profile {
                case "onec": actions = [("Добавить комментарий","Command + /",["Ctrl + Num /"]),("Удалить комментарий","Command + Option + /",["Ctrl + Shift + Num /"])]
                case "edt": actions = [("Переключить комментарий строки","Command + /",[]),("Удалить комментарий","Command + Option + /",[])]
                case "vscode", "vs": actions = [("Добавить комментарий","Command + /",["Ctrl + K","Ctrl + C"]),("Удалить комментарий","Command + Option + /",["Ctrl + K","Ctrl + U"]),("Форматировать документ","Option + Shift + F",profile == "vs" ? ["Ctrl + K","Ctrl + D"] : ["Alt + Shift + F"]),("Поиск по файлам","Command + Shift + F",["Ctrl + Shift + F"]),("Палитра команд","Command + Shift + P",["Ctrl + Shift + P"])]
                default: actions = [("Переключить комментарий строки","Command + /",["Ctrl + /"]),("Удалить комментарий","Command + Option + /",[]),("Форматировать документ","Option + Shift + F",["Ctrl + Alt + L"])]
                }
                for (i, action) in actions.enumerated() {
                    rules.append(ShortcutRule(id: "\(profile)-\(i)", name: action.0, group: "Редактор кода", profile: profile, source: action.1, targets: action.2, enabled: !action.2.isEmpty))
                }
            }
            settings = ShortcutSettings(windowsEnabled: engine.rdpShortcutsEnabled, ideEnabled: engine.rdpShortcutsEnabled, customEnabled: true, profile: "onec", groups: Dictionary(uniqueKeysWithValues: Self.groups.map { ($0,true) }), rules: rules)
        }
        saveAndApply()
    }
    func sectionEnabled(for rule: ShortcutRule) -> Bool {
        if rule.custom { return settings.customEnabled }
        if let profile = rule.profile { return settings.ideEnabled && profile == settings.profile && settings.groups["Редактор кода"] != false }
        return settings.windowsEnabled && settings.groups[rule.group] != false
    }
    var visibleRules: [ShortcutRule] { settings.rules.filter { $0.profile == nil || $0.profile == settings.profile } }
    var activeRules: [ShortcutRule] { settings.rules.filter { $0.enabled && sectionEnabled(for: $0) } }
    func conflict(with rule: ShortcutRule) -> ShortcutRule? {
        guard let source = KeyStroke.parse(rule.source, source: true) else { return nil }
        return settings.rules.first { other in
            guard other.id != rule.id, other.enabled,
                  other.profile == nil || other.profile == (rule.profile ?? settings.profile),
                  let chord = KeyStroke.parse(other.source, source: true), source.code == chord.code else { return false }
            let shift: UInt64 = 1 << 17
            let sourceMask = rule.reverse ? ~shift : UInt64.max
            let otherMask = other.reverse ? ~shift : UInt64.max
            return (source.flags & otherMask) == (chord.flags & otherMask) || (source.flags & sourceMask) == (chord.flags & sourceMask)
        }
    }
    func commit(_ rule: ShortcutRule, replacing conflict: ShortcutRule? = nil) {
        var next = settings
        if let conflict, let i = next.rules.firstIndex(where: { $0.id == conflict.id }) { next.rules[i].enabled = false }
        if let i = next.rules.firstIndex(where: { $0.id == rule.id }) { next.rules[i] = rule }
        else if next.rules.count < 128 { next.rules.append(rule) }
        settings = next
    }
    func toggle(_ rule: ShortcutRule, enabled: Bool) { var value=rule; value.enabled=enabled; commit(value) }
    func remove(_ rule: ShortcutRule) { guard rule.custom else { return }; settings.rules.removeAll { $0.id == rule.id } }
    private func saveAndApply() {
        if let encoded = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(encoded, forKey: Self.defaultsKey) }
        var candidates: [(ShortcutRule, KeyStroke, [KeyStroke])] = []
        var owners: [String: String] = [:], blocked=Set<String>()
        for rule in activeRules {
            guard let source=KeyStroke.parse(rule.source,source:true), !rule.targets.isEmpty, rule.targets.count<=5 else { continue }
            let steps=rule.targets.compactMap { KeyStroke.parse($0) }; guard steps.count==rule.targets.count else { continue }
            let masks=rule.reverse && source.flags & (1<<17)==0 ? [source.flags, source.flags | (1<<17)] : [source.flags]
            for flags in masks {
                let key="\(source.code):\(flags)"
                if let owner=owners[key] { blocked.insert(owner); blocked.insert(rule.id) } else { owners[key]=rule.id }
            }
            candidates.append((rule,source,steps))
        }
        conflicts=candidates.filter { blocked.contains($0.0.id) }.map { $0.0.name }
        let compiled: [[String: Any]]=candidates.filter { !blocked.contains($0.0.id) }.map { rule,source,steps in
            ["source":source.dictionary,"steps":steps.map(\.dictionary),"reverse":rule.reverse]
        }
        engine.rdpShortcutsEnabled = !compiled.isEmpty
        engine.configureRDPCommands(compiled)
    }
}

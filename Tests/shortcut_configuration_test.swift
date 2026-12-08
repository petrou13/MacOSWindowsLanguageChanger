import Foundation

// This fixture receives compiled commands; it neither monitors nor posts real keys.
final class LanguageEngine {
    var rdpShortcutsEnabled = false
    var compiled: [[String:Any]] = []
    var rdpActions: [[String:Any]] = [["title":"Переключение между окнами","group":"Окна и вкладки","target":"Alt + Tab"],["title":"Копировать","group":"Редактирование","target":"Ctrl + C"]]
    func rdpShortcut(_ action:Int) -> Int { action+1 }
    func rdpShortcutChoices(_ action:Int) -> [[String:Any]] { [["id":action+1,"label":action==0 ? "Command + Tab" : "Command + C"]] }
    func configureRDPCommands(_ commands:[[String:Any]]) { compiled=commands }
}
@main struct ConfigurationTests {
    static func main() {
        let defaults=UserDefaults.standard
        defaults.setVolatileDomain(["rdpShortcutConfigurationV1":Data()],forName:UserDefaults.argumentDomain)
        defer { defaults.removeVolatileDomain(forName:UserDefaults.argumentDomain); defaults.removePersistentDomain(forName:ProcessInfo.processInfo.processName) }
        assert(KeyStroke.parse("Ctrl + Num /")?.code==75)
        assert(KeyStroke.parse("Ctrl + /")?.code==44)
        assert(KeyStroke.parse("Windows + E")?.flags==1<<20)
        assert(KeyStroke.parse("Ctrl + Ctrl + C")==nil)
        assert(KeyStroke.parse("Command + Unknown",source:true)==nil)
        assert(KeyStroke.parse("A",source:true)==nil)
        assert(KeyStroke.parse("A")?.code==0)
        assert(KeyStroke.parse("Alt + Shift + F4")?.code==118)
        let engine=LanguageEngine(),config=ShortcutConfiguration(engine:LanguageEngine())
        let second=ShortcutConfiguration(engine:engine)
        assert(engine.compiled.isEmpty)
        second.settings.windowsEnabled=true
        assert(engine.compiled.count==2)
        second.settings.groups["Окна и вкладки"]=false
        assert(engine.compiled.count==1)
        assert(second.settings.rules.first!.enabled)
        second.settings.groups["Окна и вкладки"]=true
        assert(engine.compiled.count==2)
        second.settings.ideEnabled=true
        let onec=engine.compiled.compactMap { $0["steps"] as? [[String:Any]] }.flatMap { $0 }
        assert(onec.contains { ($0["code"] as? Int)==75 })
        second.settings.profile="edt"
        assert(engine.compiled.count==2) // EDT remains unassigned until its keymap is supplied.
        second.settings.profile="vscode"
        assert(engine.compiled.contains { ($0["steps"] as? [[String:Any]])?.count==2 })
        var rule=ShortcutRule(id:"test-own",name:"Проводник",group:"Свои сочетания",source:"Command + Option + E",targets:["Windows + E"],enabled:true,custom:true)
        assert(second.conflict(with:rule)==nil); second.commit(rule)
        assert(second.settings.rules.contains { $0.id==rule.id })
        second.settings.customEnabled=false
        assert(second.settings.rules.contains { $0.id==rule.id }); assert(!second.activeRules.contains { $0.id==rule.id })
        second.settings.customEnabled=true
        rule.source="Command + Tab"
        let previous=second.conflict(with:rule); assert(previous != nil)
        second.commit(rule,replacing:previous)
        assert(second.settings.rules.first { $0.id==previous!.id }?.enabled==false)
        second.remove(rule); assert(!second.settings.rules.contains { $0.id==rule.id })
        second.settings.profile="onec"
        let duplicate=ShortcutRule(id:"collision",name:"Моя команда",group:"Свои сочетания",source:"Option + Shift + F",targets:["Ctrl + E"],enabled:true,custom:true)
        second.commit(duplicate)
        assert(second.conflicts.isEmpty)
        second.settings.profile="vscode"
        assert(second.conflicts.contains("Моя команда"))
        assert(second.conflicts.contains("Форматировать документ"))
        assert(!engine.compiled.contains { ($0["source"] as? [String:Any])?["code"] as? Int == 3 && ($0["source"] as? [String:Any])?["flags"] as? UInt64 == (1<<19 | 1<<17) })
        second.remove(duplicate); assert(second.conflicts.isEmpty)
        assert(config.settings.version==1)
        print("Shortcut configuration passed: parser, migration, group gates and retention, IDE profiles, sequences, custom commands and explicit conflict replacement.")
    }
}

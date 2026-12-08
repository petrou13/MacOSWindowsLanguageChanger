import SwiftUI
import AppKit
import UniformTypeIdentifiers

final class CardExpansion: ObservableObject {
    @Published var expanded: Bool
    init(expanded: Bool) { self.expanded=expanded }
}
final class SettingsScreenState: ObservableObject {
    @Published var editor: ShortcutRule?
    @Published var pendingEnable: ShortcutRule?
    @Published var enableConflict: ShortcutRule?
}
final class ShortcutEditorState: ObservableObject {
    @Published var draft: ShortcutRule
    @Published var error=""
    @Published var conflict: ShortcutRule?
    init(draft: ShortcutRule) { self.draft=draft }
}
enum SettingsTab: Hashable { case switching, remote, appearance, system }
struct PageIntro: View {
    let symbol: String
    let title: String
    let subtitle: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(L(title)).font(.title2.weight(.medium))
                Text(L(subtitle)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.padding(.bottom, 4)
    }
}
struct SettingsCard<Content: View>: View {
    let id: String
    let title: String
    let summary: String
    let enabled: Binding<Bool>?
    let content: Content
    @StateObject private var expansion: CardExpansion
    init(_ id: String, _ title: String, summary: String = "", enabled: Binding<Bool>? = nil, expanded: Bool = true, @ViewBuilder content: () -> Content) {
        self.id=id; self.title=title; self.summary=summary; self.enabled=enabled; self.content=content()
        _expansion=StateObject(wrappedValue: CardExpansion(expanded: UserDefaults.standard.object(forKey: "settingsExpanded-" + id) as? Bool ?? expanded))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Button { expansion.expanded.toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: expansion.expanded ? "chevron.down" : "chevron.right").font(.caption).frame(width: 10).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L(title)).fontWeight(.medium)
                            if !summary.isEmpty { Text(L(summary)).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(expansion.expanded ? L("Развёрнуто") : L("Свёрнуто"))
                if let enabled { Toggle(L("Включено"), isOn: enabled).toggleStyle(.switch).labelsHidden().accessibilityLabel(L(title)) }
            }.padding(14)
            if expansion.expanded {
                Divider()
                VStack(alignment: .leading, spacing: 14) { content }.padding(14)
                    .disabled(enabled?.wrappedValue == false).opacity(enabled?.wrappedValue == false ? 0.5 : 1)
            }
        }.background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5))
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ShowKeyboardAccess"))) { _ in if id=="access" { expansion.expanded=true } }
            .onChange(of: expansion.expanded) { UserDefaults.standard.set($0, forKey: "settingsExpanded-" + id) }
    }
}
struct SettingNote: View {
    let text: String
    init(_ text: String) { self.text=text }
    var body: some View { Text(L(text)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var shortcuts: ShortcutConfiguration
    @StateObject private var screen=SettingsScreenState()
    init(model: AppModel) { self.model=model; self.shortcuts=model.shortcuts }
    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $model.tab) {
                keyboard.tabItem { Label(L("Клавиатура"), systemImage: "keyboard") }.tag(SettingsTab.switching)
                remote.tabItem { Label("RDP", systemImage: "desktopcomputer") }.tag(SettingsTab.remote)
                AppearanceSettings(appearance: model.appearance, runtime: model.runtime).tabItem { Label(L("Оформление"), systemImage: "menubar.rectangle") }.tag(SettingsTab.appearance)
                general.tabItem { Label(L("Основные"), systemImage: "gearshape") }.tag(SettingsTab.system)
            }.id(model.interfaceLanguage).environment(\.locale, Locale(identifier:model.interfaceLanguage)).padding(.horizontal, 12).padding(.top, 8)
            Divider()
            HStack {
                Button(L("Доступ и диагностика…")) { UserDefaults.standard.set(true,forKey:"settingsExpanded-access"); model.tab = .switching; model.diagnosticsShown=true; model.accessFocusRequest += 1; model.recheck() }
                Spacer()
                Text(L("Изменения сохраняются автоматически")).font(.caption).foregroundStyle(.secondary)
            }.padding(14)
        }.frame(minWidth: 640, minHeight: 560).background(Color(nsColor: .windowBackgroundColor))
            .sheet(item: $screen.editor) { ShortcutEditor(configuration: shortcuts, original: $0) }
            .alert(L("Сочетание уже назначено"), isPresented: Binding(get: { screen.enableConflict != nil }, set: { if !$0 { screen.enableConflict=nil; screen.pendingEnable=nil } })) {
                Button(L("Отмена"), role: .cancel) { screen.enableConflict=nil; screen.pendingEnable=nil }
                Button(L("Заменить прежнее назначение")) { if let rule=screen.pendingEnable { shortcuts.commit(rule, replacing: shortcuts.conflict(with: rule)) }; screen.enableConflict=nil; screen.pendingEnable=nil }
            } message: { Text(LF("Это сочетание используется командой «%@».", L(screen.enableConflict?.name ?? ""))) }
    }
    private func engineBinding<Value>(_ key: ReferenceWritableKeyPath<LanguageEngine, Value>) -> Binding<Value> { Binding(get: { model.engine[keyPath:key] }, set: { model.engine[keyPath:key]=$0 }) }
    private func sectionBinding(_ key: WritableKeyPath<ShortcutSettings, Bool>) -> Binding<Bool> { Binding(get: { shortcuts.settings[keyPath:key] }, set: { shortcuts.settings[keyPath:key]=$0 }) }
    private func page<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        ScrollViewReader { proxy in
            ScrollView { VStack(alignment: .leading, spacing: 16) { content() }.padding(22).frame(maxWidth: .infinity, alignment: .leading) }
                .onChange(of: model.accessFocusRequest) { _ in
                    if model.tab == .switching { NotificationCenter.default.post(name: Notification.Name("ShowKeyboardAccess"),object:nil); proxy.scrollTo("keyboard-access",anchor:.bottom) }
                }
                .onAppear { if model.accessFocusRequest>0 && model.tab == .switching { proxy.scrollTo("keyboard-access",anchor:.bottom) } }
        }
    }
    private var keyboard: some View {
        page {
            PageIntro(symbol: "keyboard", title: "Переключение языка", subtitle: "На Mac — как в Windows")
            SettingsCard("language", "Переключение языка", summary: model.shortcutName, enabled: engineBinding(\.localSwitchEnabled)) {
                Picker(L("Сочетание"), selection: Binding(get: { model.engine.shortcut }, set: { model.engine.shortcut=$0 })) {
                    Text("Shift + Command").tag(0); Text("Option + Shift").tag(1); Text("Control + Shift").tag(2)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Проверка переключения")).fontWeight(.medium)
                    HStack(spacing: 12) {
                        Button(L("Сменить раскладку")) { model.engine.switchLanguage() }
                        RuntimeLanguageLabel(runtime: model.runtime).font(.body.monospaced().weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                    }
                    TextField(L("Нажмите сочетание и напечатайте несколько букв"), text: $model.sample).textFieldStyle(.roundedBorder)
                    SettingNote("Зажмите одну клавишу, затем вторую — в любом порядке. После отпускания обеих язык сменится. Ограничения по времени нет.")
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                Label(model.status, systemImage: model.engine.listening ? "checkmark.circle" : "exclamationmark.circle").foregroundStyle(.secondary)
                RuntimeMessage(runtime: model.runtime)
            }
            SettingsCard("indicator", "Индикация смены языка", enabled: engineBinding(\.indicatorEnabled)) {
                Text(model.engine.systemSwitchStatus).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                SettingNote("Системная индикация доступна в режиме «Универсальный доступ». Сам значок возле курсора управляется macOS.")
                if model.engine.accessMode == 1 { Button(L("Настроить системное сочетание…")) { model.keyboardSettings() } }
            }
            SettingsCard("access", "Режим доступа") {
                Picker(L("Режим доступа"), selection: Binding(get: { model.engine.accessMode }, set: { model.setAccessMode($0) })) {
                    Text(L("Мониторинг ввода — базовый функционал")).tag(0)
                    Text(L("Универсальный доступ — системное сочетание")).tag(1)
                }.pickerStyle(.radioGroup)
                HStack {
                    Label(model.engine.permitted ? L("Доступ предоставлен") : LF("Нет доступа: %@", model.accessModeName), systemImage: model.engine.permitted ? "checkmark.shield" : "exclamationmark.triangle")
                        .foregroundStyle(model.engine.permitted ? Color.secondary : .orange)
                    Spacer()
                    Button(L("Открыть настройки доступа…")) { model.openSelectedAccess() }
                }
                SettingNote("Сочетание с буквой, например Command + Shift + F, остаётся обычной горячей клавишей и не меняет язык.")
                Button { model.diagnosticsShown.toggle() } label: {
                    HStack {
                        Image(systemName: model.diagnosticsShown ? "chevron.down" : "chevron.right").font(.caption)
                        Text(L("Диагностика ввода")); Spacer()
                    }.frame(maxWidth: .infinity, minHeight: 30).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if model.diagnosticsShown {
                    RuntimeDiagnostic(runtime: model.runtime)
                        .onAppear { model.setDiagnosticMounted(true, on: .switching) }
                        .onDisappear { model.setDiagnosticMounted(false, on: .switching) }
                }
            }.id("keyboard-access")
        }
    }
    private func rulesView(_ rules: [ShortcutRule]) -> some View {
        VStack(spacing: 0) {
            ForEach(rules) { rule in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        Toggle(rule.custom ? rule.name : L(rule.name), isOn: Binding(get: { rule.enabled }, set: { enabled in
                            var proposed=rule; proposed.enabled=enabled
                            if enabled, let conflict=shortcuts.conflict(with: proposed) { screen.pendingEnable=proposed; screen.enableConflict=conflict }
                            else { shortcuts.commit(proposed) }
                        })).toggleStyle(.checkbox).disabled(rule.targets.isEmpty)
                        Spacer()
                        Button(L("Изменить…")) { screen.editor=rule }.buttonStyle(.link)
                        if rule.custom { Button(L("Удалить")) { shortcuts.remove(rule) }.buttonStyle(.link) }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) { Text(L("На Mac")).font(.caption).foregroundStyle(.secondary); Text(rule.source).font(.system(.body, design: .monospaced)) }
                        Image(systemName: "arrow.right").foregroundStyle(.secondary).padding(.top, 18)
                        VStack(alignment: .leading, spacing: 4) { Text(L("В Windows")).font(.caption).foregroundStyle(.secondary); Text(rule.targets.isEmpty ? L("Не назначено") : rule.targets.joined(separator: " → ")).font(.system(.body, design: .monospaced)) }
                    }.padding(.leading, 20)
                    if rule.reverse { SettingNote("В обратном порядке — с Shift") }
                }.padding(.vertical, 12)
                if rule.id != rules.last?.id { Divider() }
            }
        }
    }
    private var remote: some View {
        page {
            PageIntro(symbol: "desktopcomputer", title: "Клавиатура в RDP", subtitle: "Действуют только в активном окне выбранного RDP-клиента")
            SettingsCard("rdp-language", "Язык на сервере", enabled: engineBinding(\.rdpLanguageEnabled)) {
                Picker(L("Сочетание на Mac"), selection: engineBinding(\.rdpLanguageShortcut)) {
                    Text("Command + Shift").tag(0); Text("Option + Shift").tag(1); Text("Control + Shift").tag(2)
                }
                Picker(L("Сочетание в Windows"), selection: engineBinding(\.rdpLanguageTarget)) {
                    Text("Alt + Shift").tag(0); Text("Control + Shift").tag(1)
                }
                SettingNote("Выберите сочетание, которое уже переключает язык на сервере. Раскладка Mac не меняется. Сочетание с буквой остаётся обычной командой.")
            }
            SettingsCard("rdp-diagnostic", "Проверка RDP", expanded: true) {
                RuntimeDiagnostic(runtime: model.runtime, remote: true)
                    .onAppear { model.setDiagnosticMounted(true, on: .remote) }
                    .onDisappear { model.setDiagnosticMounted(false, on: .remote) }
                SettingNote("Счётчики не сохраняют текст и нажатые клавиши. Перейдите в RDP, выполните сочетание и вернитесь сюда.")
            }
            if !shortcuts.conflicts.isEmpty {
                VStack(alignment:.leading,spacing:6) {
                    Label(L("Исправьте одинаковые сочетания"),systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                    Text(shortcuts.conflicts.map { L($0) }.joined(separator:", ")).font(.caption)
                    SettingNote("Эти команды не отправляются, пока их назначения совпадают. Откройте «Изменить…» и выберите другое сочетание.")
                }
            }
            SettingsCard("clients", "Приложения RDP", expanded: false) {
                ForEach(Array(model.engine.rdpApplications.enumerated()), id: \.offset) { _, item in
                    let identifier=item["id"] as? String ?? ""
                    HStack {
                        Toggle(item["name"] as? String ?? identifier, isOn: Binding(get: { item["enabled"] as? Bool ?? false }, set: { model.engine.setRDPApplicationEnabled($0, identifier: identifier) }))
                        if item["builtin"] as? Bool != true { Button { model.engine.removeRDPApplication(identifier) } label: { Image(systemName:"minus.circle") }.accessibilityLabel(L("Удалить")) }
                    }
                }
                Button(L("Добавить приложение…")) { model.choosingRDPApp=true }
                if !model.engine.rdpApplicationError.isEmpty { Text(model.engine.rdpApplicationError).foregroundStyle(.red) }
            }
            SettingsCard("exclusion", "Не переключать язык на Mac в RDP", summary: "Только при активном окне RDP", enabled: engineBinding(\.excludeRDP), expanded: false) {
                SettingNote("После перехода в другое приложение переключатель снова работает. Назначения RDP управляются отдельно.")
            }
            SettingsCard("modifiers", "Модификаторы в RDP", enabled: engineBinding(\.rdpRemapEnabled), expanded: false) {
                ForEach(0..<3, id: \.self) { source in
                    Picker(["Command", "Option", "Control"][source], selection: Binding(get: { model.engine.rdpDestination(source) }, set: { model.engine.setRDPDestination($0, source: source) })) {
                        Text("Control").tag(0); Text("Alt").tag(1); Text("Windows").tag(2)
                    }
                }
            }
            SettingsCard("windows", "Сочетания Windows", summary: "Окна, текст и документы", enabled: sectionBinding(\.windowsEnabled)) {
                ForEach(ShortcutConfiguration.groups.filter { $0 != "Редактор кода" }, id: \.self) { group in
                    SettingsCard("group-"+group, group, enabled: Binding(get: { shortcuts.settings.groups[group] != false }, set: { shortcuts.settings.groups[group]=$0 }), expanded: false) {
                        rulesView(shortcuts.visibleRules.filter { !$0.custom && $0.profile == nil && $0.group == group })
                    }
                }
            }
            SettingsCard("ide", "Редактор кода · профиль IDE", summary: ShortcutConfiguration.profiles.first { $0.0 == shortcuts.settings.profile }?.1 ?? "", enabled: sectionBinding(\.ideEnabled)) {
                Picker(L("IDE на сервере"), selection: $shortcuts.settings.profile) {
                    ForEach(ShortcutConfiguration.profiles, id: \.0) { Text($0.1).tag($0.0) }
                }
                if shortcuts.settings.profile == "edt" { SettingNote("Сочетания EDT нужно сверить со схемой «Общие → Клавиши». Удаление комментария не подменяется переключением.") }
                SettingsCard("code", "Редактор кода", enabled: Binding(get: { shortcuts.settings.groups["Редактор кода"] != false }, set: { shortcuts.settings.groups["Редактор кода"]=$0 })) {
                    rulesView(shortcuts.visibleRules.filter { $0.profile != nil })
                }
            }
            SettingsCard("custom", "Свои сочетания", enabled: sectionBinding(\.customEnabled)) {
                rulesView(shortcuts.visibleRules.filter(\.custom))
                Button(L("Добавить своё сочетание…")) { screen.editor=ShortcutRule(id:UUID().uuidString, name:"", group:"Свои сочетания", source:"", targets:[""], enabled:true, custom:true) }.disabled(shortcuts.settings.rules.count>=128)
            }
            HStack {
                Label(model.engine.rdpPermissionGranted ? L("Доступ предоставлен") : L("Для отправки клавиш требуется «Универсальный доступ»."), systemImage: model.engine.rdpPermissionGranted ? "checkmark.shield" : "exclamationmark.triangle")
                Spacer()
                Button(L("Открыть настройки доступа…")) { model.engine.requestSystemSwitchPermission() }
            }
            SettingNote("Выключенный раздел сохраняет назначения. Сворачивание только скрывает содержимое. Сочетания Windows не зависят от выбранной IDE.")
        }.fileImporter(isPresented:$model.choosingRDPApp, allowedContentTypes:[.applicationBundle]) { result in
            if case .success(let url)=result { let scoped=url.startAccessingSecurityScopedResource(); model.engine.addRDPApplication(url); if scoped { url.stopAccessingSecurityScopedResource() } }
        }
    }
    private var general: some View {
        page {
            PageIntro(symbol:"gearshape", title:"Основные", subtitle:"Автозапуск, язык интерфейса и приватность.")
            SettingsCard("login", "Запуск при входе", enabled: Binding(get:{model.loginEnabled},set:{model.setLogin($0)}), expanded:false) {
                SettingNote("Храните приложение в постоянном месте, например в папке «Программы».")
            }
            SettingsCard("interface", "Язык приложения") {
                Picker(L("Язык приложения"), selection:$model.interfaceLanguage) { Text("Русский").tag("ru"); Text("English").tag("en") }
                SettingNote("Изменение применяется сразу и не меняет раскладку клавиатуры.")
            }
            SettingsCard("privacy", "Приватность", expanded:false) {
                Label(L("Введённый текст не сохраняется"), systemImage:"lock")
                Label(L("Сетевые запросы не выполняются"), systemImage:"network.slash")
                SettingNote("Нет постоянного опроса и задержки распознавания. Назначения клавиш заранее собраны в таблицу. Обработчик RDP работает только в активном выбранном приложении.")
            }
            SettingsCard("about", "О приложении", summary:"MacOSWindowsLanguageChanger · \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                SettingNote("Личное и рабочее использование разрешено. Продажа и платное распространение приложения запрещены.")
                Button(L("Открыть условия лицензии…")) { if let url=Bundle.main.url(forResource:"LICENSE",withExtension:"txt") { NSWorkspace.shared.open(url) } }
            }
        }
    }
}
struct RuntimeLanguageLabel: View {
    @ObservedObject var runtime: EngineRuntimeState
    var body: some View { Text(runtime.engine.languageCode).accessibilityLabel(runtime.engine.languageName) }
}
struct RuntimeMessage: View {
    @ObservedObject var runtime: EngineRuntimeState
    var body: some View {
        if !runtime.engine.message.isEmpty { Text(runtime.engine.message).foregroundStyle(.red) }
    }
}
struct RuntimeDiagnostic: View {
    @ObservedObject var runtime: EngineRuntimeState
    var remote = false
    var body: some View {
        Text(remote ? runtime.engine.rdpDiagnostic : runtime.engine.diagnostic)
            .font(.caption.monospaced()).textSelection(.enabled)
    }
}
struct AppearanceSettings: View {
    @ObservedObject var appearance: MenuAppearance
    let runtime: EngineRuntimeState
    private let symbols=[("keyboard","Клавиатура"),("globe","Глобус"),("character.bubble","Языки"),("command","Command"),("arrow.left.arrow.right","Переключение")]
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                PageIntro(symbol:"menubar.rectangle",title:"Оформление",subtitle:"Значок и раскладка в строке меню")
                SettingsCard("menu", "Отображение в строке меню", enabled:$appearance.enabled) {
                    Toggle(L("Показывать текущую раскладку"),isOn:$appearance.showLanguage)
                    Picker(L("Значок"),selection:$appearance.iconKind) {
                        Text(L("Системный символ")).tag(0); Text(L("Эмодзи")).tag(1); Text(L("Своя картинка")).tag(2)
                    }
                    if appearance.iconKind == 0 {
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:90))],spacing:8) {
                            ForEach(symbols,id:\.0) { symbol,title in
                                Button { appearance.symbol=symbol } label: {
                                    VStack(spacing:7) { Image(systemName:symbol).font(.title2); Text(L(title)).font(.caption) }.frame(maxWidth:.infinity).padding(.vertical,10)
                                }.buttonStyle(.plain).background(appearance.symbol==symbol ? Color.accentColor.opacity(0.12) : Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:7))
                                    .accessibilityAddTraits(appearance.symbol==symbol ? [.isSelected] : [])
                            }
                        }
                    } else if appearance.iconKind == 1 {
                        TextField(L("Эмодзи"),text:$appearance.emoji).textFieldStyle(.roundedBorder)
                        SettingNote("Откройте выбор эмодзи через Control + Command + пробел. Используется первый символ.")
                    } else {
                        Button(L("Выбрать изображение…")) { appearance.chooseImage() }
                        if !appearance.imageName.isEmpty { Text(appearance.imageName).font(.caption).foregroundStyle(.secondary) }
                        Toggle(L("Адаптировать цвет к светлой и тёмной теме"),isOn:$appearance.templateImage)
                    }
                    if !appearance.error.isEmpty { Text(appearance.error).foregroundStyle(.red) }
                    HStack {
                        Text(L("Предпросмотр строки меню")).foregroundStyle(.secondary); Spacer()
                        if let image=appearance.image { Image(nsImage:image).resizable().scaledToFit().frame(width:18,height:18) } else { Text(appearance.emojiLabel) }
                        if appearance.showLanguage { RuntimeLanguageLabel(runtime: runtime).font(.body.monospaced()) }
                    }.padding(12).background(Color(nsColor:.windowBackgroundColor),in:RoundedRectangle(cornerRadius:7))
                    SettingNote("При скрытой строке меню настройки можно открыть запуском приложения из «Программ».")
                }
            }.padding(22)
        }
    }
}
struct ShortcutEditor: View {
    @ObservedObject var configuration: ShortcutConfiguration
    let original: ShortcutRule
    @StateObject private var editing: ShortcutEditorState
    @Environment(\.dismiss) private var dismiss
    init(configuration:ShortcutConfiguration,original:ShortcutRule) { self.configuration=configuration; self.original=original; _editing=StateObject(wrappedValue:ShortcutEditorState(draft:original)) }
    private func save(replace:Bool=false) {
        guard !editing.draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, editing.draft.name.count<=70,
              editing.draft.source.count<=90, KeyStroke.parse(editing.draft.source,source:true) != nil,
              !editing.draft.targets.isEmpty, editing.draft.targets.count<=5, editing.draft.targets.allSatisfy({ $0.count<=90 && KeyStroke.parse($0) != nil }) else {
            editing.error=L("Укажите название и корректные сочетания на Mac и в Windows."); return
        }
        editing.draft.enabled=true
        let existing=configuration.conflict(with:editing.draft)
        if let existing, !replace { editing.conflict=existing; return }
        configuration.commit(editing.draft,replacing:replace ? existing : nil); dismiss()
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(L(configuration.settings.rules.contains { $0.id==original.id } ? "Изменить сочетание" : "Добавить своё сочетание")).font(.title2)
            Form {
                if editing.draft.custom { TextField(L("Название"),text:$editing.draft.name) } else { LabeledContent(L("Название"),value:L(editing.draft.name)) }
                TextField(L("На Mac"),text:$editing.draft.source)
                ShortcutRecorder { editing.draft.source=$0 }.frame(height:28)
                ForEach(editing.draft.targets.indices,id:\.self) { index in
                    HStack {
                        TextField(editing.draft.targets.count>1 ? LF("Шаг %ld",index+1) : L("В Windows"),text:Binding(get:{editing.draft.targets[index]},set:{editing.draft.targets[index]=$0}))
                        if editing.draft.targets.count>1 { Button { editing.draft.targets.remove(at:index) } label: { Image(systemName:"minus.circle") }.accessibilityLabel(L("Удалить")) }
                    }
                }
                if editing.draft.targets.isEmpty { Text(L("Не назначено")).foregroundStyle(.secondary) }
                Button(L("Добавить шаг")) { editing.draft.targets.append("") }.disabled(editing.draft.targets.count>=5)
                if editing.draft.reverse { SettingNote("В обратном порядке — с Shift") }
                SettingNote("Примеры: Ctrl + Tab, Alt + F4, Ctrl + Num /. Для последовательности добавьте отдельный шаг для каждого сочетания.")
            }
            if !editing.error.isEmpty { Text(editing.error).foregroundStyle(.red) }
            HStack { Spacer(); Button(L("Отмена")) { dismiss() }; Button(L("Сохранить")) { save() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width:560)
            .alert(L("Сочетание уже назначено"),isPresented:Binding(get:{editing.conflict != nil},set:{if !$0 {editing.conflict=nil}})) {
                Button(L("Отмена"),role:.cancel) {editing.conflict=nil}
                Button(L("Заменить прежнее назначение")) {save(replace:true)}
            } message: {Text(LF("Это сочетание используется командой «%@».",L(editing.conflict?.name ?? "")))}
    }
}

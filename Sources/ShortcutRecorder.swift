import SwiftUI
import AppKit

// A local AppKit monitor exists only while this button records a shortcut.
// It never observes input in another window or application.
final class ShortcutRecordButton: NSButton {
    var onRecord: ((UInt16, UInt, String) -> Bool)?
    private var monitor: Any?
    private var recording = false
    override var acceptsFirstResponder: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        bezelStyle = .rounded
        target = self
        action = #selector(beginRecording)
        title = L("Записать свою комбинацию…")
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    @objc private func beginRecording() {
        if recording { finish(); return }
        guard window?.makeFirstResponder(self) == true else { return }
        recording = true
        title = L("Нажмите сочетание · Esc — отмена")
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording, event.window === self.window, self.window?.firstResponder === self else { return event }
            self.capture(event)
            return nil
        }
    }
    private func capture(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        let primary = modifiers.intersection([.command, .option, .control])
        if event.keyCode == 53 && primary.isEmpty { finish(); return }
        guard !primary.isEmpty, !(54...63).contains(event.keyCode), event.keyCode < 127 else {
            title = L("Добавьте Command, Option или Control")
            return
        }
        var names: [String] = []
        if modifiers.contains(.control) { names.append("Control") }
        if modifiers.contains(.option) { names.append("Option") }
        if modifiers.contains(.shift) { names.append("Shift") }
        if modifiers.contains(.command) { names.append("Command") }
        if modifiers.contains(.function) { names.append("Fn") }
        let special: [UInt16: String] = [36:"Return",48:"Tab",49:"Space",50:"`",51:"Backspace",53:"Esc",76:"Enter",75:"Num /",65:"Num .",67:"Num *",69:"Num +",78:"Num -",81:"Num =",82:"Num 0",83:"Num 1",84:"Num 2",85:"Num 3",86:"Num 4",87:"Num 5",88:"Num 6",89:"Num 7",91:"Num 8",92:"Num 9",117:"Delete",115:"Home",119:"End",116:"Page Up",121:"Page Down",123:"Left",124:"Right",125:"Down",126:"Up",122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12"]
        let ansi: [UInt16: String] = [0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"-",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",35:"P",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",45:"N",46:"M",47:"."]
        let key = special[event.keyCode] ?? ansi[event.keyCode] ?? "Key \(event.keyCode)"
        names.append(key)
        if onRecord?(event.keyCode, modifiers.rawValue, names.joined(separator: " + ")) == true { finish() }
    }
    private func finish() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        title = L("Записать свою комбинацию…")
    }
    override func resignFirstResponder() -> Bool { finish(); return super.resignFirstResponder() }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}
struct ShortcutRecorder: NSViewRepresentable {
    let onRecord: (String) -> Void
    func makeNSView(context: Context) -> ShortcutRecordButton { ShortcutRecordButton(frame: .zero) }
    func updateNSView(_ view: ShortcutRecordButton, context: Context) {
        view.onRecord = { _, _, label in onRecord(label); return true }
    }
}

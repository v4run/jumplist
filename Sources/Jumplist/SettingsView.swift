import JumplistCore
import ServiceManagement
import SwiftUI

enum SettingsTab: Hashable { case general, keys }

/// State behind the Settings window. `config` follows the app's current config (in-app writes
/// and external edits alike); rows render from it, so a row mid-recording just keeps showing
/// its prompt until recording ends.
@MainActor
@Observable
final class SettingsModel {
  var tab: SettingsTab = .general
  var config: Config
  /// The action whose field is recording, if any.
  var recording: HotkeyAction?
  /// Per-row problem shown in red under the row.
  var errors: [HotkeyAction: String] = [:]
  var loginStatus: SMAppService.Status = .notRegistered
  var loginError: String?
  /// Set when the last config write failed ("Couldn't save to config.toml").
  var saveError: String?

  /// Writes `[section]` settings (values already TOML-formatted).
  /// Returns false when the write failed.
  @ObservationIgnored var write: (String, [(key: String, value: String)]) -> Bool
  @ObservationIgnored var openConfig: () -> Void
  /// Pauses/resumes global hotkeys for a recording.
  @ObservationIgnored var setRecordingPaused: (Bool) -> Void = { _ in }
  /// Whether recording may start (the Settings window is key).
  @ObservationIgnored var canRecord: () -> Bool = { true }
  @ObservationIgnored let recorder = KeyRecorder()

  init(
    config: Config, write: @escaping (String, [(key: String, value: String)]) -> Bool,
    openConfig: @escaping () -> Void
  ) {
    self.config = config
    self.write = write
    self.openConfig = openConfig
  }

  // MARK: General

  var launchAtLogin: Bool { loginStatus == .enabled || loginStatus == .requiresApproval }

  func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }

  func setLaunchAtLogin(_ on: Bool) {
    let service = SMAppService.mainApp
    do {
      if on { try service.register() } else { try service.unregister() }
      loginError = nil
    } catch {
      loginError = error.localizedDescription
    }
    refreshLoginStatus()
  }

  /// Writes through `write`. On failure shows an inline error and re-assigns `config` (the
  /// unchanged current one) so bound controls re-read it instead of staying visually flipped.
  @discardableResult
  func save(_ section: String, _ values: [(key: String, value: String)]) -> Bool {
    let ok = write(section, values)
    saveError = ok ? nil : "Couldn't save to config.toml"
    if !ok { config = config }
    return ok
  }

  func setSwitchPopup(_ on: Bool) { save("ui", [("switch_popup", on ? "true" : "false")]) }
  func setKeyHints(_ on: Bool) { save("ui", [("key_hints", on ? "true" : "false")]) }
  func setJumpLabels(_ on: Bool) { save("ui", [("jump_labels", on ? "true" : "false")]) }
  func setHoldToSwitch(_ on: Bool) { save("ui", [("hold_to_switch", on ? "true" : "false")]) }

  /// The overlay chord's modifiers as symbols (`⌥`), for the hold-to-switch label.
  var overlayModifiers: String {
    guard let chord = config.keys[.overlay] else { return "the modifiers" }
    let full = displayString(chord)
    let key = displayString(KeyChord(keyCode: chord.keyCode, modifiers: []))
    let mods = String(full.dropLast(key.count))
    return mods.isEmpty ? "the modifiers" : mods
  }
  func setOverlayScreen(_ s: OverlayScreen) { save("ui", [("overlay_screen", tomlStringValue(s.rawValue))]) }
  func setLayout(_ l: OverlayLayout) { save("ui", [("layout", tomlStringValue(l.rawValue))]) }
  func setWindowless(_ w: WindowlessAction) { save("ui", [("windowless", tomlStringValue(w.rawValue))]) }

  /// Takes the app's current config. When the key bindings changed (e.g. an external edit),
  /// stale errors are dropped, except on a row mid-recording (its error is for the attempt).
  func configChanged(_ new: Config) {
    if new.keys != config.keys {
      errors = errors.filter { $0.key == recording }
    }
    config = new
  }

  // MARK: Keys

  func chord(_ action: HotkeyAction) -> KeyChord? { config.keys[action] }
  func isDefault(_ action: HotkeyAction) -> Bool { config.keys[action] == Config.defaults.keys[action] }

  /// Starts recording `action`'s chord (ending any other recording first).
  func beginRecording(_ action: HotkeyAction) {
    recorder.stop()
    guard canRecord() else { return }
    errors[action] = nil
    recording = action
    setRecordingPaused(true)
    recorder.start(
      onKey: { [weak self] event in self?.recorded(event, for: action) ?? true },
      onEnd: { [weak self] in
        guard let self else { return }
        if self.recording == action { self.recording = nil }
        self.setRecordingPaused(false)
      })
  }

  func endRecording() { recorder.stop() }

  /// Handles one keyDown while recording; true ends recording.
  private func recorded(_ event: NSEvent, for action: HotkeyAction) -> Bool {
    let chord = KeyRecorder.chord(for: event)
    if chord.keyCode == 53, chord.modifiers.isEmpty {  // Esc: cancel
      errors[action] = nil
      return true
    }
    return bind(chord, to: action)
  }

  /// Writes `chord` for `action` unless it is invalid (the reason is shown under the row).
  @discardableResult
  func bind(_ chord: KeyChord, to action: HotkeyAction) -> Bool {
    guard let text = formatKeyChord(chord) else {
      errors[action] = "Unsupported key"
      return false
    }
    if let problem = chordProblem(chord, for: action, in: config.keys) {
      errors[action] = problem
      return false
    }
    errors[action] = nil
    return save("keys", [(action.rawValue, tomlStringValue(text))])
  }

  func reset(_ action: HotkeyAction) {
    recorder.stop()
    guard let chord = Config.defaults.keys[action] else { return }
    bind(chord, to: action)
  }

  /// Writes all six defaults in one go (so a swapped pair never conflicts midway).
  func restoreDefaults() {
    recorder.stop()
    errors = [:]
    let values = HotkeyAction.allCases.compactMap { action -> (key: String, value: String)? in
      guard let chord = Config.defaults.keys[action], let text = formatKeyChord(chord) else { return nil }
      return (action.rawValue, tomlStringValue(text))
    }
    save("keys", values)
  }
}

struct SettingsView: View {
  @Bindable var model: SettingsModel

  var body: some View {
    VStack(spacing: 6) {
      tabs
      if let error = model.saveError {
        Text(error).foregroundStyle(.red).font(.callout)
      }
    }
    .padding(12)
    .frame(width: 520, height: 580)
  }

  /// Classic in-content tabs where available (macOS 15+): the default style on newer systems
  /// moves the tabs into a window toolbar and hides the title.
  @ViewBuilder private var tabs: some View {
    let view = TabView(selection: $model.tab) {
      GeneralSettings(model: model)
        .tabItem { Text("General") }
        .tag(SettingsTab.general)
      KeySettings(model: model)
        .tabItem { Text("Keys") }
        .tag(SettingsTab.keys)
    }
    if #available(macOS 15, *) {
      view.tabViewStyle(.grouped)
    } else {
      view
    }
  }
}

private struct GeneralSettings: View {
  let model: SettingsModel

  var body: some View {
    Form {
      Section {
        Toggle(
          "Launch at login",
          isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        if model.loginStatus == .requiresApproval {
          HStack {
            Text("Needs approval in System Settings").foregroundStyle(.secondary)
            Spacer()
            Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
          }
        }
        if let error = model.loginError {
          Text(error).foregroundStyle(.red).font(.callout)
        }
      }
      Section {
        Toggle(
          "Show switch popup",
          isOn: Binding(get: { model.config.ui.switchPopup }, set: { model.setSwitchPopup($0) }))
        Toggle(
          "Show key hints",
          isOn: Binding(get: { model.config.ui.keyHints }, set: { model.setKeyHints($0) }))
        Toggle(
          "Show jump labels",
          isOn: Binding(get: { model.config.ui.jumpLabels }, set: { model.setJumpLabels($0) }))
        Toggle(
          "Hold \(model.overlayModifiers) to switch on release",
          isOn: Binding(get: { model.config.ui.holdToSwitch }, set: { model.setHoldToSwitch($0) }))
        Picker(
          "Overlay layout",
          selection: Binding(get: { model.config.ui.layout }, set: { model.setLayout($0) })
        ) {
          Text("Columns").tag(OverlayLayout.columns)
          Text("List").tag(OverlayLayout.list)
          Text("Strip").tag(OverlayLayout.strip)
        }
        .pickerStyle(.radioGroup)
        Picker(
          "Overlay opens on",
          selection: Binding(get: { model.config.ui.overlayScreen }, set: { model.setOverlayScreen($0) })
        ) {
          Text("Screen of the focused window").tag(OverlayScreen.focused)
          Text("Screen with the mouse pointer").tag(OverlayScreen.mouse)
        }
        .pickerStyle(.radioGroup)
        Picker(
          "Selecting a windowless app",
          selection: Binding(get: { model.config.ui.windowless }, set: { model.setWindowless($0) })
        ) {
          Text("Brings it forward (like ⌘⇥)").tag(WindowlessAction.activate)
          Text("Opens a window (like a Dock click)").tag(WindowlessAction.reopen)
        }
        .pickerStyle(.radioGroup)
        Text("⇧⏎ in the overlay always opens a window.").font(.callout).foregroundStyle(.secondary)
      }
      Section {
        HStack {
          Text("Groups and all settings live in config.toml.").foregroundStyle(.secondary)
          Spacer()
          Button("Open config.toml") { model.openConfig() }
        }
      }
    }
    .formStyle(.grouped)
    .onAppear { model.refreshLoginStatus() }
  }
}

private struct KeySettings: View {
  let model: SettingsModel

  var body: some View {
    Form {
      Section {
        ForEach(HotkeyAction.allCases, id: \.self) { action in
          KeyRow(model: model, action: action)
        }
      } footer: {
        HStack {
          Text("Click a shortcut, then press the new keys. Esc cancels.")
            .foregroundStyle(.secondary).font(.callout)
          Spacer()
          Button("Restore defaults") { model.restoreDefaults() }
        }
      }
    }
    .formStyle(.grouped)
  }
}

private struct KeyRow: View {
  let model: SettingsModel
  let action: HotkeyAction

  var body: some View {
    let recording = model.recording == action
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(action.title)
        Spacer()
        Button {
          model.beginRecording(action)
        } label: {
          Text(recording ? "Type shortcut…" : model.chord(action).map(displayString) ?? "None")
            .foregroundStyle(recording ? Color.secondary : Color.primary)
            .frame(width: 130, height: 22)
            .background(
              RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(
              RoundedRectangle(cornerRadius: 5)
                .strokeBorder(
                  recording ? Color.accentColor : Color(nsColor: .separatorColor),
                  lineWidth: recording ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(action.title) shortcut")
        Button {
          model.reset(action)
        } label: {
          Image(systemName: "arrow.counterclockwise")
        }
        .buttonStyle(.borderless)
        .help("Restore default")
        .disabled(model.isDefault(action))
      }
      if let error = model.errors[action] {
        Text(error).foregroundStyle(.red).font(.callout)
      }
    }
  }
}

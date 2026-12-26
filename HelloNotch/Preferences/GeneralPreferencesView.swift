import Foundation
import SwiftUI

struct GeneralPreferencesView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var permissions = PermissionsManager.shared

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at Login", isOn: Binding(
                    get: { permissions.isLoginItemEnabled },
                    set: { enabled in
                        if enabled {
                            permissions.requestLoginItem()
                        } else {
                            permissions.unregisterLoginItem()
                        }
                    }
                ))
                .pointerOnHover()

                Picker("Default Tab", selection: Binding(
                    get: {
                        settings.visibleBarModules.contains(settings.defaultModule)
                            ? settings.defaultModule
                            : (settings.visibleBarModules.first ?? .shelf)
                    },
                    set: { newValue in
                        settings.defaultModule = newValue
                    }
                )) {
                    ForEach(settings.visibleBarModules) { module in
                        Text(module.title).tag(module)
                    }
                }

                Toggle("Show in Menu Bar", isOn: $settings.showMenuBarIcon)
                    .pointerOnHover()
                    .onChange(of: settings.showMenuBarIcon) { _, _ in
                        NotificationCenter.default.post(name: .notchZoneMenuBarVisibilityChanged, object: nil)
                    }
            }

            if !permissions.isLoginItemEnabled {
                Section {
                    PermissionCardView(kind: .loginItems, embeddedInForm: true)
                }
            }

            Section("Appearance") {
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Notch Theme", selection: $settings.notchShapeTheme) {
                        ForEach(NotchShapeTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }

                    Text(settings.notchShapeTheme.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("Skin Mode")
                    Spacer()
                    PreferencesSegmentedControl(
                        options: Array(SkinMode.allCases),
                        selection: settings.skinMode,
                        title: \.displayName
                    ) { settings.skinMode = $0 }
                }

                HStack {
                    Text("Notch Height")
                        .frame(width: 140, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { Double(min(5, max(1, settings.notchHeightLevel))) },
                            set: { settings.notchHeightLevel = Int($0.rounded()) }
                        ),
                        in: 1...5,
                        step: 1
                    )
                    let offset = (min(5, max(1, settings.notchHeightLevel)) - 3) * 2
                    Text(offset == 0 ? "0px" : String(format: "%+dpx", offset))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }

                Picker("Accent Color", selection: $settings.accentColor) {
                    ForEach(AccentColorPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                Toggle("Show Border", isOn: $settings.showNotchBorder)
                    .pointerOnHover()
            }

            Section("Glow Effects") {
                Toggle("Show Shadow Glow", isOn: $settings.showNotchShadowGlow)
                    .pointerOnHover()

                if settings.showNotchShadowGlow {
                    Picker("Glow Animation", selection: $settings.glowAnimationStyle) {
                        ForEach(GlowAnimationStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }

                    Picker("Maximum Glow Time", selection: $settings.globalMaxGlowMinutes) {
                        Text("1 min").tag(1)
                        Text("2 min").tag(2)
                        Text("3 min").tag(3)
                        Text("5 min").tag(5)
                        Text("10 min").tag(10)
                        Text("15 min").tag(15)
                        Text("30 min").tag(30)
                    }
                }
            }

            Section("Interaction") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Open Mode")
                        Spacer()
                        PreferencesSegmentedControl(
                            options: Array(NotchOpenTrigger.allCases),
                            selection: settings.openTrigger,
                            title: \.displayName
                        ) { settings.openTrigger = $0 }
                    }

                    Text(settings.openTrigger.descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("Hover Delay")
                        .frame(width: 140, alignment: .leading)
                    Slider(value: $settings.hoverDelay, in: 0.10...0.60, step: 0.05)
                    Text(String(format: "%.2fs", settings.hoverDelay))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Close Mode")
                        Spacer()
                        PreferencesSegmentedControl(
                            options: Array(NotchCloseTrigger.allCases),
                            selection: settings.closeTrigger,
                            title: \.displayName
                        ) { settings.closeTrigger = $0 }
                    }

                    Text(settings.closeTrigger.descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Swipe Down Gesture", isOn: $settings.swipeGestures)
                        .pointerOnHover()
                    Text("Swipe down inside the expanded notch to collapse it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Auto-Hide in Fullscreen", isOn: $settings.autoHideFullscreen)
                    .pointerOnHover()
            }

            Section("Animation") {
                Picker("Open Animation", selection: $settings.notchAnimationStyle) {
                    ForEach(NotchAnimationStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }

                HStack {
                    Text("Duration / Response")
                        .frame(width: 140, alignment: .leading)
                    Slider(value: $settings.notchAnimationDuration, in: 0.15...0.60, step: 0.05)
                    Text(String(format: "%.2fs", settings.notchAnimationDuration))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            if permissions.isLoginItemEnabled {
                Section {
                    PermissionCardView(kind: .loginItems, embeddedInForm: true)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 6)
        .onAppear {
            permissions.refresh()
        }
    }
}

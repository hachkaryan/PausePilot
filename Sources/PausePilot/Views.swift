import SwiftUI

@available(macOS 14.2, *)
struct PausePilotPopover: View {
    @ObservedObject var model: PausePilotModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 0) {
            header
            status
            controls
            footer
        }
        .frame(width: 360)
        .padding(10)
        .background(.ultraThinMaterial)
    }

    private var header: some View {
        HStack(spacing: 12) {
            AppMark(size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text("PausePilot")
                    .font(.system(.headline, design: .rounded).weight(.semibold))
                Text("Telegram → Яндекс Музыка · Spotify")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { model.isMonitoring }, set: { _ in model.toggleMonitoring() }))
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(12)
        .pausePilotGlass(cornerRadius: 18)
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    Circle()
                        .fill((model.telegramDetected ? Color.orange : Color.green).opacity(0.14))
                        .frame(width: 50, height: 50)
                    Image(systemName: model.telegramDetected ? "waveform" : "checkmark")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(model.telegramDetected ? .orange : .green)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.telegramDetected ? "Голосовое сообщение" : (model.isMonitoring ? "Готово слушать" : "Мониторинг выключен"))
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                    Text(model.isPausedForVoice ? "\(model.pausedMusicLabel ?? "Музыка") на паузе" : "Музыка продолжится автоматически")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 7) {
                StatusPill(icon: "message.fill", title: "Telegram", active: model.isMonitoring)
                StatusPill(icon: "music.note", title: "Музыка", active: model.isPausedForVoice)
            }
        }
        .padding(14)
        .pausePilotGlass(cornerRadius: 22)
        .padding(.top, 10)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Чувствительность", systemImage: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(String(format: "%.1f%%", model.sensitivity * 100))
                    .font(.system(size: 12, design: .rounded).weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $model.sensitivity, in: 0.005...0.03)
                .tint(.blue)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack {
            Button {
                openSettings()
            } label: {
                Text("Настройки…")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderless)
            Spacer()
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Выйти из PausePilot")
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }
}

@available(macOS 14.2, *)
struct SettingsView: View {
    @ObservedObject var model: PausePilotModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                AppMark(size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text("PausePilot")
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                    Text("Тихий помощник для музыки и голосовых сообщений")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.bottom, 22)

            VStack(alignment: .leading, spacing: 0) {
                SettingsRow(icon: "waveform", tint: .blue, title: "Автопауза Telegram", subtitle: "Приостанавливать музыку на время голосового сообщения") {
                    Toggle("", isOn: Binding(get: { model.isMonitoring }, set: { _ in model.toggleMonitoring() }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                Divider().padding(.leading, 48)
                SettingsRow(icon: "slider.horizontal.3", tint: .purple, title: "Чувствительность", subtitle: "Игнорировать короткие и тихие звуки Telegram") {
                    Text(String(format: "%.1f%%", model.sensitivity * 100))
                        .font(.system(size: 12, design: .rounded).weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $model.sensitivity, in: 0.005...0.03)
                    .tint(.blue)
                    .padding(.leading, 48)
                    .padding(.trailing, 16)
                    .padding(.bottom, 14)
                Divider().padding(.leading, 48)
                SettingsRow(icon: "power", tint: .green, title: "Запуск при входе", subtitle: "PausePilot будет доступен в строке меню после входа в macOS") {
                    Toggle("", isOn: $model.launchAtLogin)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                if let error = model.loginItemError {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .padding(.leading, 48)
                        .padding(.bottom, 10)
                }
                Divider().padding(.leading, 48)
                SettingsRow(icon: "hand.tap", tint: .orange, title: "Проверка паузы", subtitle: "Поставить активную музыку (Яндекс Музыка или Spotify) на паузу вручную") {
                    Button("Проверить") {
                        model.testPauseCommand()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                if let result = model.manualTestResult {
                    Text(result)
                        .font(.system(size: 11))
                        .foregroundStyle(model.manualTestSucceeded ? .green : .red)
                        .padding(.leading, 48)
                        .padding(.bottom, 10)
                }
            }
            .padding(.vertical, 4)
            .pausePilotGlass(cornerRadius: 20)

            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.secondary)
                Text("Яндекс Музыка и Spotify. Аудио анализируется локально и не записывается.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(28)
        .frame(minWidth: 560, minHeight: 450)
    }
}

private struct SettingsRow<Accessory: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            accessory
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct StatusPill: View {
    let icon: String
    let title: String
    let active: Bool

    var body: some View {
        Label(title, systemImage: icon)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(active ? .primary : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.quaternary, in: Capsule())
    }
}

struct AppMark: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(.blue.gradient)
            Circle()
                .fill(.white.opacity(0.18))
                .frame(width: size * 0.75)
                .offset(x: size * 0.18, y: -size * 0.22)
                .blur(radius: size * 0.08)
            Image(systemName: "pause.fill")
                .font(.system(size: size * 0.34, weight: .bold))
                .foregroundStyle(.white)
            Image(systemName: "waveform")
                .font(.system(size: size * 0.24, weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))
                .offset(y: size * 0.27)
        }
        .frame(width: size, height: size)
        .shadow(color: .blue.opacity(0.18), radius: 8, y: 3)
    }
}

private extension View {
    @ViewBuilder
    func pausePilotGlass(cornerRadius: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

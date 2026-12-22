import SwiftUI
import ToonInstallerCore

/// Same colours as the studio (Sources/ToonRenderer/StudioTheme.swift).
private enum Theme {
    static let background = Color(.sRGB, red: 0.086, green: 0.090, blue: 0.106)
    static let panel = Color(.sRGB, red: 0.118, green: 0.122, blue: 0.141)
    static let raised = Color(.sRGB, red: 0.161, green: 0.169, blue: 0.192)
    static let hairline = Color.white.opacity(0.09)
    static let accent = Color(.sRGB, red: 0.910, green: 0.639, blue: 0.239)
    static let onAccent = Color(.sRGB, red: 0.129, green: 0.090, blue: 0.031)
    static let text = Color(.sRGB, red: 0.929, green: 0.933, blue: 0.945)
    static let secondary = Color(.sRGB, red: 0.639, green: 0.651, blue: 0.686)
}

private func display(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

struct InstallerView: View {
    @ObservedObject var model: InstallerModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    switch model.step {
                    case .welcome: welcome
                    case .location: location
                    case .options: options
                    case .install: install
                    case .done: done
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 32)
                .padding(.top, 40)
                Rectangle().fill(Theme.hairline).frame(height: 1)
                footer
            }
        }
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .ignoresSafeArea()
    }

    // MARK: Frame

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Toon Studio").font(.system(size: 18, weight: .semibold)).padding(.top, 8)
            Text("Version \(model.version)").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(InstallerModel.Step.allCases, id: \.self) { step in
                    let current = step == model.step
                    let past = step.rawValue < model.step.rawValue
                    HStack(spacing: 10) {
                        Image(systemName: past ? "checkmark.circle.fill" : current ? "circle.inset.filled" : "circle")
                            .foregroundStyle(past || current ? Theme.accent : Theme.secondary)
                        Text(step.title)
                            .fontWeight(current ? .semibold : .regular)
                            .foregroundStyle(current ? Theme.text : Theme.secondary)
                    }
                    .font(.system(size: 13))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
            .padding(.top, 32)
            Spacer()
        }
        .padding(.top, 48).padding(.horizontal, 24)
        .frame(width: 208, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Theme.panel)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.step == .done {
                Button("Show in Finder") { model.showInFinder() }.buttonStyle(StudioButton())
            }
            Spacer()
            if [.location, .options].contains(model.step) || model.failure != nil {
                Button("Back") { model.back() }.buttonStyle(StudioButton())
            }
            if model.step != .install {
                Button(nextTitle) { model.next() }
                    .buttonStyle(StudioButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.problem != nil && [.location, .options].contains(model.step))
            }
        }
        .padding(.horizontal, 32)
        .frame(height: 68)
    }

    private var nextTitle: String {
        switch model.step {
        case .options: model.installedVersion == nil ? "Install" : "Replace and Install"
        case .done: model.openWhenDone ? "Open Toon Studio" : "Close"
        default: "Continue"
        }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 24, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 20)
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Install Toon Studio",
                    "Draw, animate and render cartoons on your Mac. You choose where the app and your projects go.")
            VStack(alignment: .leading, spacing: 14) {
                Label("Needs \(size(model.requiredBytes)) of free space", systemImage: "internaldrive")
                Label("Needs macOS 14 or newer and Apple silicon", systemImage: "desktopcomputer")
                Label("Projects you already have are not changed", systemImage: "folder")
            }
            .font(.system(size: 13))
        }
    }

    private var location: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Where should it go?", "Pick a place for the app and a folder for your work.")
            Text("App").font(.system(size: 13, weight: .semibold)).padding(.bottom, 8)
            VStack(spacing: 8) {
                placeRow(.everyone, "Applications", "Recommended. Everyone who uses this Mac can open it.")
                placeRow(.justMe, "My Applications", "Only in your account, in ~/Applications.")
                placeRow(.custom, "Another folder",
                         model.customFolder.map(display) ?? "Any folder or drive you like.")
            }
            Text("Your projects").font(.system(size: 13, weight: .semibold)).padding(.top, 18).padding(.bottom, 8)
            HStack {
                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                Text(display(model.workFolder)).lineLimit(1).truncationMode(.middle)
                    .help(model.workFolder.path)
                Spacer()
                Button("Change…") { model.chooseWorkFolder() }.buttonStyle(StudioButton())
                    .accessibilityLabel("Change projects folder")
            }
            .font(.system(size: 13))
            .padding(.leading, 12).padding(.trailing, 8).frame(height: 44)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            problemOrSpace.padding(.top, 10)
        }
    }

    private func placeRow(_ place: InstallerModel.Place, _ title: String, _ detail: String) -> some View {
        let selected = model.place == place
        return Button {
            if place == .custom { model.chooseAppFolder() } else { model.place = place }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Theme.accent : Theme.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if place == .custom { Text("Choose…").font(.system(size: 12)).foregroundStyle(Theme.accent) }
            }
            .padding(.horizontal, 12).frame(height: 46)
            .background(selected ? Theme.raised : Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var problemOrSpace: some View {
        if let problem = model.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.accent).font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        } else if let available = model.availableBytes {
            Text("\(size(model.requiredBytes)) needed, \(size(available)) free")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Ready to install", "Check the details, then press \(nextTitle).")
            VStack(alignment: .leading, spacing: 12) {
                summary("App", display(model.plan.appURL))
                summary("Projects", display(model.workFolder))
                if let old = model.installedVersion {
                    summary("Replaces", "Toon Studio \(old)")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            if model.workMoved {
                Text("Work you already have stays in \(display(model.previousWorkFolder)). Toon Studio can still open it from there.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Put a shortcut on the Desktop", isOn: $model.desktopShortcut)
                .toggleStyle(.checkbox).font(.system(size: 13)).padding(.top, 20)
            if model.problem != nil { problemOrSpace.padding(.top, 12) }
        }
    }

    private func summary(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(Theme.secondary).frame(width: 72, alignment: .leading)
            Text(value).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(value)
        }
        .font(.system(size: 13))
    }

    @ViewBuilder private var install: some View {
        if let failure = model.failure {
            heading("Toon Studio was not installed", failure)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                heading("Installing", "This takes a few seconds.")
                ProgressView(value: model.progress).progressViewStyle(.linear)
                Text(model.status).font(.system(size: 12)).foregroundStyle(Theme.secondary).padding(.top, 8)
            }
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 40))
                .foregroundStyle(Theme.accent).padding(.bottom, 12).accessibilityHidden(true)
            heading("Toon Studio is installed", "You can move this installer to the Trash.")
            summary("App", display(model.plan.appURL))
            summary("Projects", display(model.workFolder)).padding(.top, 8)
            Toggle("Open Toon Studio now", isOn: $model.openWhenDone)
                .toggleStyle(.checkbox).font(.system(size: 13)).padding(.top, 20)
        }
    }
}

private struct StudioButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .regular))
            .padding(.horizontal, 14).frame(height: 30)
            .foregroundStyle(primary ? Theme.onAccent : Theme.text)
            .background(primary ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: 7))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

//
//  AppInjectorView.swift
//  lara
//
//  Runtime dylib injector: picks an installed app and a .dylib from lara's
//  Documents folder, launches the app and calls dlopen inside it through
//  RemoteCall. The loaded dylib lives until the target app is terminated.
//

import SwiftUI
import Darwin

struct InjectorApp: Identifiable {
    let id: String
    let name: String
    let bundleID: String
    let bundlePath: String
    let executable: String
    let dataContainer: String
    let icon: UIImage?
}

struct AppInjectorView: View {
    @ObservedObject private var mgr = laramgr.shared
    @State private var query = ""
    @State private var apps: [InjectorApp] = []
    @State private var dylibs: [String] = []
    @State private var selectedApp: InjectorApp? = nil
    @State private var selectedDylib: String? = nil
    @State private var busy = false
    @State private var status: String = ""
    @State private var lastError: String = ""

    private var filteredApps: [InjectorApp] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return apps }
        let q = trimmed.lowercased()
        return apps.filter {
            $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
        }
    }

    private var ready: Bool {
        mgr.dsready && mgr.sbxready
    }

    var body: some View {
        List {
            if !ready {
                Section {
                    Text("Run the exploit and the sandbox escape first.")
                        .foregroundColor(.secondary)
                } header: {
                    Text("Status")
                }
            }

            Section {
                if dylibs.isEmpty {
                    Text("No .dylib files found. Put dylib files into lara-f2's Documents folder (Files app > On My iPhone > lara-f2), then tap Reload.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(dylibs, id: \.self) { path in
                        Button {
                            selectedDylib = path
                        } label: {
                            HStack {
                                Image(systemName: "shippingbox")
                                    .foregroundColor(.accentColor)
                                Text((path as NSString).lastPathComponent)
                                    .foregroundColor(.primary)
                                Spacer()
                                if selectedDylib == path {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                }
                Button {
                    loadDylibs()
                    loadApps()
                } label: {
                    Label("Reload Dylibs & Apps", systemImage: "arrow.clockwise")
                }
                .disabled(busy)
            } header: {
                Text("Dylib")
            } footer: {
                Text("The dylib must be loadable by the target app. Sideloaded apps that already load tweaks from Documents usually accept one; App Store apps may reject unsigned dylibs.")
            }

            if let app = selectedApp {
                Section {
                    HStack {
                        appIcon(app)
                        VStack(alignment: .leading) {
                            Text(app.name).font(.headline)
                            Text(app.bundleID).font(.caption).foregroundColor(.secondary)
                            Text(app.executable).font(.caption2).foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("Selected App")
                }
            }

            Section {
                HStack {
                    TextField("Search apps", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if filteredApps.isEmpty {
                    Text("No apps found.")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(filteredApps) { app in
                        Button {
                            selectedApp = app
                        } label: {
                            HStack {
                                appIcon(app)
                                VStack(alignment: .leading) {
                                    Text(app.name).foregroundColor(.primary)
                                    Text(app.bundleID).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                if selectedApp?.id == app.id {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Target App")
            }

            Section {
                Button {
                    inject()
                } label: {
                    HStack {
                        Spacer()
                        if busy {
                            ProgressView()
                                .padding(.trailing, 6)
                        }
                        Text(busy ? "Injecting..." : "Inject & Open App")
                            .bold()
                        Spacer()
                    }
                }
                .disabled(busy || selectedApp == nil || selectedDylib == nil || !ready)

                if !status.isEmpty {
                    Text(status)
                        .font(.footnote)
                        .foregroundColor(lastError.isEmpty ? .secondary : .red)
                }
            } header: {
                Text("Inject")
            } footer: {
                Text("Injection is in-memory. It lasts until the target app is terminated; after a cold start, inject again. The target app is brought to the front during injection and you are returned here.")
            }
        }
        .navigationTitle("Dylib Injector")
        .onAppear {
            loadDylibs()
            if mgr.sbxready { loadApps() }
        }
        .onChange(of: mgr.sbxready) { isReady in
            if isReady { loadApps() } else { apps.removeAll() }
        }
    }

    @ViewBuilder
    private func appIcon(_ app: InjectorApp) -> some View {
        if let icon = app.icon {
            Image(uiImage: icon)
                .resizable()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9))
        } else {
            Image(systemName: "app")
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .foregroundColor(.secondary)
        }
    }

    private func documentsURL() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Documents")
    }

    private func loadDylibs() {
        let docs = documentsURL()
        let fm = FileManager.default
        var found: [String] = []
        if let en = fm.enumerator(at: docs, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in en {
                if url.pathExtension.lowercased() == "dylib" {
                    found.append(url.path)
                }
            }
        }
        found.sort()
        dylibs = found
        if let selected = selectedDylib, !found.contains(selected) {
            selectedDylib = found.first
        } else if selectedDylib == nil {
            selectedDylib = found.first
        }
    }

    private func loadApps() {
        guard mgr.sbxready else {
            apps.removeAll()
            return
        }
        let ownBundle = Bundle.main.bundleIdentifier ?? ""
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let bundleRoot = "/private/var/containers/Bundle/Application"
            let dataRoot = "/private/var/mobile/Containers/Data/Application"

            var containers: [String: String] = [:]
            if let dataDirs = try? fm.contentsOfDirectory(atPath: dataRoot) {
                for d in dataDirs {
                    let meta = dataRoot + "/" + d + "/.com.apple.mobile_container_manager.metadata.plist"
                    if let plist = NSDictionary(contentsOfFile: meta),
                       let bid = plist["MCMMetadataIdentifier"] as? String {
                        containers[bid] = dataRoot + "/" + d
                    }
                }
            }

            var results: [InjectorApp] = []
            if let bundles = try? fm.contentsOfDirectory(atPath: bundleRoot) {
                for bundle in bundles {
                    let appDir = bundleRoot + "/" + bundle
                    guard let contents = try? fm.contentsOfDirectory(atPath: appDir) else { continue }
                    for item in contents where item.hasSuffix(".app") {
                        let appPath = appDir + "/" + item
                        guard let info = NSDictionary(contentsOfFile: appPath + "/Info.plist") as? [String: Any],
                              let bid = info["CFBundleIdentifier"] as? String,
                              let exec = info["CFBundleExecutable"] as? String,
                              !bid.isEmpty, !exec.isEmpty,
                              bid != ownBundle,
                              let container = containers[bid] else { continue }

                        let name = (info["CFBundleDisplayName"] as? String)
                            ?? (info["CFBundleName"] as? String)
                            ?? (item as NSString).deletingPathExtension

                        var icon: UIImage? = nil
                        if let icons = info["CFBundleIcons"] as? [String: Any],
                           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
                           let iconFiles = primary["CFBundleIconFiles"] as? [String],
                           let iconName = iconFiles.last {
                            let iconPath = appPath + "/" + iconName
                            if let img = UIImage(contentsOfFile: iconPath) {
                                icon = img
                            } else if let img = UIImage(contentsOfFile: iconPath + "@2x.png") {
                                icon = img
                            } else if let img = UIImage(contentsOfFile: iconPath + ".png") {
                                icon = img
                            }
                        }

                        results.append(InjectorApp(
                            id: bid, name: name, bundleID: bid, bundlePath: appPath,
                            executable: exec, dataContainer: container, icon: icon))
                        break
                    }
                }
            }
            results.sort { $0.name.lowercased() < $1.name.lowercased() }
            DispatchQueue.main.async {
                apps = results
                if let sel = selectedApp, !results.contains(where: { $0.id == sel.id }) {
                    selectedApp = nil
                }
            }
        }
    }

    private func inject() {
        guard !busy, let app = selectedApp, let src = selectedDylib else { return }
        guard mgr.dsready else {
            status = "Kernel R/W is not ready. Run the exploit first."
            lastError = status
            return
        }
        guard mgr.sbxready else {
            status = "Sandbox escape is not ready. Run Initialize System first."
            lastError = status
            return
        }

        lastError = ""
        status = "Preparing..."
        busy = true

        // Stay alive while the target app is in the foreground.
        let wasKeepAlive = kaenabled
        if !wasKeepAlive { toggleka() }
        mgr.injectorHoldBackground = true

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "LaraDylibInject") {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }

        let appRun = app
        let dylibName = (src as NSString).lastPathComponent
        let destDir = app.dataContainer + "/Documents/LaraInject"
        let destPath = destDir + "/" + dylibName
        let keepAliveWasOn = wasKeepAlive
        let task = bgTask

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            do {
                try fm.createDirectory(atPath: destDir, withIntermediateDirectories: true)
                if fm.fileExists(atPath: destPath) {
                    try fm.removeItem(atPath: destPath)
                }
                try fm.copyItem(atPath: src, toPath: destPath)
                try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: destPath)
            } catch {
                self.finishInject(task: task, keepAliveWasOn: keepAliveWasOn,
                                  app: appRun, dylib: dylibName,
                                  message: "Copy failed: \(error.localizedDescription)", ok: false)
                return
            }

            DispatchQueue.main.async { self.status = "Launching \(appRun.name)..." }
            guard launch_app(appRun.bundleID) == 0 else {
                self.finishInject(task: task, keepAliveWasOn: keepAliveWasOn,
                                  app: appRun, dylib: dylibName,
                                  message: "Could not launch \(appRun.name)", ok: false)
                return
            }

            // Wait for the target process to appear, then give it a moment to
            // finish dyld/UIKit startup before attaching RemoteCall.
            var pid: pid_t = -1
            for _ in 0..<50 {
                pid = find_process_pid(appRun.executable)
                if pid > 0 { break }
                usleep(200_000)
            }
            guard pid > 0 else {
                self.finishInject(task: task, keepAliveWasOn: keepAliveWasOn,
                                  app: appRun, dylib: dylibName,
                                  message: "Target process \(appRun.executable) not found", ok: false)
                return
            }
            DispatchQueue.main.async { self.status = "Process \(pid) found, waiting for launch..." }
            usleep(2_000_000)

            DispatchQueue.main.async { self.status = "Injecting into \(appRun.name)..." }
            var errbuf = [CChar](repeating: 0, count: 512)
            let rc = lara_inject_dylib(appRun.executable, destPath, &errbuf, errbuf.count)
            let detail = String(cString: errbuf)
            if rc == 0 {
                self.finishInject(task: task, keepAliveWasOn: keepAliveWasOn,
                                  app: appRun, dylib: dylibName,
                                  message: "Injected \(dylibName) into \(appRun.name). Open the app to use it. (\(detail))",
                                  ok: true)
            } else {
                self.finishInject(task: task, keepAliveWasOn: keepAliveWasOn,
                                  app: appRun, dylib: dylibName,
                                  message: "Inject failed (code \(rc)): \(detail)", ok: false)
            }
        }
    }

    private func finishInject(task: UIBackgroundTaskIdentifier, keepAliveWasOn: Bool,
                              app: InjectorApp, dylib: String, message: String, ok: Bool) {
        DispatchQueue.main.async {
            if let own = Bundle.main.bundleIdentifier {
                _ = launch_app(own)
            }
            self.status = message
            self.lastError = ok ? "" : message
            self.busy = false
            self.mgr.logmsg("(inject) \(message)")

            // Keep the background hold until lara is active again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if !keepAliveWasOn && kaenabled {
                    toggleka()
                }
                self.mgr.injectorHoldBackground = false
                if task != .invalid {
                    UIApplication.shared.endBackgroundTask(task)
                }
            }
        }
    }
}

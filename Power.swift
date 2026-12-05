import Cocoa
import SwiftUI

// Force shutdown / restart without an admin password:
// force-quit every regular app (no "save changes?" prompts can block), then ask
// loginwindow to shut down/restart, which skips the system confirmation dialog.

enum PowerAction: String, Identifiable {
    case shutdown, restart
    var id: String { rawValue }
    var title: String { self == .shutdown ? "إطفاء بالإجبار" : "ريستارت بالإجبار" }
    var symbol: String { self == .shutdown ? "power" : "arrow.clockwise" }
    var color: Color { self == .shutdown ? .red : .orange }
    /// loginwindow Apple Event codes: rsdn = shut down, rrst = restart (no confirmation).
    var eventCode: String { self == .shutdown ? "rsdn" : "rrst" }
}

private let keepRunning: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver"]

@MainActor
func appsToForceQuit() -> [NSRunningApplication] {
    let me = NSRunningApplication.current.processIdentifier
    return NSWorkspace.shared.runningApplications.filter {
        $0.activationPolicy == .regular && $0.processIdentifier != me && !keepRunning.contains($0.bundleIdentifier ?? "")
    }
}

@MainActor
func forcePower(_ action: PowerAction) async {
    appsToForceQuit().forEach { $0.forceTerminate() }
    try? await Task.sleep(for: .seconds(1.5))
    let r = await shAsync("osascript -e \(q("tell application \"loginwindow\" to «event aevt\(action.eventCode)»"))")
    if r.code != 0 { // fallback: System Events (may ask once for Automation permission)
        await shAsync("osascript -e \(q("tell application \"System Events\" to \(action == .shutdown ? "shut down" : "restart")"))")
    }
}

struct PowerView: View {
    @State private var confirm: PowerAction?
    @State private var pending: PowerAction?
    @State private var countdown = 5
    @State private var apps: [NSRunningApplication] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pending {
                Card {
                    VStack(spacing: 10) {
                        Text("\(countdown)").font(.system(size: 54, weight: .bold, design: .rounded))
                            .foregroundStyle(pending.color).contentTransition(.numericText())
                        Text(pending == .shutdown ? "الجهاز هيطفي…" : "الجهاز هيعمل ريستارت…").font(.headline)
                        Button(role: .cancel) { withAnimation { self.pending = nil } } label: {
                            Label("إلغاء", systemImage: "xmark").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(.gray)
                        .keyboardShortcut(.cancelAction)
                    }
                    .frame(maxWidth: .infinity)
                }
                .task(id: pending) { await runCountdown(pending) }
            } else {
                HStack(spacing: 10) {
                    bigButton(.shutdown)
                    bigButton(.restart)
                }
            }

            Card {
                Label("التطبيقات دي هتتقفل بالإجبار، وأي شغل مش محفوظ هيضيع:", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                if apps.isEmpty {
                    Text("مفيش تطبيقات مفتوحة").foregroundStyle(.secondary)
                } else {
                    ForEach(apps, id: \.processIdentifier) { app in
                        HStack(spacing: 8) {
                            Image(nsImage: app.icon ?? NSImage()).resizable().frame(width: 18, height: 18)
                            Text(app.localizedName ?? "؟").lineLimit(1)
                        }
                    }
                }
            }
        }
        .onAppear { apps = appsToForceQuit() }
        .alert(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { a in
            Button(a == .shutdown ? "اطفي" : "ريستارت", role: .destructive) {
                countdown = 5
                withAnimation { pending = a }
            }
            Button("إلغاء", role: .cancel) {}
        } message: { _ in
            Text("هيتقفل \(apps.count) تطبيق بالإجبار من غير حفظ. هيبدأ عد تنازلي 5 ثواني تقدر تلغي فيه.")
        }
    }

    func bigButton(_ a: PowerAction) -> some View {
        Button { apps = appsToForceQuit(); confirm = a } label: {
            VStack(spacing: 8) {
                Image(systemName: a.symbol).font(.system(size: 26, weight: .bold))
                Text(a.title).font(.subheadline.bold())
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 100)
            .background(RoundedRectangle(cornerRadius: 14).fill(a.color.gradient))
        }
        .buttonStyle(.plain)
    }

    func runCountdown(_ a: PowerAction) async {
        while countdown > 0 {
            try? await Task.sleep(for: .seconds(1))
            guard pending == a, !Task.isCancelled else { return }
            withAnimation { countdown -= 1 }
        }
        guard pending == a else { return }
        await forcePower(a)
    }
}

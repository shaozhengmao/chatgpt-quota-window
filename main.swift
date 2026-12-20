import AppKit
import SwiftUI
import UserNotifications

private let observationKey = "lastShortWindow"
private let notificationsKey = "resetNotifications"
private let advanceKey = "advanceNotifications"
private let presetsKey = "advancePresets"
private let reminderOptions = [5, 10, 15]
private let deliveredKey = "advanceDelivered"
private let tiboEnabledKey = "tiboNotifications"
private let tiboSeenKey = "tiboLastConfirmed"
private let tiboAnnouncementsKey = "tiboDeliveredAnnouncements"
private let panelWidth: CGFloat = 390

private func minutesUntilReset(_ reset: Date, now: Date) -> Int {
    max(0, Int(ceil(reset.timeIntervalSince(now) / 60)))
}

private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(sender) }
}

private struct PanelContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

final class Meter: NSObject, ObservableObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    @Published private(set) var usage: Usage?
    @Published private(set) var refreshedAt: Date?
    @Published private(set) var error: String?
    @Published private(set) var refreshing = false
    @Published private(set) var notificationStatus: String?
    @Published private(set) var notifications = UserDefaults.standard.bool(forKey: notificationsKey)
    @Published private(set) var tiboEnabled = UserDefaults.standard.bool(forKey: tiboEnabledKey)
    @Published private(set) var tiboLastReset = UserDefaults.standard.object(forKey: tiboSeenKey) as? Date
    @Published private(set) var tiboUpcoming: TiboFeed.UpcomingReset?
    @Published private(set) var tiboUnavailable = false
    @Published private(set) var presets: Set<Int> = {
        let settings = UserDefaults.standard
        let enabled = (settings.object(forKey: advanceKey) as? Bool) ?? settings.bool(forKey: notificationsKey)
        guard enabled else { return [] }
        return Set(settings.array(forKey: presetsKey) as? [Int] ?? [15]).intersection(reminderOptions)
    }()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = MenuPanel(
        contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 430),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
    )
    private var contentHeight: CGFloat = 430
    private var outsideClickMonitor: Any?
    private var nextRefresh: Timer?
    private var statusCountdownTimer: Timer?
    private var tiboTimer: Timer?
    private var tiboTask: Task<Void, Never>?
    private var pendingTiboAnnouncements = Set<String>()
    private var nextTiboCheck: Date = .distantPast
    private var wakeObserver: NSObjectProtocol?
    private var observation = UserDefaults.standard.data(forKey: observationKey)
        .flatMap { try? JSONDecoder().decode(ResetObservation.self, from: $0) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: Dashboard(meter: self) { [weak self] height in
            guard let self, height > 0, abs(self.contentHeight - height) > 1 else { return }
            self.contentHeight = height
            if self.panel.isVisible { self.positionPanel() }
        })
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in self?.panel.orderOut(nil)
        }

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "gauge.with.needle", accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(togglePanel)
            button.setAccessibilityLabel("ChatGPT 额度")
        }
        updateStatusItem()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateStatusItem()
            self?.refresh()
            self?.refreshTibo()
        }
        refresh()
        refreshTibo()
        if CommandLine.arguments.contains("--show-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.togglePanel() }
        }
    }

    @objc private func togglePanel() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            guard positionPanel() else { return }
            panel.makeKeyAndOrderFront(nil)
        }
    }

    @discardableResult
    private func positionPanel() -> Bool {
        guard let button = statusItem.button, let window = button.window,
              let screen = window.screen ?? NSScreen.main else { return false }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame.insetBy(dx: 8, dy: 6)
        let top = min(anchor.minY - 6, visible.maxY)
        let width = min(panelWidth, visible.width)
        let height = min(ceil(contentHeight), top - visible.minY)
        guard height > 0, width > 0 else { return false }
        let x = min(max(visible.minX, anchor.midX - width / 2), visible.maxX - width)
        panel.setFrame(NSRect(x: x, y: top - height, width: width, height: height), display: true)
        return true
    }

    func refresh() {
        guard !refreshing else { return }
        nextRefresh?.invalidate()
        refreshing = true
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try CodexUsage.read() }
            DispatchQueue.main.async { self.finishRefresh(result) }
        }
    }

    private func finishRefresh(_ result: Result<Usage, Error>) {
        refreshing = false
        let now = Date()
        switch result {
        case .success(let sample):
            usage = sample
            refreshedAt = now
            error = nil
            checkAdvance(at: now)
            if let short = sample.short {
                let current = ResetObservation(accountKey: sample.accountKey, window: short)
                if notifications, observation?.confirmsReset(to: current, at: now) == true {
                    let detail = sample.weekly?.remaining == 0
                        ? "5 小时额度已恢复。周额度仍已用完。"
                        : "当前 5 小时额度剩余 \(Int(short.remaining))%。"
                    postNotification(title: "ChatGPT 5 小时额度已重置", detail: detail)
                }
                observation = current
                UserDefaults.standard.set(try? JSONEncoder().encode(current), forKey: observationKey)
            } else {
                observation = nil
                UserDefaults.standard.removeObject(forKey: observationKey)
            }
        case .failure(let failure):
            error = (failure as? UsageError)?.localizedDescription ?? "无法启动 Codex，稍后会自动重试。"
        }

        updateStatusItem()
        let untilReset = usage?.short?.reset?.timeIntervalSince(now)
        var interval: TimeInterval = 60
        if error == nil, let untilReset, usage?.short?.usedPercent ?? 0 > 0 {
            if untilReset >= 0 { interval = min(interval, untilReset + 2) }
            else if untilReset >= -300 { interval = 15 }
            for minutes in presets where untilReset > Double(minutes * 60) {
                interval = min(interval, untilReset - Double(minutes * 60) + 0.5)
            }
        }
        nextRefresh = Timer(timeInterval: interval, repeats: false) { [weak self] _ in self?.refresh() }
        if let nextRefresh { RunLoop.main.add(nextRefresh, forMode: .common) }
    }

    private func updateStatusItem() {
        statusCountdownTimer?.invalidate()
        statusCountdownTimer = nil
        let window = usage?.short ?? usage?.weekly
        let period = usage?.short != nil ? "5h" : "周"
        let suffix = error == nil ? "" : " !"
        var countdown = ""
        if let reset = usage?.short?.reset {
            let now = Date()
            let minutes = minutesUntilReset(reset, now: now)
            if minutes > 0 {
                countdown = minutes >= 60 ? " \(minutes / 60)h\(minutes % 60)m" : " \(minutes)m"

                let nextChange = reset.addingTimeInterval(-Double(minutes - 1) * 60)
                let timer = Timer(fire: nextChange, interval: 0, repeats: false) { [weak self] _ in
                    self?.updateStatusItem()
                }
                statusCountdownTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        statusItem.button?.title = window.map { "\(period) \(Int($0.remaining))%\(countdown)\(suffix)" } ?? (error == nil ? "…" : "!")
        statusItem.button?.toolTip = error ?? "查看 ChatGPT 剩余额度"
    }

    func setNotifications(_ enabled: Bool) {
        guard enabled else {
            notifications = false
            notificationStatus = nil
            UserDefaults.standard.set(false, forKey: notificationsKey)
            return
        }

        authorizeNotifications {
            self.notifications = true
            UserDefaults.standard.set(true, forKey: notificationsKey)
        }
    }

    func testNotification() {
        authorizeNotifications {
            self.postNotification(title: "ChatGPT 额度 · 测试通知", detail: "系统通知已设置，可以接收额度重置提醒。")
        }
    }

    func setTiboNotifications(_ enabled: Bool) {
        if enabled {
            authorizeNotifications {
                self.tiboEnabled = true
                UserDefaults.standard.set(true, forKey: tiboEnabledKey)
                self.refreshTibo()
            }
        } else {
            tiboEnabled = false
            tiboTimer?.invalidate()
            tiboTask?.cancel()
            tiboTask = nil
            tiboLastReset = nil
            tiboUpcoming = nil
            tiboUnavailable = false
            UserDefaults.standard.set(false, forKey: tiboEnabledKey)
            UserDefaults.standard.removeObject(forKey: tiboSeenKey)
        }
    }

    private func refreshTibo() {
        guard tiboEnabled, tiboTask == nil else { return }
        tiboTimer?.invalidate()
        let wait = nextTiboCheck.timeIntervalSinceNow
        if wait > 0 {
            let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in self?.refreshTibo() }
            tiboTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            return
        }

        nextTiboCheck = .now.addingTimeInterval(TiboFeed.interval)
        tiboTask = Task { @MainActor [self] in
            defer {
                if !Task.isCancelled {
                    tiboTask = nil
                    refreshTibo()
                }
            }
            do {
                let reported = try await TiboFeed.read()
                guard !Task.isCancelled, tiboEnabled else { return }
                tiboUnavailable = false
                tiboUpcoming = reported.upcoming
                if let upcoming = reported.upcoming {
                    notifyTiboAnnouncement(upcoming)
                }
                let previous = tiboLastReset
                guard let latest = TiboFeed.nextReset(reported.lastReset, after: previous) else { return }
                if previous == nil {
                    rememberTiboReset(latest)
                } else {
                    postNotification(
                        title: "Tibo 全局重置已确认",
                        detail: "Codex 全局额度已重置，可打开 Codex 查看。\n\(TiboFeed.credit)",
                        source: TiboFeed.source
                    ) { [weak self] delivered in
                        guard delivered, let self, self.tiboEnabled, self.tiboLastReset == previous else { return }
                        self.rememberTiboReset(latest)
                    }
                }
            } catch {
                guard !Task.isCancelled, tiboEnabled else { return }
                tiboUnavailable = true
                if let upcoming = tiboUpcoming, upcoming.expiresAt <= .now {
                    tiboUpcoming = nil
                }
                if case TiboFeed.FeedError.rateLimited(let retryAt) = error {
                    nextTiboCheck = max(nextTiboCheck, retryAt)
                }
            }
        }
    }

    private func notifyTiboAnnouncement(_ upcoming: TiboFeed.UpcomingReset) {
        let settings = UserDefaults.standard
        guard !(settings.stringArray(forKey: tiboAnnouncementsKey) ?? []).contains(upcoming.id),
              pendingTiboAnnouncements.insert(upcoming.id).inserted else { return }
        postNotification(
            title: "Tibo 预计全局重置",
            detail: "预计 \(upcoming.displayDate) 重置。\n\(TiboFeed.credit)",
            source: TiboFeed.source
        ) { [weak self] delivered in
            self?.pendingTiboAnnouncements.remove(upcoming.id)
            guard delivered else { return }
            var ids = settings.stringArray(forKey: tiboAnnouncementsKey) ?? []
            ids.append(upcoming.id)
            settings.set(Array(ids.suffix(32)), forKey: tiboAnnouncementsKey)
        }
    }

    private func rememberTiboReset(_ date: Date) {
        tiboLastReset = date
        UserDefaults.standard.set(date, forKey: tiboSeenKey)
    }

    func togglePreset(_ minutes: Int) {
        if presets.contains(minutes) {
            presets.remove(minutes)
            savePresets()
        } else if presets.isEmpty {
            authorizeNotifications {
                self.presets.insert(minutes)
                self.savePresets()
            }
        } else {
            presets.insert(minutes)
            savePresets()
        }
    }

    private func savePresets() {
        UserDefaults.standard.set(presets.sorted(), forKey: presetsKey)
        UserDefaults.standard.set(!presets.isEmpty, forKey: advanceKey)
        refresh()
    }

    private func checkAdvance(at now: Date) {
        guard !presets.isEmpty, let usage, let short = usage.short, short.usedPercent > 0,
              let reset = short.reset, reset > now else { return }
        let cycle = "\(usage.accountKey ?? "default")/\(Int(reset.timeIntervalSince1970))"
        let record = UserDefaults.standard.dictionary(forKey: deliveredKey)
        let sent = record?["cycle"] as? String == cycle ? Set(record?["minutes"] as? [Int] ?? []) : []
        let seconds = reset.timeIntervalSince(now)
        let due = presets.filter { seconds <= Double($0 * 60) }.subtracting(sent)
        guard !due.isEmpty else { return }
        let minutesLeft = max(1, Int(ceil(seconds / 60)))
        let weeklyMessage = usage.weekly?.remaining == 0 ? "周额度仍已用完。" : ""
        postNotification(title: "ChatGPT 额度约 \(minutesLeft) 分钟后重置",
                         detail: "5 小时额度预计 \(reset.formatted(date: .omitted, time: .shortened)) 重置。\(weeklyMessage)")
        UserDefaults.standard.set(["cycle": cycle, "minutes": sent.union(due).sorted()], forKey: deliveredKey)
    }

    private func authorizeNotifications(then action: @escaping () -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            DispatchQueue.main.async {
                if granted {
                    self.notificationStatus = nil
                    action()
                } else {
                    self.notificationStatus = error == nil
                        ? "请在系统设置 → 通知 → ChatGPT 额度中允许通知。"
                        : "暂时无法申请通知权限。"
                }
            }
        }
    }

    private func postNotification(title: String, detail: String, source: URL? = nil,
                                  completion: ((Bool) -> Void)? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = detail
        content.sound = .default
        if let source { content.userInfo = ["source": source.absoluteString] }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            DispatchQueue.main.async {
                if error != nil {
                    self.notificationStatus = "发送通知失败，请检查系统通知设置。"
                }
                completion?(error == nil)
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler complete: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           response.notification.request.content.userInfo["source"] as? String == TiboFeed.source.absoluteString {
            DispatchQueue.main.async { NSWorkspace.shared.open(TiboFeed.source) }
        }
        complete()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler complete: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        complete([.banner, .list, .sound])
    }
}

struct Dashboard: View {
    @ObservedObject var meter: Meter
    let reportHeight: (CGFloat) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var showReminders = CommandLine.arguments.contains("--show-reminders")

    private static let resetFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = "M/d HH:mm"
        return format
    }()

    private var dark: Bool { colorScheme == .dark }
    private var canvas: Color { dark ? Color(white: 0.14) : Color(red: 0.98, green: 0.985, blue: 0.995) }
    private var quotaSurface: Color { Color(white: dark ? 0.16 : 1) }
    private var reminderSurface: Color {
        dark ? Color(red: 0.17, green: 0.19, blue: 0.22) : Color(red: 0.95, green: 0.966, blue: 0.988)
    }
    private var track: Color { dark ? Color(white: 0.27) : Color(red: 0.89, green: 0.92, blue: 0.96) }
    private var accent: Color {
        dark ? Color(red: 0.47, green: 0.68, blue: 1) : Color(red: 0.09, green: 0.31, blue: 0.70)
    }
    private var selection: Color {
        dark ? Color(red: 0.16, green: 0.23, blue: 0.36) : Color(red: 0.90, green: 0.94, blue: 1)
    }
    private var border: Color { .primary.opacity(dark ? 0.16 : 0.11) }
    private var muted: Color { Color(white: dark ? 0.72 : 0.33) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                separator
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(alignment: .top, spacing: 12) {
                        quotaColumn("5 小时额度", meter.usage?.short, now: context.date, barColor: accent)
                        Rectangle().fill(border).frame(width: 1)
                            .accessibilityHidden(true)
                        quotaColumn("周额度", meter.usage?.weekly, now: context.date,
                                    barColor: Color(red: 0.48, green: 0.55, blue: 0.66))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 17)
                    .background(quotaSurface)
                }
                if let error = meter.error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .background(quotaSurface)
                }
                separator
                reminderSection
                separator
                footer
            }
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: PanelContentHeight.self, value: geometry.size.height)
                }
            }
        }
        .background(canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(border).allowsHitTesting(false)
        }
        .tint(accent)
        .onPreferenceChange(PanelContentHeight.self, perform: reportHeight)
    }

    private var separator: some View {
        Rectangle().fill(border).frame(height: 1).accessibilityHidden(true)
    }

    private var header: some View {
        HStack {
            Text("ChatGPT 额度").font(.system(size: 20, weight: .semibold))
            Spacer()
            Button(action: meter.refresh) {
                Group {
                    if meter.refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 16, weight: .medium))
                    }
                }
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .disabled(meter.refreshing)
            .help("立即刷新")
            .accessibilityLabel("立即刷新")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 9)
    }

    private var reminderSummary: String {
        if !meter.presets.isEmpty {
            let times = meter.presets.sorted().map { String($0) }.joined(separator: "、")
            return "提前 \(times) 分钟"
        }
        if meter.notifications && meter.tiboEnabled { return "个人恢复、Tibo 重置" }
        if meter.notifications { return "额度恢复时" }
        if meter.tiboEnabled { return "Tibo 全局重置" }
        return "未开启"
    }

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                showReminders.toggle()
            } label: {
                HStack(spacing: 9) {
                    Text("提醒设置").font(.system(size: 16, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(reminderSummary).font(.system(size: 15)).foregroundStyle(muted)
                    Image(systemName: showReminders ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 45)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("提醒设置")
            .accessibilityValue(showReminders ? "已展开，\(reminderSummary)" : "已折叠，\(reminderSummary)")

            if showReminders { reminderControls }
            if let status = meter.notificationStatus {
                Text(status)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
        }
        .background(reminderSurface)
    }

    private var reminderControls: some View {
        VStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 10) {
                Text("个人额度").font(.system(size: 16, weight: .semibold))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 11) {
                        advanceLabel
                        reminderChoices
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        advanceLabel
                        reminderChoices
                    }
                }
                separator
                HStack(spacing: 10) {
                    Text("重置后通知").accessibilityHidden(true)
                    Spacer()
                    reminderSwitch("个人额度重置后通知",
                                   isOn: Binding(get: { meter.notifications }, set: meter.setNotifications))
                }
                .frame(minHeight: 26)
            }
            .padding(12)
            .background(quotaSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { reminderGroupOutline }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Tibo 全局重置").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)
                        Link(TiboFeed.credit, destination: TiboFeed.source).font(.system(size: 13))
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    reminderSwitch("Tibo 全局重置提醒",
                                   isOn: Binding(get: { meter.tiboEnabled }, set: meter.setTiboNotifications))
                }
                if meter.tiboEnabled {
                    separator
                    if let last = meter.tiboLastReset {
                        Text("最近确认 \(last.formatted(.dateTime.month().day().hour().minute()))")
                            .font(.system(size: 16))
                    }
                    if let upcoming = meter.tiboUpcoming, upcoming.expiresAt > .now {
                        Text("下次重置 \(upcoming.displayDate)")
                            .font(.system(size: 16))
                    }
                    if meter.tiboUnavailable {
                        Text("暂时无法检查，稍后重试。").font(.system(size: 14))
                    } else if meter.tiboLastReset == nil {
                        Text("正在检查重置记录…").font(.system(size: 14))
                    }
                }
            }
            .foregroundStyle(muted)
            .padding(12)
            .background(quotaSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { reminderGroupOutline }
        }
        .font(.system(size: 16))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var advanceLabel: some View {
        Text("提前通知").foregroundStyle(muted).fixedSize()
    }

    private var reminderChoices: some View {
        HStack(spacing: 3) {
            ForEach(reminderOptions, id: \.self) { minutes in
                reminderButton(minutes)
            }
        }
        .padding(3)
        .background(reminderSurface, in: RoundedRectangle(cornerRadius: 8))
    }

    private var reminderGroupOutline: some View {
        RoundedRectangle(cornerRadius: 10).strokeBorder(border).allowsHitTesting(false)
    }

    private func reminderSwitch(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(accent)
    }

    private func reminderButton(_ minutes: Int) -> some View {
        let selected = meter.presets.contains(minutes)
        return Button {
            meter.togglePreset(minutes)
        } label: {
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                        .accessibilityHidden(true)
                }
                Text("\(minutes) 分钟").font(.system(size: 15, weight: selected ? .semibold : .medium))
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 31)
            .foregroundStyle(selected ? accent : .primary)
            .background(selected ? selection : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("提前 \(minutes) 分钟")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if let refreshed = meter.refreshedAt {
                Text("更新于 \(refreshed.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 16))
                    .foregroundStyle(muted)
            }
            Spacer(minLength: 4)
            Button("测试通知", action: meter.testNotification)
            Button("退出") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 15))
        .padding(.horizontal, 16)
        .frame(minHeight: 45)
    }

    private func quotaColumn(_ title: String, _ window: UsageWindow?, now: Date, barColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 16, weight: .semibold))
            if let window {
                let low = window.remaining <= 15
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(Int(window.remaining))").font(.system(size: 35, weight: .semibold).monospacedDigit())
                    Text("%").font(.system(size: 21, weight: .semibold))
                }
                .foregroundStyle(low ? .orange : .primary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("剩余 \(Int(window.remaining))%")
                GeometryReader { geometry in
                    Capsule().fill(track)
                        .overlay(alignment: .leading) {
                            Capsule().fill(low ? .orange : barColor)
                                .frame(width: geometry.size.width * window.remaining / 100)
                        }
                }
                .frame(height: 5)
                .accessibilityHidden(true)
                if let reset = window.reset {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(countdown(reset, now: now, unused: window.usedPercent == 0))
                            .fontWeight(.semibold)
                        Text("\(Self.resetFormat.string(from: reset)) 重置")
                            .foregroundStyle(muted)
                    }
                    .font(.system(size: 16))
                    .monospacedDigit()
                }
            } else {
                Text(meter.usage == nil ? "—" : "未报告")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func countdown(_ reset: Date, now: Date, unused: Bool) -> String {
        let minutes = minutesUntilReset(reset, now: now)
        guard minutes > 0 else { return unused ? "额度已满" : "正等待重置确认" }
        if minutes >= 1440 {
            let days = minutes / 1440
            let hours = (minutes % 1440) / 60
            return hours == 0 ? "还有 \(days) 天" : "还有 \(days) 天 \(hours) 小时"
        }
        if minutes >= 60 {
            return "还有 \(minutes / 60) 小时 \(minutes % 60) 分"
        }
        return "还有 \(minutes) 分钟"
    }
}

signal(SIGPIPE, SIG_IGN)
if CommandLine.arguments.contains("--check-tibo") {
    Task {
        do {
            let latest = try await TiboFeed.read()
            print("Last confirmed global reset: \(latest.lastReset.ISO8601Format())")
            if let upcoming = latest.upcoming {
                print("Next announced global reset: \(upcoming.displayDate)")
            }
            exit(0)
        } catch {
            print("Tibo feed check failed: \(error)")
            exit(1)
        }
    }
    dispatchMain()
}
if CommandLine.arguments.contains("--check") {
    do {
        let usage = try CodexUsage.read()
        print("5h: \(usage.short != nil ? "available" : "not reported")")
        print("weekly: \(usage.weekly != nil ? "available" : "not reported")")
        exit(0)
    } catch {
        print(error.localizedDescription)
        exit(1)
    }
}

let app = NSApplication.shared
let meter = Meter()
app.delegate = meter
app.setActivationPolicy(.accessory)
app.run()

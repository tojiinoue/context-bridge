import AppKit
import AVFoundation
import ScreenCaptureKit

@MainActor final class BridgeApp: NSObject, NSApplicationDelegate {
    let base = Bundle.main.bundleURL.deletingLastPathComponent()
    lazy var store = SessionStore(root: base.appendingPathComponent("Recordings", isDirectory: true))
    lazy var transcriber = Transcriber(executable: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/whisper-cli"), model: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/ggml-small.bin"))
    var sessions: [MeetingSession] = []
    var selectedID: String?
    var activeID: String?
    var capture: CaptureEngine?
    var selection = RangeSelection()
    var selectedTarget: CaptureTarget?
    var starting = false, stopping = false, exporting = false
    var terminationRequested = false
    var exportPhase = ""
    var startupFailure: String?
    var startedAt: TimeInterval = 0
    var activity: NSObjectProtocol?
    var autoStarted = false
    var useMicrophone = true
    var autoRecord = false
    let watcher = MeetingWatcher()
    var meetServer: MeetServer?
    var meetPresence = MeetPresence()
    var activeMeetID: String?
    var activeMeetCode: String?
    var meetStatus = "Meet拡張は未接続"
    var meetLastContact = Date.distantPast
    var preferences = AutomationPreferences()
    var videoRecording = false
    var visualStatus = "共有映像は未確認"
    var followShares = UserDefaults.standard.bool(forKey: "experimentalShareFollowing")
    var panel: NSPanel!
    var panelStack: NSStackView!
    var menuItem: NSStatusItem!
    var timer: Timer?
    var lastSave = 0
    var transient = "", transientUntil = Date.distantPast
    var micLevel: Float = 0, systemLevel: Float = 0
    var micTime = Date.distantPast, systemTime = Date.distantPast
    let status = NSTextField(labelWithString: "")
    let elapsed = NSTextField(labelWithString: "00:00")
    let subtitle = NSTextField(wrappingLabelWithString: "")
    let levels = NSTextField(labelWithString: "")
    let startLabel = NSTextField(labelWithString: "00:00")
    let endLabel = NSTextField(labelWithString: "現在")
    let duration = NSTextField(labelWithString: "")
    let notice = NSTextField(wrappingLabelWithString: "")
    let presets = NSSegmentedControl(labels: ["直近3分", "直近5分", "全体"], trackingMode: .selectOne, target: nil, action: nil)
    var send: NSButton!, record: NSButton!, preview: NSButton!
    var previewAlert: NSAlert?, previewBody: NSTextField?, earlier: NSButton?
    var selected: MeetingSession? { sessions.first { $0.id == selectedID } }
    var isLive: Bool { selectedID != nil && selectedID == activeID }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        sessions = (try? store.loadSessions()) ?? []; selectedID = sessions.first?.id
        useMicrophone = UserDefaults.standard.object(forKey: "useMicrophone") as? Bool ?? true
        autoRecord = preferences.isArmed || preferences.meetArmed
        let menu = NSMenu(), item = NSMenuItem(), appMenu = NSMenu()
        appMenu.addItem(withTitle: "小窓を開く", action: #selector(show), keyEquivalent: "0").target = self
        appMenu.addItem(withTitle: "設定…", action: #selector(configure), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "詳細…", action: #selector(details), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "Google Meet連携…", action: #selector(meetSetup), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "Context Bridgeを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = appMenu; menu.addItem(item); NSApp.mainMenu = menu
        buildPanel()
        transcriber.onResult = { [weak self] id, file, words, error in
            guard let self, let i = self.sessions.firstIndex(where: { $0.id == id }), let c = self.sessions[i].chunks.firstIndex(where: { $0.file == file }) else { return }
            self.sessions[i].chunks[c].recognized = error == nil
            self.sessions[i].chunks[c].recognitionError = error
            self.sessions[i].utterances += words
            if let error, !self.terminationRequested { self.sessions[i].warnings.append(error); self.flash("文字起こしに失敗。詳細から再試行できます。", seconds: 20) }
            if self.terminationRequested { self.sessions[i].chunks[c].recognitionError = nil }
            self.persist(i); self.update()
        }
        for session in sessions {
            for chunk in session.chunks where chunk.recognitionError == nil {
                transcriber.enqueue(session: session, chunk: chunk, directory: store.directory(session))
            }
        }
        watcher.onStart = { [weak self] name in
            guard let self, self.activeID == nil, !self.starting, self.preferences.isArmed else { return }
            Task { @MainActor in await self.begin(title: name + " 会議", automatic: true) }
        }
        watcher.onEnd = { [weak self] in
            guard let self, self.autoStarted, self.activeMeetID == nil, self.activeID != nil, !self.starting else { return }
            Task { @MainActor in await self.stopRecording() }
        }
        watcher.enable(preferences.isArmed)
        configureMeetBridge()
        if let selected { selection.preset(180, duration: selected.duration, live: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        update(); show()
    }
    func buildPanel() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 240), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        panel.title = "Context Bridge"; panel.isFloatingPanel = true; panel.level = .floating
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let root = NSView(); panel.contentView = root
        let stack = NSStackView(); panelStack = stack
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 10), stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12)])
        status.font = .systemFont(ofSize: 12, weight: .semibold); elapsed.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        add(row([status, spacer(), elapsed]), stack)
        levels.font = .systemFont(ofSize: 10); levels.textColor = .secondaryLabelColor; add(levels, stack)
        presets.target = self; presets.action = #selector(changePreset); presets.segmentDistribution = .fillEqually; presets.controlSize = .regular; add(presets, stack)
        startLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium); endLabel.font = startLabel.font
        startLabel.toolTip = "出力区間の開始"; endLabel.toolTip = "出力区間の終了"
        let range = row([startLabel, small("→"), endLabel, spacer(), button("変更", #selector(editRange), flat: true)])
        range.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8); range.wantsLayer = true; range.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor; range.layer?.cornerRadius = 6; add(range, stack)
        let marks = row([button("ここから", #selector(markStart)), button("ここまで", #selector(markEnd))]); marks.distribution = .fillEqually; add(marks, stack)
        send = button("出力してコピー", #selector(handoff)); send.bezelColor = .systemPurple; send.heightAnchor.constraint(equalToConstant: 30).isActive = true; add(send, stack)
        record = button("手動記録", #selector(recordClicked), flat: true)
        preview = button("区間を確認", #selector(previewRange), flat: true)
        add(row([button("過去の記録", #selector(history), flat: true), spacer(), preview, record]), stack)
        notice.font = .systemFont(ofSize: 10); notice.textColor = .secondaryLabelColor; notice.maximumNumberOfLines = 2; add(notice, stack)
        menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menuItem.button?.title = "◯ CB"; menuItem.button?.target = self; menuItem.button?.action = #selector(show)
        if let screen = NSScreen.main { panel.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - 324, y: screen.visibleFrame.maxY - 24)) }
    }
    func fitPanel() {
        guard panel.attachedSheet == nil else { return }
        panel.contentView?.layoutSubtreeIfNeeded()
        let contentHeight = ceil(panelStack.fittingSize.height) + 20
        var frame = panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 300, height: contentHeight))
        guard abs(frame.height - panel.frame.height) > 1 else { return }
        frame.origin = NSPoint(x: panel.frame.minX, y: panel.frame.maxY - frame.height)
        panel.setFrame(frame, display: true)
    }
    func small(_ text: String) -> NSTextField { let l = NSTextField(labelWithString: text); l.font = .systemFont(ofSize: 10); l.textColor = .secondaryLabelColor; return l }
    func button(_ title: String, _ action: Selector, flat: Bool = false) -> NSButton { let b = NSButton(title: title, target: self, action: action); b.bezelStyle = .rounded; b.isBordered = !flat; b.font = .systemFont(ofSize: flat ? 10 : 12); if flat { b.contentTintColor = .systemPurple }; return b }
    func spacer() -> NSView { let v = NSView(); v.setContentHuggingPriority(.init(1), for: .horizontal); return v }
    func row(_ views: [NSView]) -> NSStackView { let s = NSStackView(views: views); s.orientation = .horizontal; s.alignment = .centerY; s.spacing = 8; return s }
    func column(_ name: String, _ label: NSTextField) -> NSStackView { let s = NSStackView(views: [small(name), label]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 3; return s }
    func add(_ view: NSView, _ stack: NSStackView) { stack.addArrangedSubview(view); view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    @objc func show() { panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    func tick() {
        for event in meetPresence.expire(now: ProcessInfo.processInfo.systemUptime) { handleMeetEvent(event, observation: nil) }

        if let i = sessions.firstIndex(where: { $0.id == activeID }) {
            sessions[i].duration = ProcessInfo.processInfo.systemUptime - startedAt
            if isLive { selection.update(duration: sessions[i].duration) }
            if Int(sessions[i].duration) / 5 > lastSave { lastSave = Int(sessions[i].duration) / 5; persist(i) }
        }
        update()
    }
    func update() {
        guard panel != nil else { return }
        status.stringValue = starting ? "記録を開始中…" : stopping ? "記録を保存中…" : isLive ? (videoRecording ? "● 映像＋音声" : "● 音声のみ") : selected == nil ? (autoRecord ? "○ 会議を待機中" : "○ 待機中") : (selected?.chunks.contains(where: { $0.kind == "video" }) == true ? "● 保存した会議" : "● 保存済み（音声）")
        status.textColor = isLive ? .systemGreen : .labelColor
        elapsed.stringValue = timeText(selected?.duration ?? 0)
        subtitle.stringValue = isLive && autoStarted ? visualStatus : selected.map { $0.title + " · " + $0.target } ?? "初回設定後、Teams / Google Meetを自動で記録"
        let runningTime = activeID == nil ? 0 : ProcessInfo.processInfo.systemUptime - startedAt
        let mic = AudioHealth.label(enabled: useMicrophone, age: Date().timeIntervalSince(micTime), elapsed: runningTime, level: micLevel)
        let sys = AudioHealth.label(enabled: true, age: Date().timeIntervalSince(systemTime), elapsed: runningTime, level: systemLevel)
        levels.stringValue = activeID == nil ? "日本語文字起こし · 外部API不要" : "マイク \(mic)   PC音声 \(sys)"
        levels.isHidden = activeID == nil
        status.toolTip = subtitle.stringValue + (preferences.meetArmed ? "\n" + meetStatus : "")
        levels.textColor = activeID != nil && (mic == "未受信" || sys == "未受信") ? .systemOrange : .secondaryLabelColor
        startLabel.stringValue = timeText(selection.range.start); endLabel.stringValue = isLive && selection.followsNow ? "現在" : timeText(selection.range.end)
        duration.stringValue = timeText(selection.range.duration) + " の会議資料"
        presets.selectedSegment = selection.recent == 180 ? 0 : selection.recent == 300 ? 1 : selection.recent == 0 ? 2 : -1
        preview.isEnabled = selected != nil && selection.range.isValid && !starting && !stopping
        send.title = exporting ? exportPhase : "出力してコピー"
        send.toolTip = selected == nil ? "会議の記録後に区間を出力できます。設定はアプリメニューから開けます。" : duration.stringValue + "を保存し、その区間の文字起こしをコピーします。"
        send.isEnabled = !starting && !stopping && !exporting && (selected != nil && selection.range.isValid)
        record.title = activeID == nil ? "手動記録" : "停止"; record.isEnabled = !starting && !stopping
        notice.stringValue = terminationRequested ? "保存・出力の完了を待って終了します。" : Date() < transientUntil ? transient : transcriber.pending > 0 ? "文字起こし処理中：\(transcriber.pending)区間" : autoRecord && !CGPreflightScreenCaptureAccess() ? "画面収録の許可が必要です。メニューの「設定…」から。" : ""
        notice.toolTip = notice.stringValue
        notice.isHidden = notice.stringValue.isEmpty
        fitPanel()
        menuItem.button?.title = activeID == nil ? "◯ CB" : "🔴 CB"
    }
    func flash(_ text: String, seconds: Double = 8) { transient = text; transientUntil = Date().addingTimeInterval(seconds); update() }
    func persist(_ i: Int) {
        do { try store.save(sessions[i]) } catch { flash("履歴を保存できません: \(error.localizedDescription)", seconds: 30) }
    }
    @objc func configure() {
        show()
        guard panel.attachedSheet == nil else { return }
        guard Lifecycle.canConfigure(starting: starting, stopping: stopping, active: activeID != nil) else { flash("設定変更は記録を停止してから行えます。"); return }
        let alert = NSAlert(); alert.messageText = "初回設定・自動記録"
        alert.informativeText = "Teamsは会議ウィンドウ全体（参加者・チャットを含む）を記録します。窓が複数ある場合は対象を選びます。Meetは拡張との初回連携が必要で、音声にはChromeの別タブも含まれます。実会議での動作は未検証です。"
        let automatic = NSButton(checkboxWithTitle: "Teamsのウィンドウ全体を自動記録", target: nil, action: nil); automatic.state = preferences.enabled ? .on : .off
        let meet = NSButton(checkboxWithTitle: "Google Meetを自動記録（Chrome全体の音声）", target: nil, action: nil); meet.state = preferences.meetEnabled ? .on : .off
        let microphone = NSButton(checkboxWithTitle: "自分のマイクも記録する", target: nil, action: nil); microphone.state = useMicrophone ? .on : .off
        let sharing = NSButton(checkboxWithTitle: "Meetの共有映像も記録する（試験機能）", target: nil, action: nil); sharing.state = followShares ? .on : .off
        let content = NSStackView(views: [automatic, meet, microphone, sharing, small("連携コードはアプリメニューの「Google Meet連携…」からコピー。"), small("Meet共有はページ内の共有映像のみ。取得不能時は音声を継続。")])
        content.orientation = .vertical; content.alignment = .leading; content.spacing = 10; content.frame = NSRect(x: 0, y: 0, width: 380, height: 185)
        alert.accessoryView = content; alert.addButton(withTitle: "保存して待機"); alert.addButton(withTitle: "キャンセル")
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            guard Lifecycle.canConfigure(starting: self.starting, stopping: self.stopping, active: self.activeID != nil) else { self.flash("記録が始まったため、設定変更は保留しました。"); return }
            self.useMicrophone = microphone.state == .on; self.followShares = sharing.state == .on
            self.preferences.setupComplete = true; self.preferences.enabled = automatic.state == .on; self.preferences.meetEnabled = meet.state == .on; self.preferences.save()
            UserDefaults.standard.set(self.useMicrophone, forKey: "useMicrophone")
            UserDefaults.standard.set(self.followShares, forKey: "experimentalShareFollowing")
            self.autoRecord = self.preferences.isArmed || self.preferences.meetArmed
            Task { @MainActor in
                // Prompts are limited to this explicit setup action, never an automatic meeting start.
                if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
                if self.useMicrophone { _ = await AVCaptureDevice.requestAccess(for: .audio) }
                self.watcher.enable(self.preferences.isArmed)
                self.configureMeetBridge()
                self.flash("設定を保存しました。許可を変更したらアプリを開き直してください。", seconds: 20)
            }
        }
    }
    func automaticMeetingPresent(_ meetID: String?, code: String? = nil) -> Bool {
        guard let meetID else { return watcher.inMeeting }
        if let code { return meetPresence.joinedSession(for: code, preferring: meetID) != nil }
        return meetPresence.isJoined(meetID)
    }
    func suppressCurrentMeeting() {
        if let activeMeetID { meetPresence.suppress(activeMeetID) } else { watcher.suppressUntilCallEnds() }
    }
    func configureMeetBridge() {
        guard preferences.meetArmed else { meetServer?.stop(); meetServer = nil; meetStatus = "Meet連携はオフ"; return }
        guard meetServer == nil else { return }
        let server = MeetServer(token: MeetServer.pairingToken())
        server.onEvent = { [weak self] event in await MainActor.run { self?.receiveMeet(event) ?? false } }
        server.onStatus = { [weak self] status, _ in Task { @MainActor in self?.meetStatus = status; self?.update() } }
        meetServer = server; server.start()
    }
    func receiveMeet(_ observation: MeetEvent) -> Bool {
        guard preferences.meetArmed, !terminationRequested, meetPresence.canAccept(observation) else { return false }
        meetLastContact = Date(); meetStatus = "Meet拡張と接続中"
        for case let .end(id) in meetPresence.receive(observation, now: ProcessInfo.processInfo.systemUptime) {
            handleMeetEvent(.end(id), observation: observation)
        }
        // A start edge can arrive while the previous recording is still stopping.
        // Retry eligibility on each heartbeat; explicit stops remain suppressed.
        handleMeetEvent(.start(observation.session), observation: observation)
        guard activeMeetID == observation.session, let id = activeID, !stopping, followShares, observation.joined else { return false }
        let data = observation.image.flatMap { Data(base64Encoded: $0) }
        capture?.updateMeetFrame(data, observedAt: ProcessInfo.processInfo.systemUptime)
        let kind = data == nil ? ShareKind.unknown : ShareKind(rawValue: observation.sharing) ?? .unknown
        let message = data == nil ? "Meetの共有映像を確認できません · 音声は記録中" : kind == .local ? "Meet内の自分の共有プレビュー" : "Meetの相手の共有画面"
        setVisualStatus(.init(kind: kind, selection: nil, message: message), sessionID: id)
        return true
    }
    func handleMeetEvent(_ event: MeetPresence.Event, observation: MeetEvent?) {
        switch event {
        case .start(let id):
            guard let observation, observation.session == id, observation.joined, meetPresence.canAutomaticallyStart(id), activeID == nil, !starting, !stopping, preferences.meetArmed else { return }
            Task { @MainActor in await begin(title: "Google Meet", automatic: true, meet: observation) }
        case .end(let id):
            guard activeMeetID == id, activeID != nil else { return }
            if let code = activeMeetCode, let replacement = meetPresence.joinedSession(for: code, preferring: nil) {
                activeMeetID = replacement; return
            }
            guard !starting else { return }
            Task { @MainActor in await stopRecording() }
        }
    }
    @objc func meetSetup() {
        show()
        // Keep this separate from the settings sheet to avoid two overlapping sheets.
        if panel.attachedSheet != nil { flash("先に設定を保存して、アプリメニューのGoogle Meet連携を開いてください。", seconds: 20); return }
        let alert = NSAlert(); alert.messageText = "Google Meetの初回連携"
        alert.informativeText = "1. メニューの「設定…」でGoogle Meetの自動記録をオンにして保存。\n2. Chromeの拡張機能ページでデベロッパーモードをオンにし、同梱のMeetExtensionフォルダを読み込みます。\n3. 連携コードをコピーし、拡張の小窓へ貼り付けます。\n\n以降はMeet参加・退出を自動で検知します。拡張導入後、開いていたMeetは再読み込みしてください。"
        alert.addButton(withTitle: "連携コードをコピー"); alert.addButton(withTitle: "拡張フォルダを開く"); alert.addButton(withTitle: "閉じる")
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                guard self.preferences.meetArmed else { self.flash("先にメニューの「設定…」でMeet自動記録を有効にして保存してください。", seconds: 20); return }
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString("cb1:" + MeetServer.pairingToken(), forType: .string)
                self.flash("Meet拡張の小窓にコードを貼り付けてください。", seconds: 20)
            } else if response == .alertSecondButtonReturn {
                NSWorkspace.shared.open(self.base.appendingPathComponent("MeetExtension", isDirectory: true))
            }
        }
    }
    func chooseTeamsWindow() async throws -> CaptureTarget {
        let choices = try await CaptureEngine.teamsWindowTargets()
        if let id = choices.automaticID, let target = choices.targets.first(where: { $0.windowID == id }) { return target }
        guard panel.attachedSheet == nil else { throw bridgeError("Teamsの窓を選ぶため、開いている設定を閉じて手動記録を選んでください。") }
        show()
        let alert = NSAlert(); alert.messageText = "記録するTeamsの窓"
        alert.informativeText = "会議のウィンドウを選んでください。共有部分だけでなく、窓に表示される参加者・チャットも保存します。"
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 26))
        popup.addItems(withTitles: choices.targets.enumerated().map { "\($0.offset + 1). \($0.element.title)" })
        alert.accessoryView = popup; alert.addButton(withTitle: "この窓を記録"); alert.addButton(withTitle: "キャンセル")
        let response: NSApplication.ModalResponse = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: panel) { continuation.resume(returning: $0) }
        }
        guard response == .alertFirstButtonReturn else { throw bridgeError("Teamsのウィンドウ記録をキャンセルしました。") }
        let chosen = choices.targets[popup.indexOfSelectedItem]
        let fresh = try await CaptureEngine.teamsWindowTargets()
        guard let target = fresh.targets.first(where: { $0.windowID == chosen.windowID && $0.processID == chosen.processID }) else { throw bridgeError("選んだTeamsの窓が閉じられました。手動記録から選び直してください。") }
        return target
    }
    func receiveVideoState(_ recording: Bool, sessionID: String, fullWindow: Bool) {
        guard activeID == sessionID, !stopping else { return }
        videoRecording = recording
        if fullWindow {
            setVisualStatus(.unknown(recording ? "ウィンドウ全体を記録中" : "映像を受信できません · 音声のみ記録中"), sessionID: sessionID)
        } else { update() }
    }
    func chooseManualTarget() {
        Task { @MainActor in
            do {
                guard CGPreflightScreenCaptureAccess() else { configure(); return }
                let targets = try await CaptureEngine.targets()
                guard !targets.isEmpty, activeID == nil, !starting, !stopping else { return }
                let alert = NSAlert(); alert.messageText = "手動で記録する対象"
                alert.informativeText = "画面全体ではPC音声全体、ウィンドウではそのアプリ全体の音声を記録します。共有部分だけには切り抜きません。終了時は小窓の停止を押してください。"
                let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26)); popup.addItems(withTitles: targets.map { $0.title })
                alert.accessoryView = popup; alert.addButton(withTitle: "記録開始"); alert.addButton(withTitle: "キャンセル")
                alert.beginSheetModal(for: panel) { [weak self] response in
                    guard let self, response == .alertFirstButtonReturn else { return }
                    self.selectedTarget = targets[popup.indexOfSelectedItem]
                    Task { @MainActor in await self.begin(title: "手動記録", automatic: false) }
                }
            } catch { message("記録を準備できません", error.localizedDescription) }
        }
    }
    func setVisualStatus(_ observation: ShareObservation, sessionID: String) {
        guard activeID == sessionID, let i = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        visualStatus = observation.message
        if sessions[i].visualEvents?.last?.message != observation.message {
            if sessions[i].visualEvents == nil { sessions[i].visualEvents = [] }
            sessions[i].visualEvents?.append(.init(time: max(0, ProcessInfo.processInfo.systemUptime - startedAt), kind: observation.kind.rawValue, message: observation.message))
            persist(i)
        }
        update()
    }
    @objc func recordClicked() {
        if activeID != nil { suppressCurrentMeeting(); Task { @MainActor in await stopRecording() } }
        else { chooseManualTarget() }
    }
    func begin(title: String, automatic: Bool, meet: MeetEvent? = nil) async {
        guard !starting, !stopping, !terminationRequested, activeID == nil else { return }
        guard !automatic || (meet == nil ? preferences.isArmed : preferences.meetArmed) else { return }
        // Recheck after the scheduling hop: a stop, exit or failed start may have
        // suppressed this meeting while the task was waiting on the main actor.
        if automatic, let meet, !meetPresence.canAutomaticallyStart(meet.session) { return }
        starting = true; startupFailure = nil; update(); defer { starting = false; update() }
        do {
            guard transcriber.isReady else { throw bridgeError("同梱の音声認識エンジンまたはモデルが見つかりません。配布用ZIPを展開し直してください。") }
            if useMicrophone {
                let allowed = automatic ? AVCaptureDevice.authorizationStatus(for: .audio) == .authorized : await AVCaptureDevice.requestAccess(for: .audio)
                guard allowed else { throw bridgeError("マイクの利用が許可されていません。設定で許可するか、マイク記録をオフにしてください。") }
            }
            guard CGPreflightScreenCaptureAccess() else { throw bridgeError("画面収録が許可されていません。メニューの「設定…」から許可してください。") }
            let actual: CaptureTarget
            if automatic {
                if meet == nil { actual = try await chooseTeamsWindow() }
                else { actual = try await CaptureEngine.chromeAudioTarget() }
                guard automaticMeetingPresent(meet?.session, code: meet?.meetingCode) else { return }
            } else {
                guard let target = selectedTarget else { return }
                let targets = try await CaptureEngine.targets()
                guard let found = targets.first(where: { target.displayID != nil ? $0.displayID == target.displayID : $0.windowID != nil && $0.windowID == target.windowID && $0.processID == target.processID }) else { throw bridgeError("選んだ録画対象が見つかりません。手動記録から選び直してください。") }
                actual = found
            }
            let formatter = DateFormatter(); formatter.dateFormat = "MM/dd HH:mm"
            var session = try store.create(title: "\(title) \(formatter.string(from: Date()))", target: actual.title)
            session.expectedSources = (actual.audioOnly ? [] : ["video"]) + ["system"] + (useMicrophone ? ["mic"] : [])
            let initialVideoStatus = actual.audioOnly ? (followShares ? "Meet共有映像を確認中" : "Meet共有映像はオフ · 音声のみ記録") : "ウィンドウ映像の受信を待っています"
            session.visualEvents = [.init(time: 0, kind: "unknown", message: initialVideoStatus)]
            visualStatus = initialVideoStatus; videoRecording = false
            sessions.insert(session, at: 0); selectedID = session.id; activeID = session.id
            startedAt = ProcessInfo.processInfo.systemUptime; lastSave = 0; micTime = .distantPast; systemTime = .distantPast
            selection.preset(180, duration: 0, live: true); autoStarted = automatic; activeMeetID = meet.flatMap { meetPresence.joinedSession(for: $0.meetingCode, preferring: $0.session) }; activeMeetCode = meet?.meetingCode
            let engine = CaptureEngine(); capture = engine
            engine.onChunk = { [weak self] chunk in
                guard let self, let i = self.sessions.firstIndex(where: { $0.id == session.id }) else { return }
                self.sessions[i].chunks.append(chunk); self.persist(i)
                self.transcriber.enqueue(session: self.sessions[i], chunk: chunk, directory: self.store.directory(session))
                self.update()
            }
            engine.onLevel = { [weak self] source, level in
                if source == "mic" { self?.micLevel = level; self?.micTime = Date() } else { self?.systemLevel = level; self?.systemTime = Date() }
            }
            engine.onFailure = { [weak self] error in
                guard let self else { return }
                if let i = self.sessions.firstIndex(where: { $0.id == session.id }) { self.sessions[i].warnings.append(error); self.persist(i) }
                self.flash(error, seconds: 60); self.suppressCurrentMeeting()
                if self.starting { self.startupFailure = error; return }
                Task { @MainActor in await self.stopRecording(failure: error) }
            }
            engine.onVideoState = { [weak self] recording in
                self?.receiveVideoState(recording, sessionID: session.id, fullWindow: !actual.audioOnly)
            }
            engine.onVisualFailure = { [weak self] text in
                self?.setVisualStatus(.unknown(text), sessionID: session.id)
            }
            try await engine.start(target: actual, directory: store.directory(session), useMicrophone: useMicrophone, timelineOrigin: startedAt)
            if let startupFailure { throw bridgeError(startupFailure) }
            guard activeID == session.id, !stopping else { return }
            if automatic && !automaticMeetingPresent(meet?.session, code: meet?.meetingCode) { await stopRecording(); return }
            if let meet { activeMeetID = meetPresence.joinedSession(for: meet.meetingCode, preferring: activeMeetID) }
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "会議を記録中")
            flash("記録を開始しました。音声の反応を確認してください。")
        } catch {
            await capture?.stop()
            if let id = activeID, let i = sessions.firstIndex(where: { $0.id == id }) { sessions[i].state = "failed"; sessions[i].warnings.append(error.localizedDescription); persist(i) }
            if let meet { meetPresence.suppress(meet.session) } else { watcher.suppressUntilCallEnds() }
            activeID = nil; capture = nil; activeMeetID = nil; activeMeetCode = nil
            if automatic { flash("自動記録を開始できません: " + error.localizedDescription, seconds: 60) }
            else { message("記録を開始できません", error.localizedDescription) }
        }
    }
    func stopRecording(failure: String? = nil) async {
        guard !stopping, let id = activeID else { return }
        stopping = true; update()
        await capture?.stop(); capture = nil
        if let i = sessions.firstIndex(where: { $0.id == id }) {
            sessions[i].duration = ProcessInfo.processInfo.systemUptime - startedAt; sessions[i].state = "stopped"
            if let failure, !sessions[i].warnings.contains(failure) { sessions[i].warnings.append(failure) }
            persist(i)
        }
        if isLive { selection.update(duration: selected?.duration ?? 0); selection.freeze() }
        activeID = nil; stopping = false; autoStarted = false; activeMeetID = nil; activeMeetCode = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        let saved = sessions.first(where: { $0.id == id })
        let hasVideo = saved?.chunks.contains(where: { $0.kind == "video" }) == true
        let hasAudio = saved?.chunks.contains(where: { $0.kind == "mic" || $0.kind == "system" }) == true
        let missingVideo = saved?.expectedSources.contains("video") == true && !hasVideo
        let outcome: String
        if !hasVideo && !hasAudio { outcome = "保存できた記録データはありません。" }
        else if missingVideo { outcome = "映像は保存されませんでした。音声の記録を保存しました。" }
        else { outcome = "会議を保存しました。文字起こしは引き続き処理します。" }
        flash(failure.map { $0 + "\n" + outcome } ?? outcome, seconds: failure != nil ? 60 : missingVideo ? 30 : 8)

    }
    @objc func changePreset() { selection.preset([180.0, 300, 0][presets.selectedSegment], duration: selected?.duration ?? 0, live: isLive); update() }
    @objc func markStart() { guard isLive, let selected else { editRange(); return }; selection.range = TimeRange(start: selected.duration, end: selected.duration); selection.recent = nil; selection.followsNow = true; update() }
    @objc func markEnd() { guard let selected else { return }; selection.range.end = selected.duration; selection.freeze(); update() }
    @objc func editRange() {
        guard let session = selected else { return }
        let alert = NSAlert(); alert.messageText = "出力する区間"; alert.informativeText = "00:00〜\(timeText(session.duration)) の間で、分:秒を指定します。"
        let a = NSTextField(string: timeText(selection.range.start)), b = NSTextField(string: timeText(selection.range.end))
        a.setAccessibilityLabel("開始時刻"); b.setAccessibilityLabel("終了時刻")
        let content = NSStackView(views: [small("開始"), a, small("終了"), b]); content.orientation = .vertical; content.alignment = .leading; content.frame = NSRect(x: 0, y: 0, width: 240, height: 115)
        a.widthAnchor.constraint(equalToConstant: 240).isActive = true; b.widthAnchor.constraint(equalToConstant: 240).isActive = true
        alert.accessoryView = content; alert.addButton(withTitle: "この区間にする"); alert.addButton(withTitle: "キャンセル")
        alert.beginSheetModal(for: panel) { [weak self] result in
            guard let self, result == .alertFirstButtonReturn else { return }
            func parse(_ raw: String) -> Double? { let parts = raw.split(separator: ":"); guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]), m >= 0, s >= 0, s < 60 else { return nil }; return m * 60 + s }
            guard let start = parse(a.stringValue), let end = parse(b.stringValue), TimeRange(start: start, end: end).isValid, end <= (self.selected?.duration ?? 0) else { self.message("区間を確認してください", "開始より後の終了時刻を、会議の範囲内で入力してください。"); return }
            self.selection.range = TimeRange(start: start, end: end); self.selection.freeze(); self.update()
        }
    }
    @objc func previewRange() {
        guard selected != nil, selection.range.isValid else { return }; selection.freeze()
        let alert = NSAlert(); alert.messageText = "この区間で合っていますか？"
        let text = NSTextField(wrappingLabelWithString: ""); text.font = .systemFont(ofSize: 12); text.maximumNumberOfLines = 12
        let back = button("開始を30秒前へ", #selector(moveEarlier))
        let content = NSStackView(views: [text, back]); content.orientation = .vertical; content.alignment = .leading; content.spacing = 14; content.frame = NSRect(x: 0, y: 0, width: 290, height: 230); text.widthAnchor.constraint(equalToConstant: 290).isActive = true
        alert.accessoryView = content; alert.addButton(withTitle: "この区間で戻る")
        previewAlert = alert; previewBody = text; earlier = back; refreshPreview(); update()
        alert.beginSheetModal(for: panel) { [weak self] _ in self?.previewAlert = nil; self?.previewBody = nil; self?.earlier = nil }
    }
    @objc func moveEarlier() { selection.earlier(); refreshPreview(); update() }
    func refreshPreview() {
        previewAlert?.informativeText = "\(timeText(selection.range.start)) → \(timeText(selection.range.end))（区間を固定中）"
        let words = selected?.selectedUtterances(selection.range) ?? []
        func line(_ word: Utterance) -> String { "[\(timeText(word.start))] \(word.speaker)\n\(word.text)" }
        if let first = words.first, let last = words.last { previewBody?.stringValue = "最初の発言\n\(line(first))" + (words.count > 1 ? "\n\n最後の発言\n\(line(last))" : "") }
        else { previewBody?.stringValue = "この区間の認識済み発言はありません。文字起こし処理中の場合は、少し待ってから再確認してください。" }
        earlier?.isEnabled = selection.range.start > 0
    }
    @objc func handoff() {
        guard selected != nil else { return }
        guard selection.range.isValid, !exporting, !terminationRequested, let id = selectedID else { return }
        selection.freeze(); let range = selection.range; exporting = true; exportPhase = "文字起こしを待機中…"; update()
        Task { @MainActor in
            defer { exporting = false; update() }
            do {
                if id == activeID { await capture?.flush(); tick() }
                let deadline = Date().addingTimeInterval(45)
                while Date() < deadline, let current = sessions.first(where: { $0.id == id }), current.pendingChunks(range).contains(where: { $0.recognitionError == nil }) {
                    try await Task.sleep(nanoseconds: 200_000_000)
                }
                guard let session = sessions.first(where: { $0.id == id }) else { return }
                exportPhase = "会議資料を準備中…"; update()
                let directory = try await Exporter.export(session: session, range: range, source: store.directory(session), destination: base.appendingPathComponent("Exports", isDirectory: true))
                let transcript = session.transcriptBody(range)
                guard !transcript.isEmpty else {
                    flash("資料を保存しました。この区間の文字起こしがないため、コピーしていません。", seconds: 30)
                    return
                }
                NSPasteboard.general.clearContents()
                guard NSPasteboard.general.setString(transcript, forType: .string) else { throw bridgeError("資料は保存しましたが文字起こしをコピーできませんでした: \(directory.path)") }
                let pending = session.pendingChunks(range).count
                let missing = session.coverageWarnings(range)
                if pending > 0 || !missing.isEmpty { flash("資料を保存し、文字起こしをコピー：認識待ち\(pending)区間、欠落\(missing.count)系統あり。", seconds: 30) }
                else { flash("資料を保存し、文字起こしをコピーしました。⌘Vで貼り付け。", seconds: 15) }
            } catch { message("資料を準備できません", error.localizedDescription) }
        }
    }
    @objc func history(_ sender: NSButton) {
        let menu = NSMenu()
        for session in sessions {
            let item = NSMenuItem(title: (session.id == activeID ? "🔴 " : "") + session.title + "（\(timeText(session.duration))）", action: #selector(chooseHistory), keyEquivalent: "")
            item.target = self; item.representedObject = session.id; menu.addItem(item)
        }
        if sessions.isEmpty { menu.addItem(withTitle: "保存した会議はありません", action: nil, keyEquivalent: "") }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }
    @objc func chooseHistory(_ item: NSMenuItem) { selectedID = item.representedObject as? String; selection.preset(180, duration: selected?.duration ?? 0, live: isLive); update() }
    @objc func details() {
        show()
        guard panel.attachedSheet == nil else { return }
        guard let session = selected else { message("Context Bridge", "Teamsは会議ウィンドウ全体と音声を記録します。Meetは拡張から共有映像を取得します。小窓の「映像＋音声／音声のみ」で現在の受信状態を確認できます。\n\nMeet: \(meetStatus)\n保存先: \(store.root.path)"); return }
        let alert = NSAlert(); alert.messageText = session.title
        let pending = session.chunks.filter { $0.kind != "video" && !$0.recognized }.count
        alert.informativeText = "認識済み発言: \(session.utterances.count)件\n未認識の音声: \(pending)区間\n保存先: \(store.directory(session).path)\n\n" + session.warnings.suffix(2).joined(separator: "\n")
        alert.addButton(withTitle: "保存先を開く"); alert.addButton(withTitle: "文字起こしを再試行"); alert.addButton(withTitle: "閉じる")
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn { NSWorkspace.shared.open(self.store.directory(session)) }
            if response == .alertSecondButtonReturn { for chunk in session.chunks { self.transcriber.enqueue(session: session, chunk: chunk, directory: self.store.directory(session)) }; self.update() }
        }
    }
    func message(_ title: String, _ body: String) { let a = NSAlert(); a.messageText = title; a.informativeText = body; a.addButton(withTitle: "閉じる"); a.beginSheetModal(for: panel) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Lifecycle.canExit(starting: starting, stopping: stopping, exporting: exporting, active: activeID != nil) { transcriber.cancel(); return .terminateNow }
        guard !terminationRequested else { return .terminateLater }
        terminationRequested = true
        watcher.enable(false); meetServer?.stop()
        Task { @MainActor in
            while starting || stopping { try? await Task.sleep(nanoseconds: 100_000_000) }
            if activeID != nil { await stopRecording() }
            while exporting || stopping { try? await Task.sleep(nanoseconds: 100_000_000) }
            transcriber.cancel()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
